import Testing
import ScanTailorContracts
import ScanTailorCore
import ScanTailorPortableBackend

@Suite("Text-Line Tracing & 3D Cubic-Sheet Dewarp Tests")
struct DewarpTests {

    @Test("TextLineTracer extracts curved text baselines from synthetic binary page")
    func testTextLineTracerCurvedBaselines() {
        let width = 800
        let height = 1000
        var bitmap = BinaryBitmap(width: width, height: height)

        let centerX = Double(width) * 0.5
        let halfWidth = Double(width) * 0.5
        let centerY = Double(height) * 0.5
        let halfHeight = Double(height) * 0.5

        // Ground-truth normalized cubic profile: Z(u) = 0.03 * u^3 - 0.06 * u^2 + 0.01 * u
        let trueAlpha1 = 0.03
        let trueAlpha2 = -0.06
        let trueAlpha3 = 0.01

        let lineBaseYs = stride(from: 180, through: 820, by: 80).map(Double.init)

        // Render synthetic word/character blocks along each curved baseline
        for baseY in lineBaseYs {
            let v0 = (baseY - centerY) / halfHeight
            var x = 100
            while x <= 700 {
                let charW = 14
                let charH = 18
                for dx in 0..<charW {
                    let px = x + dx
                    guard px < width else { continue }
                    let u = (Double(px) - centerX) / halfWidth
                    let z = ((trueAlpha1 * u + trueAlpha2) * u + trueAlpha3) * u
                    let vSrc = v0 + z
                    let yCurve = Int((centerY + vSrc * halfHeight).rounded())
                    for dy in (-charH / 2)...(charH / 2) {
                        let py = yCurve + dy
                        if py >= 0 && py < height {
                            bitmap.setPixel(x: px, y: py, isBlack: true)
                        }
                    }
                }
                x += 22 // character spacing
            }
        }

        let tracer = TextLineTracer()
        let tracedLines = tracer.traceLines(in: bitmap)

        #expect(tracedLines.count == lineBaseYs.count)

        // Check that each traced polyline closely tracks the synthetic curve
        for (lineIdx, poly) in tracedLines.enumerated() {
            #expect(poly.count >= 8)
            let v0 = (lineBaseYs[lineIdx] - centerY) / halfHeight
            for pt in poly.points {
                let u = (pt.x - centerX) / halfWidth
                let z = ((trueAlpha1 * u + trueAlpha2) * u + trueAlpha3) * u
                let expectedY = centerY + (v0 + z) * halfHeight
                #expect(abs(pt.y - expectedY) < 4.5)
            }
        }
    }

    @Test("CylindricalDewarpSolver recovers 3D cubic-sheet parameters and straightens curved lines")
    func testCylindricalDewarpSolverEndToEndRectification() {
        let width = 800
        let height = 1000
        let pageSize = Size2I(width: width, height: height)

        let centerX = Double(width) * 0.5
        let halfWidth = Double(width) * 0.5
        let centerY = Double(height) * 0.5
        let halfHeight = Double(height) * 0.5

        // Ground-truth 3D cubic-sheet surface with vertical perspective coupling:
        let trueAlpha1 = 0.035
        let trueAlpha2 = -0.075
        let trueAlpha3 = 0.015
        let trueBeta = 0.12

        var syntheticLines: [PolyLine2D] = []
        let vBaselines = stride(from: -0.7, through: 0.7, by: 0.2).map { $0 }

        for v0 in vBaselines {
            var pts: [Point2D] = []
            for step in 0...24 {
                let u = -0.8 + 1.6 * (Double(step) / 24.0)
                let z = ((trueAlpha1 * u + trueAlpha2) * u + trueAlpha3) * u
                let vSrc = v0 + (1.0 + trueBeta * v0) * z
                let x = centerX + u * halfWidth
                let y = centerY + vSrc * halfHeight
                pts.append(Point2D(x: x, y: y))
            }
            syntheticLines.append(PolyLine2D(points: pts))
        }

        let solver = CylindricalDewarpSolver()
        let solution = solver.solve(pageSize: pageSize, lines: syntheticLines)

        let model = try! #require(solution.model)
        #expect(model.fittedLineCount == syntheticLines.count)
        #expect(model.residualRMSPixels < 0.75)
        #expect(abs(model.alpha1 - trueAlpha1) < 0.008)
        #expect(abs(model.alpha2 - trueAlpha2) < 0.008)
        #expect(abs(model.alpha3 - trueAlpha3) < 0.008)
        #expect(abs(model.beta - trueBeta) < 0.05)

        // Render curved horizontal bands into a grayscale image using the forward surface model
        // (including inverse arc-length foreshortening from the solved grid), then warp with
        // PortableComputeAccelerator and verify that the rectified lines are flat (< 1.5 px deviation).
        var curvedGray = GrayscaleBuffer(width: width, height: height, initialValue: 255)
        let targetRectifiedYs: [Double] = [200.0, 350.0, 500.0, 650.0, 800.0]

        for yRect in targetRectifiedYs {
            for xRect in 80..<(width - 80) {
                let srcPt = solution.grid.sampleSource(outputX: Double(xRect), outputY: yRect)
                let sx = Int(srcPt.x.rounded())
                let sy = Int(srcPt.y.rounded())
                for dy in -3...3 {
                    let py = sy + dy
                    if sx >= 0 && sx < width && py >= 0 && py < height {
                        curvedGray[sx, py] = 0
                    }
                }
            }
        }

        let accelerator = PortableComputeAccelerator()
        let rectifiedGray = accelerator.meshWarp(
            curvedGray,
            displacementGrid: solution.grid,
            outputSize: pageSize
        )

        // Measure the vertical centroid of each dark band across columns in the rectified image
        for expectedY in targetRectifiedYs {
            let searchMinY = Int(expectedY) - 15
            let searchMaxY = Int(expectedY) + 15
            var maxDeviation = 0.0
            var measuredColumns = 0

            for x in stride(from: 100, through: width - 100, by: 20) {
                var weightedSumY = 0.0
                var weightTotal = 0.0
                for y in searchMinY...searchMaxY {
                    let darkness = Double(255 - Int(rectifiedGray[x, y]))
                    if darkness > 30 {
                        weightedSumY += Double(y) * darkness
                        weightTotal += darkness
                    }
                }
                if weightTotal > 0 {
                    let centroidY = weightedSumY / weightTotal
                    maxDeviation = max(maxDeviation, abs(centroidY - expectedY))
                    measuredColumns += 1
                }
            }

            #expect(measuredColumns > 20)
            #expect(maxDeviation < 1.5)
        }
    }

    @Test("CylindricalDewarpSolver falls back to identity grid when insufficient lines are traced")
    func testIdentityFallbackWithTooFewLines() {
        let pageSize = Size2I(width: 400, height: 600)
        let singleLine = PolyLine2D(points: [
            Point2D(x: 50, y: 200),
            Point2D(x: 150, y: 205),
            Point2D(x: 250, y: 205),
            Point2D(x: 350, y: 200)
        ])

        let solver = CylindricalDewarpSolver()
        let solution = solver.solve(pageSize: pageSize, lines: [singleLine])

        #expect(solution.model == nil)
        let midSample = solution.grid.sampleSource(outputX: 123.5, outputY: 456.25)
        #expect(abs(midSample.x - 123.5) < 1e-6)
        #expect(abs(midSample.y - 456.25) < 1e-6)
    }
}

/// Beyond the range of u that the traced lines cover, the warp holds the depth profile at its value at the nearest
/// covered end: ink past the lines moves rigidly with the nearest line end instead of with an extrapolated cubic.
@Suite("Dewarp: no extrapolation past the traced lines")
struct DewarpCoverageTests {

    /// Source y minus output y on grid row `row`, at source x `x`, linear between the grid's columns.
    private static func verticalDisplacement(_ grid: DewarpGrid, row: Int, sourceX x: Double) -> Double {
        let outputY = Double(row) / Double(grid.rows - 1) * Double(grid.outputSize.height)
        let points = (0..<grid.columns).map { grid.sourcePoints[row * grid.columns + $0] }
        guard x > points[0].x else { return points[0].y - outputY }
        for c in 1..<points.count where points[c].x >= x {
            let t = (x - points[c - 1].x) / (points[c].x - points[c - 1].x)
            return points[c - 1].y + t * (points[c].y - points[c - 1].y) - outputY
        }
        return points[points.count - 1].y - outputY
    }

    /// Checks every grid point against the unclamped profile inside [`uLow`, `uHigh`] and against the profile held at
    /// the nearest end outside it.
    private static func expectHeldProfile(
        _ grid: DewarpGrid, model: CylindricalDewarpSolver.SurfaceModel, uLow: Double, uHigh: Double
    ) {
        var inside = 0
        var beyond = 0
        for row in 0..<grid.rows {
            let vRect = -1.0 + 2.0 * Double(row) / Double(grid.rows - 1)
            let scale = 1.0 + model.beta * vRect
            let outputY = Double(row) / Double(grid.rows - 1) * Double(grid.outputSize.height)
            for col in 0..<grid.columns {
                let p = grid.sourcePoints[row * grid.columns + col]
                let u = (p.x - model.centerX) / model.halfWidth
                let held = min(max(u, uLow), uHigh)
                let expected = scale * model.depthProfile(u: held) * model.halfHeight
                #expect(abs((p.y - outputY) - expected) < 1e-6, "row \(row) col \(col) u \(u)")
                if held == u { inside += 1 } else { beyond += 1 }
            }
        }
        #expect(inside > 0)
        #expect(beyond > 0 || (uLow <= -1 && uHigh >= 1))
    }

    /// The four lines the tracer found on pilsner.2006 p3 (a flat contents page, 5114 x 6577 px): x, y pairs.
    private static let pilsnerContentsLines: [[Double]] = [
        [
            306.5, 1190.94, 322.3, 1190.34, 338.09, 1189.76, 353.89, 1189.2, 369.69, 1188.67, 385.49, 1188.16,
            401.28, 1187.67, 417.08, 1187.19, 432.88, 1186.74, 448.68, 1186.31, 464.47, 1185.9, 480.27, 1185.51,
            496.07, 1185.14, 511.86, 1184.78, 527.66, 1184.44, 543.46, 1184.12, 559.26, 1183.82, 575.05, 1183.54,
            590.85, 1183.27, 606.65, 1183.01, 622.45, 1182.78, 638.24, 1182.56, 654.04, 1182.35, 669.84, 1182.16,
            685.64, 1181.98, 701.43, 1181.81, 717.23, 1181.66, 733.03, 1181.53, 748.82, 1181.4, 764.62, 1181.29,
            780.42, 1181.19, 796.22, 1181.1, 812.01, 1181.02, 827.81, 1180.95, 843.61, 1180.9, 859.41, 1180.85,
            875.2, 1180.81, 891, 1180.78, 906.8, 1180.77, 922.59, 1180.76, 938.39, 1180.75, 954.19, 1180.76,
            969.99, 1180.77, 985.78, 1180.79, 1001.58, 1180.82, 1017.38, 1180.85, 1033.18, 1180.89, 1048.97, 1180.94,
            1064.77, 1180.99, 1080.57, 1181.04, 1096.36, 1181.1, 1112.16, 1181.16, 1127.96, 1181.23, 1143.76, 1181.3,
            1159.55, 1181.37, 1175.35, 1181.45, 1191.15, 1181.53, 1206.95, 1181.61, 1222.74, 1181.69, 1238.54, 1181.77,
            1254.34, 1181.85, 1270.14, 1181.93, 1285.93, 1182.02, 1301.73, 1182.1, 1317.53, 1182.18, 1333.32, 1182.26,
            1349.12, 1182.34, 1364.92, 1182.41, 1380.72, 1182.49, 1396.51, 1182.56, 1412.31, 1182.63, 1428.11, 1182.69,
            1443.91, 1182.75, 1459.7, 1182.81, 1475.5, 1182.86,
        ],
        [
            315.5, 1412.66, 331.42, 1412.97, 347.35, 1413.26, 363.27, 1413.55, 379.19, 1413.82, 395.12, 1414.09,
            411.04, 1414.36, 426.96, 1414.61, 442.88, 1414.86, 458.81, 1415.1, 474.73, 1415.34, 490.65, 1415.56,
            506.58, 1415.78, 522.5, 1415.99, 538.42, 1416.2, 554.35, 1416.4, 570.27, 1416.59, 586.19, 1416.77,
            602.12, 1416.95, 618.04, 1417.12, 633.96, 1417.29, 649.88, 1417.45, 665.81, 1417.6, 681.73, 1417.75,
            697.65, 1417.88, 713.58, 1418.02, 729.5, 1418.15, 745.42, 1418.27, 761.35, 1418.38, 777.27, 1418.49,
            793.19, 1418.59, 809.12, 1418.69, 825.04, 1418.78, 840.96, 1418.87, 856.88, 1418.95, 872.81, 1419.02,
            888.73, 1419.09, 904.65, 1419.16, 920.58, 1419.22, 936.5, 1419.27, 952.42, 1419.32, 968.35, 1419.36,
            984.27, 1419.4, 1000.19, 1419.43, 1016.12, 1419.46, 1032.04, 1419.48, 1047.96, 1419.5, 1063.88, 1419.51,
            1079.81, 1419.52, 1095.73, 1419.53, 1111.65, 1419.53, 1127.58, 1419.52, 1143.5, 1419.51, 1159.42, 1419.5,
            1175.35, 1419.48, 1191.27, 1419.46, 1207.19, 1419.43, 1223.12, 1419.41, 1239.04, 1419.37, 1254.96, 1419.33,
            1270.88, 1419.29, 1286.81, 1419.25, 1302.73, 1419.2, 1318.65, 1419.14, 1334.58, 1419.09, 1350.5, 1419.03,
            1366.42, 1418.97, 1382.35, 1418.9, 1398.27, 1418.83, 1414.19, 1418.76, 1430.12, 1418.68, 1446.04, 1418.6,
            1461.96, 1418.52, 1477.88, 1418.43, 1493.81, 1418.35, 1509.73, 1418.25, 1525.65, 1418.16, 1541.58, 1418.06,
            1557.5, 1417.97, 1573.42, 1417.86, 1589.35, 1417.76, 1605.27, 1417.65, 1621.19, 1417.55, 1637.12, 1417.43,
            1653.04, 1417.32, 1668.96, 1417.21, 1684.88, 1417.09, 1700.81, 1416.97, 1716.73, 1416.85, 1732.65, 1416.72,
            1748.58, 1416.6, 1764.5, 1416.47, 1780.42, 1416.34, 1796.35, 1416.21, 1812.27, 1416.08, 1828.19, 1415.95,
            1844.12, 1415.82, 1860.04, 1415.68, 1875.96, 1415.54, 1891.88, 1415.41, 1907.81, 1415.27, 1923.73, 1415.13,
            1939.65, 1414.98, 1955.58, 1414.84, 1971.5, 1414.7, 1987.42, 1414.56, 2003.35, 1414.41, 2019.27, 1414.27,
            2035.19, 1414.12, 2051.12, 1413.98, 2067.04, 1413.83, 2082.96, 1413.68, 2098.88, 1413.53, 2114.81, 1413.39,
            2130.73, 1413.24, 2146.65, 1413.09, 2162.58, 1412.94, 2178.5, 1412.8,
        ],
        [
            316.5, 1525.87, 332.23, 1524.64, 347.96, 1523.59, 363.7, 1522.71, 379.43, 1522, 395.16, 1521.44,
            410.89, 1521.02, 426.62, 1520.75, 442.36, 1520.61, 458.09, 1520.59, 473.82, 1520.68, 489.55, 1520.89,
            505.29, 1521.19, 521.02, 1521.58, 536.75, 1522.05, 552.48, 1522.6, 568.21, 1523.21, 583.95, 1523.88,
            599.68, 1524.6, 615.41, 1525.36, 631.14, 1526.15, 646.88, 1526.97, 662.61, 1527.81, 678.34, 1528.65,
            694.07, 1529.49, 709.8, 1530.33, 725.54, 1531.15, 741.27, 1531.95, 757, 1532.71, 772.73, 1533.44,
            788.46, 1534.11, 804.2, 1534.73, 819.93, 1535.29, 835.66, 1535.77, 851.39, 1536.17, 867.12, 1536.48,
            882.86, 1536.69, 898.59, 1536.8, 914.32, 1536.79, 930.05, 1536.66, 945.79, 1536.4, 961.52, 1536.01,
            977.25, 1535.46, 992.98, 1534.76, 1008.71, 1533.9, 1024.45, 1532.87, 1040.18, 1531.66, 1055.91, 1530.26,
            1071.64, 1528.67, 1087.38, 1526.87, 1103.11, 1524.86, 1118.84, 1522.63, 1134.57, 1520.17, 1150.3, 1517.48,
            1166.04, 1514.54, 1181.77, 1511.35, 1197.5, 1507.89,
        ],
        [
            316.5, 2210.65, 332.33, 2212.35, 348.16, 2213.96, 363.99, 2215.48, 379.82, 2216.92, 395.66, 2218.28,
            411.49, 2219.56, 427.32, 2220.77, 443.15, 2221.9, 458.98, 2222.95, 474.81, 2223.93, 490.64, 2224.85,
            506.47, 2225.69, 522.31, 2226.47, 538.14, 2227.19, 553.97, 2227.84, 569.8, 2228.44, 585.63, 2228.98,
            601.46, 2229.46, 617.29, 2229.89, 633.12, 2230.26, 648.95, 2230.59, 664.79, 2230.87, 680.62, 2231.1,
            696.45, 2231.3, 712.28, 2231.44, 728.11, 2231.55, 743.94, 2231.63, 759.77, 2231.66, 775.6, 2231.66,
            791.44, 2231.64, 807.27, 2231.58, 823.1, 2231.49, 838.93, 2231.38, 854.76, 2231.24, 870.59, 2231.09,
            886.42, 2230.91, 902.25, 2230.72, 918.08, 2230.51, 933.92, 2230.28, 949.75, 2230.05, 965.58, 2229.81,
            981.41, 2229.55, 997.24, 2229.3, 1013.07, 2229.03, 1028.9, 2228.77, 1044.73, 2228.51, 1060.56, 2228.25,
            1076.4, 2227.99, 1092.23, 2227.74, 1108.06, 2227.5, 1123.89, 2227.27, 1139.72, 2227.05, 1155.55, 2226.85,
            1171.38, 2226.66, 1187.21, 2226.49, 1203.05, 2226.34, 1218.88, 2226.22, 1234.71, 2226.11, 1250.54, 2226.04,
            1266.37, 2225.99, 1282.2, 2225.97, 1298.03, 2225.99, 1313.86, 2226.04, 1329.69, 2226.12, 1345.53, 2226.25,
            1361.36, 2226.41, 1377.19, 2226.62, 1393.02, 2226.87, 1408.85, 2227.17, 1424.68, 2227.51, 1440.51, 2227.91,
            1456.34, 2228.36, 1472.18, 2228.86, 1488.01, 2229.42, 1503.84, 2230.04, 1519.67, 2230.72, 1535.5, 2231.46,
        ],
    ]

    @Test("Lines over part of the width: print beyond them moves with the nearest line end (pilsner.2006 p3)")
    func printBeyondPartialLinesStaysWithTheLineEnd() throws {
        let pageSize = Size2I(width: 5114, height: 6577)
        let lines = Self.pilsnerContentsLines.map { flat in
            PolyLine2D(points: stride(from: 0, to: flat.count, by: 2).map { Point2D(x: flat[$0], y: flat[$0 + 1]) })
        }
        let solution = CylindricalDewarpSolver().solve(pageSize: pageSize, lines: lines)
        let model = try #require(solution.model)
        let grid = solution.grid
        let linesRightEnd = 2178.5
        #expect(abs(model.coveredUMin - (306.5 - 2557) / 2557) < 1e-9)
        #expect(abs(model.coveredUMax - (linesRightEnd - 2557) / 2557) < 1e-9)
        #expect(model.coveredSagPixels < 12, "covered sag \(model.coveredSagPixels)")
        for row in 0..<grid.rows {
            let atEdge = Self.verticalDisplacement(grid, row: row, sourceX: Double(pageSize.width))
            let atEnd = Self.verticalDisplacement(grid, row: row, sourceX: linesRightEnd)
            let atBody = Self.verticalDisplacement(grid, row: row, sourceX: 1200)
            #expect(abs(atEdge - atEnd) < 2, "row \(row): edge \(atEdge), lines' end \(atEnd)")
            #expect(abs(atEdge - atBody) < 12, "row \(row): edge \(atEdge), x 1200 \(atBody)")
        }
    }

    @Test("Full-width lines with a 150 px parabolic sag are still corrected, as the unclamped profile says")
    func fullWidthSagIsStillCorrected() throws {
        let width = 2400
        let height = 3200
        let halfWidth = Double(width) * 0.5
        let halfHeight = Double(height) * 0.5
        let uEnd = 0.95
        let alpha2 = 150.0 / (halfHeight * uEnd * uEnd)
        var lines: [PolyLine2D] = []
        for v0 in stride(from: -0.7, through: 0.7, by: 0.175) {
            let points = (0...38).map { step -> Point2D in
                let u = -uEnd + 2 * uEnd * Double(step) / 38
                return Point2D(x: halfWidth + u * halfWidth, y: halfHeight + (v0 + alpha2 * u * u) * halfHeight)
            }
            lines.append(PolyLine2D(points: points))
        }
        let solution = CylindricalDewarpSolver().solve(pageSize: Size2I(width: width, height: height), lines: lines)
        let model = try #require(solution.model)
        let grid = solution.grid
        let middle = grid.rows / 2
        let displacements = (0..<grid.columns).map { col in
            Self.verticalDisplacement(grid, row: middle, sourceX: grid.sourcePoints[middle * grid.columns + col].x)
        }
        let sag = displacements.max()! - displacements.min()!
        #expect(sag >= 140, "sag \(sag)")
        #expect(model.coveredSagPixels >= 140, "covered sag \(model.coveredSagPixels)")
        Self.expectHeldProfile(grid, model: model, uLow: -uEnd, uHigh: uEnd)
    }

    @Test("Lines over u -0.9...0.5: the unclamped model inside, a constant beyond")
    func curvedLinesOverPartOfTheWidth() throws {
        let width = 2000
        let height = 3000
        let halfWidth = Double(width) * 0.5
        let halfHeight = Double(height) * 0.5
        let (a1, a2, a3, beta) = (0.04, -0.08, 0.02, 0.06)
        var lines: [PolyLine2D] = []
        for v0 in stride(from: -0.7, through: 0.7, by: 0.2) {
            let points = (0...28).map { step -> Point2D in
                let u = -0.9 + 1.4 * Double(step) / 28
                let z = ((a1 * u + a2) * u + a3) * u
                return Point2D(x: halfWidth + u * halfWidth, y: halfHeight + (v0 + (1 + beta * v0) * z) * halfHeight)
            }
            lines.append(PolyLine2D(points: points))
        }
        let solution = CylindricalDewarpSolver().solve(pageSize: Size2I(width: width, height: height), lines: lines)
        let model = try #require(solution.model)
        #expect(abs(model.alpha2 - a2) < 0.01)
        Self.expectHeldProfile(solution.grid, model: model, uLow: -0.9, uHigh: 0.5)

        // Only the vertical term is held: the horizontal source positions are those of the unclamped model.
        let unclamped = CylindricalDewarpSolver.SurfaceModel(
            alpha1: model.alpha1, alpha2: model.alpha2, alpha3: model.alpha3, beta: model.beta,
            centerX: model.centerX, halfWidth: model.halfWidth, centerY: model.centerY, halfHeight: model.halfHeight,
            residualRMSPixels: model.residualRMSPixels, fittedLineCount: model.fittedLineCount
        )
        let unclampedGrid = CylindricalDewarpSolver().buildDewarpGrid(pageSize: Size2I(width: width, height: height), model: unclamped)
        for (held, free) in zip(solution.grid.sourcePoints, unclampedGrid.sourcePoints) {
            #expect(abs(held.x - free.x) < 1e-9)
        }
    }
}

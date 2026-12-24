#if canImport(CoreText)
import CoreGraphics
import CoreText
import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend

/// The invariant of `--tint halftone`: every pixel that is ink with `--tint off` is ink with `halftone`, unless it is
/// the scribble that the threshold makes of a tint itself. Checked pixel by pixel on made-up pages with real type.
@Suite("Printed tints: no ink is taken from print")
struct TintInvariantTests {
    typealias T = TintTests

    /// A page drawn twice: as it looks, and as a map of what is print on it (type, rules, bullets) and what is a tint.
    final class Canvas {
        let width: Int, height: Int
        private let look: CGContext, print: CGContext
        /// The areas drawn as a tint; the threshold may scribble along their outlines.
        private(set) var tints: [Rect2I] = []

        init(_ width: Int = 3000, _ height: Int = 2600, paper: Int = 245) {
            func context() -> CGContext {
                CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            }
            (self.width, self.height, look, print) = (width, height, context(), context())
            fill(look, Rect2I(x: 0, y: 0, width: width, height: height), paper)
            fill(print, Rect2I(x: 0, y: 0, width: width, height: height), 255)
        }

        private func fill(_ context: CGContext, _ r: Rect2I, _ grey: Int, round: Bool = false) {
            context.setFillColor(gray: Double(grey) / 255, alpha: 1)
            let rect = CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height)
            if round { context.fillEllipse(in: rect) } else { context.fill(rect) }
        }
        func tint(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ grey: Int, round: Bool = false) {
            tints.append(Rect2I(x: x, y: y, width: w, height: h))
            fill(look, tints[tints.count - 1], grey, round: round)
        }
        /// A slice of a pie: angles in degrees.
        func sector(_ x: Int, _ y: Int, _ radius: Int, from: Double, to: Double, _ grey: Int) {
            tints.append(Rect2I(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
            look.setFillColor(gray: Double(grey) / 255, alpha: 1)
            look.move(to: CGPoint(x: x, y: height - y))
            look.addArc(center: CGPoint(x: x, y: height - y), radius: Double(radius), startAngle: from * .pi / 180, endAngle: to * .pi / 180, clockwise: false)
            look.closePath()
            look.fillPath()
        }
        /// Paper or a strip of something beside the page: neither print nor a tint.
        func ground(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ grey: Int) { fill(look, Rect2I(x: x, y: y, width: w, height: h), grey) }
        func rule(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ grey: Int, round: Bool = false) {
            for (context, value) in [(look, grey), (print, 0)] { fill(context, Rect2I(x: x, y: y, width: w, height: h), value, round: round) }
        }
        /// Text at `points` (600 DPI) with its baseline at `y`.
        func text(_ string: String, _ x: Int, _ y: Int, points: Double, _ grey: Int, font: String = "Times New Roman") {
            for (context, value) in [(look, grey), (print, 0)] {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, points * 600 / 72, nil),
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: Double(value) / 255, alpha: 1),
                ]))
                context.textPosition = CGPoint(x: x, y: height - y)
                CTLineDraw(line, context)
            }
        }
        func lines(_ y: Int, _ count: Int, x: Int = 400, points: Double = 11, _ grey: Int = 40) {
            let lines = ["The quick brown fox jumps over the lazy dog, and the", "council (cf. p. 12) held that “nothing is lost” in it;", "i.e. in the third year of the reign, as we said above."]
            for i in 0..<count { text(lines[i % 3], x, y + i * 115, points: points, grey) }
        }

        /// The page as a scan: blurred twice by a box of five pixels, with grain.
        func scan(grain: Double = 6) -> GrayscaleBuffer {
            let source = look.data!.assumingMemoryBound(to: UInt8.self), width = width, height = height
            var v = (0..<width * height).map { Float(source[$0]) }
            func pass(_ step: Int, _ count: Int, _ lineStep: Int, _ lines: Int) {
                var row = [Float](repeating: 0, count: count)
                for l in 0..<lines {
                    for i in 0..<count {
                        var sum: Float = 0, n: Float = 0
                        for k in max(0, i - 2)...min(count - 1, i + 2) { sum += v[l * lineStep + k * step]; n += 1 }
                        row[i] = sum / n
                    }
                    for i in 0..<count { v[l * lineStep + i * step] = row[i] }
                }
            }
            for _ in 0..<2 { pass(1, width, width, height); pass(width, height, 1, width) }
            var random = T.Random(), out = GrayscaleBuffer(width: width, height: height, dpi: 600, initialValue: 255)
            for i in 0..<width * height { out.pixels[i] = UInt8(max(0, min(255, Double(v[i]) + (random.next() - 0.5) * grain))) }
            return out
        }

        /// The page as a scan at a lower resolution, brought back to 600 DPI as the reader does.
        func scan(at dpi: Int) -> GrayscaleBuffer {
            let full = scan(grain: 0)
            guard dpi < 600 else { return scan() }
            let k = Double(dpi) / 600, w = Int(Double(width) * k), h = Int(Double(height) * k)
            var random = T.Random(), small = [Double](repeating: 0, count: w * h)
            for y in 0..<h { for x in 0..<w {
                // The mean of the pixels under one pixel of the scan.
                let x0 = Int(Double(x) / k), x1 = min(width, Int((Double(x + 1) / k).rounded(.up))), y0 = Int(Double(y) / k), y1 = min(height, Int((Double(y + 1) / k).rounded(.up)))
                var sum = 0
                for py in y0..<y1 { for px in x0..<x1 { sum += Int(full.pixels[py * width + px]) } }
                small[y * w + x] = Double(sum) / Double((x1 - x0) * (y1 - y0)) + (random.next() - 0.5) * 6
            } }
            var out = GrayscaleBuffer(width: width, height: height, dpi: 600, initialValue: 255)
            for y in 0..<height {
                let fy = max(0, min(Double(h - 1), (Double(y) + 0.5) * k - 0.5)), y0 = Int(fy), y1 = min(h - 1, y0 + 1), ay = fy - Double(y0)
                for x in 0..<width {
                    let fx = max(0, min(Double(w - 1), (Double(x) + 0.5) * k - 0.5)), x0 = Int(fx), x1 = min(w - 1, x0 + 1), ax = fx - Double(x0)
                    let top = small[y0 * w + x0] * (1 - ax) + small[y0 * w + x1] * ax, bottom = small[y1 * w + x0] * (1 - ax) + small[y1 * w + x1] * ax
                    out.pixels[y * width + x] = UInt8(max(0, min(255, (top * (1 - ay) + bottom * ay).rounded())))
                }
            }
            return out
        }

        /// The print with the soft edge that the blur gives it.
        func printMask() -> BinaryBitmap {
            let source = print.data!.assumingMemoryBound(to: UInt8.self)
            var mask = BinaryBitmap(width: width, height: height, initialBlack: false)
            for y in 0..<height { for x in 0..<width where source[y * width + x] < 128 { mask[x, y] = true } }
            return BinaryMorphology.dilateBrick(mask, width: 9, height: 9)
        }

        /// A band along the outlines of the tints.
        func rims() -> BinaryBitmap {
            var band = BinaryBitmap(width: width, height: height, initialBlack: false)
            for t in tints {
                band.blit(from: BinaryBitmap(width: t.width + 24, height: t.height + 24, initialBlack: true), at: Point2I(x: t.minX - 12, y: t.minY - 12), blendMode: .or)
            }
            return band
        }
    }

    static func box(_ grey: Int = 212, _ draw: (Canvas) -> Void) -> Canvas {
        let c = Canvas()
        c.lines(250, 2)
        c.tint(400, 600, 2100, 1100, grey)
        draw(c)
        c.lines(1950, 4)
        return c
    }

    static let pages: [(name: String, draw: @Sendable () -> Canvas)] = [
        ("grey type, rules and figures on a box", { box { c in
            for (i, g) in [30, 90, 110, 130, 150].enumerated() { c.text("Grey \(g) type on the shaded box, 11 pt; i.e. n. 3.", 480, 720 + 120 * i, points: 11, g) }
            for i in 0..<4 { c.rule(480, 1250 + 30 * i, 1900, 1 + i, 40) }
            c.rule(480, 1400, 200, 200, 130, round: true); c.rule(800, 1400, 200, 200, 60, round: true)
            for i in 0..<12 { c.rule(1200 + 40 * i, 1400, 6, 200, 120) }
        } }),
        ("one grey label", { box { $0.text("Fig. 3", 520, 800, points: 11, 130) } }),
        ("a grey figure", { box { $0.rule(700, 800, 160, 160, 125, round: true); $0.rule(1500, 800, 10, 200, 125) } }),
        ("small type and rules on a darker box", { box(170) { c in
            c.rule(700, 800, 300, 2, 50); c.rule(700, 900, 300, 3, 50); c.text("x = 5, n. 3", 700, 1100, points: 6, 70)
            c.text("Small type: i.e. à l’été, déjà vu; cf. p. 7, n. 3.", 480, 1300, points: 7, 45)
        } }),
        ("print at the rim of a box", { box { c in
            c.rule(400, 600, 2100, 3, 60); c.rule(400, 1697, 2100, 3, 60); c.rule(400, 600, 3, 1100, 110)
            c.text("- low, line; at (the) foot,", 410, 1690, points: 9, 120); c.text(", . ; -", 2300, 1690, points: 9, 100)
        } }),
        ("small ornaments on a box", { box { c in for i in 0..<5 { c.rule(700 + 200 * i, 900, 40, 40, 120) } } }),
        ("a box full of type", { box { c in
            for i in 0..<9 { c.text("Shaded box, line \(i): the council held that nothing is lost in it; cf. p. 12.", 460, 700 + 110 * i, points: 9.5, 45) }
        } }),
        ("a table with shaded rows", {
            let c = Canvas()
            c.lines(250, 2)
            for r in 0..<8 {
                if r % 2 == 0 { c.tint(400, 600 + 130 * r, 2100, 130, r == 0 ? 185 : 218) }
                c.text("Row \(r)   12.5   0.33   —   * n.s.", 450, 690 + 130 * r, points: 9, 45)
                c.rule(400, 600 + 130 * r, 2100, 3, 60)
            }
            c.lines(1950, 4)
            return c
        }),
        ("pale headings", {
            let c = Canvas()
            for (i, g) in [90, 120, 150, 165, 180, 200, 210].enumerated() { c.text("CHAPTER \(g) Red: a.", 400, 300 + 250 * i, points: 24, g, font: "Helvetica-Bold") }
            c.lines(2150, 3)
            return c
        }),
        ("pale bullets, points and letters of many sizes", {
            let c = Canvas()
            for (i, s) in [24, 28, 32, 40, 48, 60].enumerated() { c.rule(400, 200 + 120 * i, s, s, 165); c.text("item of \(s) pixels", 520, 250 + 120 * i, points: 11, 40) }
            for (i, s) in [24, 32, 40, 60].enumerated() { c.rule(1700, 200 + 120 * i, s, s, 185); c.rule(2000, 200 + 120 * i, s, s, 200) }
            for (i, p) in [11.0, 14, 18, 24, 30].enumerated() { c.text("I. l, a: b; — x • y ■ z ▪ 1", 400, 1100 + 200 * i, points: p, 160 + 8 * i, font: "Helvetica-Bold") }
            c.lines(2200, 3)
            return c
        }),
        ("a pale initial and a pale folio", {
            let c = Canvas()
            c.text("L", 400, 700, points: 60, 160, font: "Times New Roman Bold"); c.text("127", 2100, 300, points: 24, 170, font: "Helvetica-Bold")
            c.lines(900, 12)
            return c
        }),
        ("bars with figures on them", {
            let c = Canvas()
            for i in 0..<6 {
                let h = 200 + 120 * i
                c.tint(500 + 300 * i, 1500 - h, 160, h, i % 2 == 0 ? 205 : 165)
                c.text("\(h)", 530 + 300 * i, 1500 - h / 2, points: 8, 40)
            }
            c.rule(450, 1500, 1900, 5, 30)
            c.lines(1750, 6)
            return c
        }),
        ("an ornament", {
            let c = Canvas()
            for i in 0..<3 { c.tint(1300 + 76 * i, 200, 62, 62, 205) }
            for i in 0..<3 { c.tint(2500, 180 + 38 * i, 29, 29, 200) }
            c.text("12", 2560, 260, points: 11, 40)
            c.lines(600, 14)
            return c
        }),
    ]

    @Test("The detector takes nothing but the scribble along a tint's outline", arguments: pages.map(\.name))
    func takesNoInk(name: String) throws {
        let canvas = try #require(Self.pages.first { $0.name == name }).draw()
        let page = canvas.scan(), ink = T.threshold(page), print = canvas.printMask()
        #expect(ink.countBlackPixels() > 10_000)
        guard let found = TintDetector().detect(in: page, ink: ink) else { return }
        let lost = ink.subtracting(found.print)
        #expect(lost.bitwiseAnd(print).countBlackPixels() == 0, "print")
        #expect(lost.subtracting(canvas.rims()).countBlackPixels() == 0, "ink away from a tint")
        #expect(found.layer.mask.bitwiseAnd(found.print).countBlackPixels() == 0, "print under dots")
        #expect(found.print.subtracting(ink).countBlackPixels() == 0, "nothing is added to the print")
    }

    @Test("White lettering on a tint keeps the black halo that the threshold draws round it", arguments: [130, 150])
    func keepsWhiteLettering(grey: Int) throws {
        let canvas = Canvas()
        canvas.tint(400, 600, 2100, 1100, grey)
        canvas.ground(1500, 1300, 60, 200, 245)
        canvas.text("White letters on grey, 11 pt.", 480, 800, points: 11, 245); canvas.text("White 7 pt letters on grey", 480, 1000, points: 7, 245)
        canvas.text("Black letters", 480, 1200, points: 11, 30)
        canvas.lines(1950, 4)
        let page = canvas.scan(), ink = T.threshold(page)
        let found = TintDetector().search(in: page, ink: ink), inner = Rect2I(x: 440, y: 640, width: 2020, height: 1020)
        #expect(found.layer.regions.count == 1)
        #expect(ink.cropped(to: Rect2I(x: 480, y: 740, width: 700, height: 80)).countBlackPixels() > 10_000, "the threshold draws a halo")
        #expect(ink.subtracting(found.print).cropped(to: inner).countBlackPixels() == 0)
    }

    @Test("Every pixel of print in the output of off is black in the output of halftone, at both resolutions", arguments: pages.map(\.name))
    func keepsTheOutput(name: String) async throws {
        let canvas = try #require(Self.pages.first { $0.name == name }).draw()
        let page = canvas.scan(), print = canvas.printMask()
        for dpi in [600, 300] {
            let off = try await T.run(page, tint: .off, outputDPI: dpi), half = try await T.run(page, tint: .halftone, outputDPI: dpi)
            let a = off.manifest.pages[0].layoutPlan, b = half.manifest.pages[0].layoutPlan
            let boxA = try #require(a.sourceContentBox), boxB = try #require(b.sourceContentBox)
            #expect(boxA.union(boxB) == boxB, "the content box holds what it held")
            // Where a pixel of the cleaned page stands in either output.
            let k = 600 / dpi
            let ax = a.destinationOrigin.x - boxA.minX, ay = a.destinationOrigin.y - boxA.minY
            let bx = b.destinationOrigin.x - boxB.minX, by = b.destinationOrigin.y - boxB.minY
            // At half the resolution the blocks of 2 × 2 pixels are the same only after an even move.
            guard (ax - bx) % k == 0, (ay - by) % k == 0 else { continue }
            let before = off.outputBitmapsAtOutputDPI[0], after = half.outputBitmapsAtOutputDPI[0]
            var lost = 0, kept = 0
            for y in 0..<before.height { for x in 0..<before.width where before[x, y] {
                let px = x * k - ax, py = y * k - ay
                guard px >= 0, py >= 0, px < print.width, py < print.height, print[px, py] else { continue }
                let qx = (px + bx) / k, qy = (py + by) / k
                if qx >= 0, qy >= 0, qx < after.width, qy < after.height, after[qx, qy] { kept += 1 } else { lost += 1 }
            } }
            #expect(lost == 0 && kept > 1000, "\(dpi) DPI: \(lost) lost, \(kept) kept")
        }
    }
}
#endif

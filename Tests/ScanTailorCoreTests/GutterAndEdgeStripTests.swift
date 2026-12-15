import Foundation
import Testing
import ScanTailorContracts
import ScanTailorCore

/// Pass 1 of the content box (`ContentBoxDetector.detect`) at the edges of a scan: which cluster a glyph belongs to
/// (finding A4), the strip at the cut of a split scan (finding C1) and the outer edge strip (finding A1).
@Suite("Clusters by connection, the strip at the cut, and the outer edge strip")
struct GutterAndEdgeStripTests {

    // MARK: - A glyph belongs to the cluster it is connected to (finding A4)

    @Test("A folio and the line ends under the box of an L-shaped rim stay out of the rim's cluster")
    func glyphsUnderARimsBoxStayWithTheirOwnCluster() throws {
        var bitmap = textPage()
        // A dark L-shaped rim at the top right corner of the paper: a bar along the head and one down the side,
        // more than 64 px from the text, touching nothing. Its box covers a folio and the ends of eight lines.
        let topBar = Rect2I(x: 900, y: 120, width: 250, height: 6)
        let sideBar = Rect2I(x: 1144, y: 120, width: 6, height: 480)
        let rim = topBar.union(sideBar)
        let folio = Rect2I(x: 920, y: 200, width: 40, height: 22)
        for rect in [topBar, sideBar, folio] { fill(&bitmap, rect) }
        let rimInk = topBar.area + sideBar.area - 6 * 6

        // Without step 4 the rim stays retained, so its cluster can be read whole.
        let detector = ContentBoxDetector(configuration: .init(cleanBordersFirst: false, edgeNoiseIsolationGapFraction: 0))
        let result = detector.detect(in: bitmap, dpi: 600)
        let rimCluster = try #require(result.retainedClusters.first { $0.exactBounds == rim })
        #expect(rimCluster.foregroundPixels == rimInk, "the rim's cluster holds the rim's ink and nothing else")
        #expect(result.retainedClusters.contains { $0.exactBounds == folio }, "the folio is a cluster of its own")
        // Every line under the rim's box keeps its last glyph.
        let lines = result.retainedClusters.filter { $0.exactBounds.minX == 220 }
        #expect(lines.count == 29)
        for line in lines { #expect(line.exactBounds.maxX == 980) }

        // A rim is one component; a line of text is many glyphs.
        let rimLargest = try #require(rimCluster.largestComponentPixels)
        #expect(rimLargest * 10 >= rimCluster.foregroundPixels * 9)
        let line = try #require(lines.first)
        let lineLargest = try #require(line.largestComponentPixels)
        #expect(lineLargest == 12 * 24)
        #expect(lineLargest * 10 < line.foregroundPixels)
    }

    @Test("A speck under the last line, inside the line's box but past the content box, is drawn and leaves the box alone")
    func speckUnderTheLastLineIsDrawn() throws {
        var plain = textPage()
        // A descender on the last line takes its box down to y = 1500.
        fill(&plain, Rect2I(x: 220, y: 1480, width: 12, height: 20))
        var page = plain
        // A speck 17 px under the line's x-height, too far for the closing brick, sticking out under the box.
        let speck = Rect2I(x: 700, y: 1497, width: 8, height: 8)
        fill(&page, speck)

        let clean = try #require(ContentBoxDetector().detect(in: plain, dpi: 600).contentBox)
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        #expect(clean.maxY == 1500)
        #expect(result.contentBox == clean)
        #expect(result.hangingMarks.contains(speck))
        #expect(!result.rejectedBoxes.contains(speck))
    }

    @Test("Pass 2 keeps a speck that meets a retained line's box when it trims something else")
    func speckUnderALineSurvivesTheTrim() throws {
        let line = ContentBoxDetector.Cluster(exactBounds: Rect2I(x: 200, y: 1400, width: 800, height: 100), foregroundPixels: 20_000)
        let block = ContentBoxDetector.Cluster(exactBounds: Rect2I(x: 200, y: 200, width: 800, height: 1100), foregroundPixels: 200_000)
        // A tall sliver beside the text makes the page too wide; pass 2 trims it.
        let sliver = ContentBoxDetector.Cluster(
            exactBounds: Rect2I(x: 1400, y: 300, width: 30, height: 600), foregroundPixels: 18_000, largestComponentPixels: 18_000)
        let speck = Rect2I(x: 700, y: 1497, width: 8, height: 8)
        let detection = ContentBoxDetector.DetectionResult(
            contentBox: Rect2I(x: 200, y: 200, width: 1230, height: 1300), mainBodyBox: block.exactBounds,
            retainedClusters: [block, line, sliver], rejectedClusters: [], hangingMarks: [speck], confidence: 1)
        let refined = ContentBoxDetector().refineWithCanonicalWidthPrior(detection, canonicalWidth: 800, dpi: 600)
        #expect(refined.rejectedClusters.contains { $0.box == sliver.exactBounds && $0.reason == .widthTrim })
        #expect(refined.hangingMarks == [speck])
    }

    // MARK: - The strip at the cut of a split scan (finding C1)

    /// Width and height of a split half (4 × 6 in at 600 dpi); the strip at the cut is 4 % of the width, 96 px.
    private let halfWidth = 2400
    private let halfHeight = 3600
    private let strip = 96

    @Test("Lines that reach into the strip at the cut set the box", arguments: [PageSide.rightRecto, .leftVerso])
    func linesReachingIntoTheStripSetTheBox(side: PageSide) throws {
        // The lines start (recto) or end (verso) 0.1 in from the cut.
        let lines = halfLines(side: side, fromCut: 60)
        var page = BinaryBitmap(width: halfWidth, height: halfHeight, initialBlack: false)
        for line in lines { drawLine(&page, line) }

        let result = ContentBoxDetector().detect(in: page, dpi: 600, splitSide: side)
        let box = try #require(result.contentBox)
        if side == .rightRecto { #expect(box.minX == 60) } else { #expect(box.maxX == halfWidth - 60) }
        // Every glyph within 0.3 in of the cut is inside the box and in a retained cluster.
        let nearCut = glyphs(of: lines).filter { side == .rightRecto ? $0.minX < 180 : $0.maxX > halfWidth - 180 }
        #expect(nearCut.count >= 3 * lines.count)
        for glyph in nearCut {
            #expect(box.intersection(glyph) == glyph)
            #expect(result.retainedClusters.contains { $0.exactBounds.intersection(glyph) == glyph })
        }
        #expect(!result.rejectedClusters.contains { $0.reason == .gutterStrip })
    }

    @Test("A crease in the strip is erased by its pixels and named; the box is that of the page without it",
          arguments: [PageSide.rightRecto, .leftVerso])
    func creaseInTheStripIsErased(side: PageSide) throws {
        var page = BinaryBitmap(width: halfWidth, height: halfHeight, initialBlack: false)
        for line in halfLines(side: side, fromCut: 60) { drawLine(&page, line) }
        // The border cleaner would take a crease that runs the full height; the detector must see it here.
        let detector = ContentBoxDetector(configuration: .init(cleanBordersFirst: false))
        let clean = try #require(detector.detect(in: page, dpi: 600, splitSide: side).contentBox)

        // A crease 6 px wide, 10 px from the cut, the full height of the page.
        let crease = side == .rightRecto
            ? Rect2I(x: 10, y: 0, width: 6, height: halfHeight)
            : Rect2I(x: halfWidth - 16, y: 0, width: 6, height: halfHeight)
        fill(&page, crease)
        let result = detector.detect(in: page, dpi: 600, splitSide: side)
        #expect(result.contentBox == clean)
        #expect(result.rejectedClusters.contains { $0.box == crease && $0.reason == .creaseSliver })
    }

    @Test("Glyph-sized blobs stacked in the strip, apart from the text, do not reach the box and are not a column of numbers",
          arguments: [300, 210])
    func blobsInTheStripStayOut(textGap: Int) throws {
        // Recto: the text starts `textGap` px after the strip; five blobs (24 × 40 px, the dots of a gutter shadow)
        // are stacked in the strip, at its inner edge.
        var page = BinaryBitmap(width: halfWidth, height: halfHeight, initialBlack: false)
        let textStart = strip + textGap
        for y in stride(from: 300, through: 3000, by: 42) { drawLine(&page, Rect2I(x: textStart, y: y, width: 1800, height: 24)) }
        let blobs = (0..<5).map { Rect2I(x: strip - 26, y: 600 + 200 * $0, width: 24, height: 40) }
        for blob in blobs { fill(&page, blob) }

        let result = ContentBoxDetector().detect(in: page, dpi: 600, splitSide: .rightRecto)
        let box = try #require(result.contentBox)
        #expect(box.minX == textStart)
        for blob in blobs { #expect(result.rejectedClusters.first { $0.box == blob }?.reason == .gutterStrip) }
    }

    // MARK: - A crease joined to the letters beside it (session 3, open point 1)

    /// The shapes of crease the tests draw: the crease's left edge at row `y`, in the recto frame (distance from
    /// the cut). The crease is 6 px wide and runs the full height of the half.
    enum CreaseShape: String, CaseIterable, CustomTestStringConvertible {
        case straight, tilted, bowed
        var testDescription: String { rawValue }

        func left(_ y: Int, height: Int) -> Int {
            let t = Double(y - height / 2)
            switch self {
            case .straight: return 20
            // 1 degree: from 9 px at the head to 71 px at the foot.
            case .tilted: return Int((40 + t * tan(Double.pi / 180)).rounded())
            // Bowed 20 px towards the text at mid-height.
            case .bowed:
                let u = t / Double(height / 2)
                return Int((30 + 20 * (1 - u * u)).rounded())
            }
        }
    }

    /// Width of the crease the tests draw.
    private let creaseWidth = 6
    /// What the spine's erasure may take beyond the crease's own edge (the pad, 0.004 in, and a pixel of rounding).
    private let spinePad = 4

    /// A half with a crease of `shape` and lines of glyphs from y = 300 to 3000. Each line starts with a block
    /// 36 × 24 px (a letter joined to the crease or its shadow), then glyphs of `drawLine`. On every second line,
    /// when `touching`, the first block touches the crease; the others start 14 px from it. Built in the recto
    /// frame and mirrored for a verso.
    /// - Returns: The page, the touched first blocks and the lines, in the recto frame.
    private func creasePage(
        _ shape: CreaseShape, side: PageSide, touching: Bool = true
    ) -> (page: BinaryBitmap, touched: [Rect2I], lines: [Rect2I]) {
        var page = BinaryBitmap(width: halfWidth, height: halfHeight, initialBlack: false)
        var touched: [Rect2I] = []
        var lines: [Rect2I] = []
        for (index, y) in stride(from: 300, through: 3000, by: 42).enumerated() {
            let right = (y..<(y + 24)).map { shape.left($0, height: halfHeight) + creaseWidth }.max() ?? 0
            let touches = touching && index % 2 == 0
            let block = Rect2I(x: touches ? right : right + 14, y: y, width: 36, height: 24)
            if touches { touched.append(block) }
            fill(&page, block)
            let rest = Rect2I(x: block.maxX + 6, y: y, width: 1500, height: 24)
            drawLine(&page, rest)
            lines.append(block.union(rest))
        }
        for y in 0..<halfHeight {
            let left = shape.left(y, height: halfHeight)
            fill(&page, Rect2I(x: left, y: y, width: creaseWidth, height: 1))
        }
        return (side == .leftVerso ? mirrored(page) : page, touched, lines)
    }

    /// The crease's right edge (the side of the text) at row `y`, in the recto frame.
    private func creaseRight(_ shape: CreaseShape, _ y: Int) -> Int { shape.left(y, height: halfHeight) + creaseWidth }

    /// A page bitmap mirrored left to right.
    private func mirrored(_ page: borrowing BinaryBitmap) -> BinaryBitmap {
        var out = BinaryBitmap(width: page.width, height: page.height, initialBlack: false)
        for y in 0..<page.height {
            for x in 0..<page.width where page[x, y] { out[page.width - 1 - x, y] = true }
        }
        return out
    }

    /// A rectangle between the recto frame and the page of `side` (the mirror is its own inverse).
    private func frame(_ rect: Rect2I, _ side: PageSide) -> Rect2I {
        side == .leftVerso ? Rect2I(minX: halfWidth - rect.maxX, minY: rect.minY, maxX: halfWidth - rect.minX, maxY: rect.maxY) : rect
    }

    /// Detects (without the border cleaner, which would take a crease that runs the full height), lays the half out
    /// as a one-page book and renders it.
    private func detectAndRender(
        _ page: borrowing BinaryBitmap, side: PageSide
    ) throws -> (ContentBoxDetector.DetectionResult, MarginHarmonizer.PageLayoutPlan, BinaryBitmap) {
        let detection = ContentBoxDetector(configuration: .init(cleanBordersFirst: false)).detect(in: page, dpi: 600, splitSide: side)
        let harmonizer = MarginHarmonizer()
        let model = harmonizer.harmonizeBook(pages: [
            MarginHarmonizer.PageInput(
                pageIndex: 0, side: side == .leftVerso ? .verso : .recto,
                pageSize: Size2I(width: page.width, height: page.height), dpi: 600, detection: detection
            )
        ])
        let plan = try #require(model.pagePlans.first)
        return (detection, plan, harmonizer.renderPage(from: page, plan: plan))
    }

    /// Whether the rendered page draws the source pixel at `(x, y)` of the recto frame.
    private func drawn(_ x: Int, _ y: Int, side: PageSide, plan: MarginHarmonizer.PageLayoutPlan, rendered: borrowing BinaryBitmap) -> Bool {
        guard let box = plan.sourceContentBox else { return false }
        let px = side == .leftVerso ? halfWidth - 1 - x : x
        return rendered.isBlack(x: plan.destinationOrigin.x + px - box.minX, y: plan.destinationOrigin.y + y - box.minY) == true
    }

    @Test("A crease that touches the first letter of every second line takes only its spine; the letters set the box and are drawn",
          arguments: [CreaseShape.straight, .tilted, .bowed], [PageSide.rightRecto, .leftVerso])
    func creaseJoinedToLettersLosesOnlyItsSpine(shape: CreaseShape, side: PageSide) throws {
        let (page, touched, lines) = creasePage(shape, side: side)
        let (result, plan, rendered) = try detectAndRender(page, side: side)
        let box = frame(try #require(result.contentBox), side)

        // No retained cluster reaches over the crease beyond the pad.
        for cluster in result.retainedClusters.map({ frame($0.exactBounds, side) }) {
            let reach = (cluster.minY..<cluster.maxY).map { creaseRight(shape, $0) }.max() ?? 0
            #expect(cluster.minX >= reach - 3, "cluster \(cluster) reaches over the crease (right edge \(reach))")
        }
        let retained = result.retainedClusters.map { frame($0.exactBounds, side) }
        let pieces = result.creaseJoinedPieces.map { frame($0, side) }
        #expect(touched.count == 33)
        for block in touched {
            // The block from the spine on is inside the box and in a retained cluster's rectangle.
            let spine = (block.minY..<block.maxY).map { creaseRight(shape, $0) }.max() ?? 0
            let kept = Rect2I(minX: spine + spinePad, minY: block.minY, maxX: block.maxX, maxY: block.maxY)
            #expect(box.intersection(kept) == kept, "block \(block) is cut by the box \(box)")
            #expect(retained.contains { $0.intersection(kept) == kept }, "block \(block) is in no retained cluster")
            // It is named among the pieces freed from the crease.
            #expect(pieces.contains { $0.intersection(block) != nil }, "block \(block) is not among the joined pieces")
            // Rendered: every pixel of the block more than 0.02 in from the crease is drawn.
            var missing = 0
            for y in block.minY..<block.maxY {
                for x in max(block.minX, creaseRight(shape, y) + 12)..<block.maxX where !drawn(x, y, side: side, plan: plan, rendered: rendered) {
                    missing += 1
                }
            }
            #expect(missing == 0, "\(missing) pixels of block \(block) are not drawn")
        }
        // Every piece named is one of the touched blocks (no crease residue counts).
        for piece in pieces { #expect(touched.contains { $0.intersection(piece) != nil }, "piece \(piece) is not a letter") }
        // No crease pixel is drawn in the rows between lines.
        var creaseDrawn = 0
        for (line, next) in zip(lines, lines.dropFirst()) {
            for y in line.maxY..<next.minY {
                let left = shape.left(y, height: halfHeight)
                for x in left..<(left + creaseWidth) where drawn(x, y, side: side, plan: plan, rendered: rendered) { creaseDrawn += 1 }
            }
        }
        #expect(creaseDrawn == 0, "\(creaseDrawn) crease pixels drawn between lines")
        #expect(result.rejectedClusters.contains { $0.reason == .creaseSliver })
    }

    @Test("A crease that touches nothing is erased whole and named by its box, as before; no piece is freed",
          arguments: [CreaseShape.straight, .tilted, .bowed], [PageSide.rightRecto, .leftVerso])
    func creaseTouchingNothingIsErasedWhole(shape: CreaseShape, side: PageSide) throws {
        let (page, touched, _) = creasePage(shape, side: side, touching: false)
        #expect(touched.isEmpty)
        let detector = ContentBoxDetector(configuration: .init(cleanBordersFirst: false))
        let result = detector.detect(in: page, dpi: 600, splitSide: side)
        // The same page without the crease.
        var plain = page
        for y in 0..<halfHeight {
            let left = shape.left(y, height: halfHeight)
            for x in left..<(left + creaseWidth) { plain[side == .leftVerso ? halfWidth - 1 - x : x, y] = false }
        }
        let clean = detector.detect(in: plain, dpi: 600, splitSide: side)
        let lefts = (0..<halfHeight).map { shape.left($0, height: halfHeight) }
        let crease = frame(Rect2I(minX: lefts.min() ?? 0, minY: 0, maxX: (lefts.max() ?? 0) + creaseWidth, maxY: halfHeight), side)
        #expect(result.contentBox == clean.contentBox)
        #expect(result.retainedClusters == clean.retainedClusters)
        #expect(result.creaseJoinedPieces.isEmpty)
        #expect(result.rejectedClusters.filter { $0.reason == .creaseSliver }.map(\.box) == [crease])
    }

    @Test("A crease whose spine frees only a sliver of its shadow, which joins no line, is erased whole as before")
    func creaseFreeingOnlyASliverIsErasedWhole() throws {
        var page = BinaryBitmap(width: halfWidth, height: halfHeight, initialBlack: false)
        for y in stride(from: 300, through: 3000, by: 42) { drawLine(&page, Rect2I(x: 200, y: y, width: 1500, height: 24)) }
        let detector = ContentBoxDetector(configuration: .init(cleanBordersFirst: false))
        let clean = try #require(detector.detect(in: page, dpi: 600, splitSide: .rightRecto).contentBox)
        // A straight crease with a flank 16 px wide and 40 px tall on its text side, far from the lines.
        let crease = Rect2I(x: 20, y: 0, width: 6, height: halfHeight)
        let flank = Rect2I(x: 26, y: 1000, width: 16, height: 40)
        fill(&page, crease)
        fill(&page, flank)
        let result = detector.detect(in: page, dpi: 600, splitSide: .rightRecto)
        #expect(result.contentBox == clean)
        #expect(result.creaseJoinedPieces.isEmpty)
        #expect(result.rejectedClusters.filter { $0.reason == .creaseSliver }.map(\.box) == [crease.union(flank)])
        #expect(!result.rejectedClusters.contains { $0.reason != .creaseSliver })
    }

    @Test("Of two creases, the one joined to a line takes only its spine; the other, whose flank lies inside a paragraph's box but joins it not, is erased whole")
    func twoCreasesOneJoined() throws {
        var page = BinaryBitmap(width: halfWidth, height: halfHeight, initialBlack: false)
        for y in stride(from: 300, through: 1500, by: 42) { drawLine(&page, Rect2I(x: 200, y: y, width: 1500, height: 24)) }
        // A paragraph whose lines fuse (6 px apart). Its first line starts at x = 4 and crosses crease A; the others
        // start at x = 160, 78 px from crease B's flank.
        let first = Rect2I(x: 4, y: 1600, width: 1650, height: 24)
        fill(&page, first)
        for y in stride(from: 1630, through: 2170, by: 30) { drawLine(&page, Rect2I(x: 160, y: y, width: 1490, height: 24)) }
        for y in stride(from: 2400, through: 3000, by: 42) { drawLine(&page, Rect2I(x: 200, y: y, width: 1500, height: 24)) }
        let creaseA = Rect2I(x: 60, y: 0, width: 6, height: 1700)
        let creaseB = Rect2I(x: 60, y: 1800, width: 6, height: halfHeight - 1800)
        let flank = Rect2I(x: 66, y: 2000, width: 16, height: 40)
        for rect in [creaseA, creaseB, flank] { fill(&page, rect) }

        let result = ContentBoxDetector(configuration: .init(cleanBordersFirst: false)).detect(in: page, dpi: 600, splitSide: .rightRecto)
        let paragraph = try #require(result.retainedClusters.first { $0.exactBounds.minX <= first.minX })
        #expect(paragraph.exactBounds.intersection(flank) == flank, "the flank lies inside the paragraph's box")
        // Crease B is erased whole with its flank: one box, and the flank is no freed piece.
        #expect(result.rejectedClusters.contains { $0.reason == .creaseSliver && $0.box == creaseB.union(flank) })
        #expect(!result.creaseJoinedPieces.contains { $0.intersection(flank) != nil })
        #expect(!result.rejectedClusters.contains { $0.box == flank })
        // Crease A gave up only its spine: the start of the first line is a joined piece and sets the box.
        #expect(result.creaseJoinedPieces.contains { $0.minX == first.minX })
        #expect(result.contentBox?.minX == first.minX)
    }

    @Test("A group of glyphs joined in the strip (a pilcrow and the letters under it, 0.3 in tall) is no crease: it stays on the page")
    func glyphGroupInTheStripIsNoCrease() throws {
        // A half 4800 px wide (the strip is 192 px), as on simpson.1968 p12 (a component 161 × 191 px in a strip of 288).
        let width = 4800
        var page = BinaryBitmap(width: width, height: halfHeight, initialBlack: false)
        for y in stride(from: 300, through: 3000, by: 42) where y < 960 || y > 1240 {
            drawLine(&page, Rect2I(x: 300, y: y, width: 3000, height: 24))
        }
        // A pilcrow 40 × 75 px; a letter under it to the left, touching its corner; a letter under that to the
        // right, touching it, 20 px from its line. One component 195 × 130 px.
        let parts = [
            Rect2I(x: 100, y: 1000, width: 40, height: 75), Rect2I(x: 40, y: 1074, width: 61, height: 61),
            Rect2I(x: 100, y: 1134, width: 70, height: 61),
        ]
        for part in parts { fill(&page, part) }
        drawLine(&page, Rect2I(x: 190, y: 1150, width: 3000, height: 24))
        let group = parts.dropFirst().reduce(parts[0]) { $0.union($1) }
        #expect(group.height > 180 && group.height < 2 * group.width)

        let result = ContentBoxDetector(configuration: .init(cleanBordersFirst: false)).detect(in: page, dpi: 600, splitSide: .rightRecto)
        let plan = try #require(MarginHarmonizer().harmonizeBook(pages: [
            MarginHarmonizer.PageInput(pageIndex: 0, side: .recto, pageSize: Size2I(width: width, height: halfHeight), dpi: 600, detection: result)
        ]).pagePlans.first)
        let rendered = MarginHarmonizer().renderPage(from: page, plan: plan)
        func drawn(_ x: Int, _ y: Int) -> Bool {
            guard let box = plan.sourceContentBox else { return false }
            return rendered.isBlack(x: plan.destinationOrigin.x + x - box.minX, y: plan.destinationOrigin.y + y - box.minY) == true
        }
        #expect(!result.rejectedClusters.contains { $0.reason == .creaseSliver })
        #expect(result.creaseJoinedPieces.isEmpty)
        #expect(result.contentBox?.minX == group.minX)
        var missing = 0
        for part in parts {
            for y in part.minY..<part.maxY {
                for x in part.minX..<part.maxX where !drawn(x, y) { missing += 1 }
            }
        }
        #expect(missing == 0, "\(missing) pixels of the group are not drawn")
    }

    @Test("A shadow band 0.15 in wide and 2.5 in tall in the strip has no spine and is erased whole", arguments: [false, true])
    func shadowBandIsErasedWhole(touching: Bool) throws {
        var page = BinaryBitmap(width: halfWidth, height: halfHeight, initialBlack: false)
        let band = Rect2I(x: 3, y: 1000, width: 90, height: 1500)
        // Lines start beyond the strip; when `touching`, every second line starts with a block that touches the band.
        var touched: [Rect2I] = []
        for (index, y) in stride(from: 300, through: 3000, by: 42).enumerated() {
            drawLine(&page, Rect2I(x: 110, y: y, width: 1500, height: 24))
            if touching, index % 2 == 0, y >= band.minY, y + 24 <= band.maxY {
                let block = Rect2I(x: band.maxX, y: y, width: 12, height: 24)
                fill(&page, block)
                touched.append(block)
            }
        }
        let detector = ContentBoxDetector(configuration: .init(cleanBordersFirst: false))
        let clean = try #require(detector.detect(in: page, dpi: 600, splitSide: .rightRecto).contentBox)
        fill(&page, band)
        let result = detector.detect(in: page, dpi: 600, splitSide: .rightRecto)
        // The band's component is cut at the strip's edge: it takes the part of each block inside the strip.
        let whole = touched.reduce(band) { $0.union(Rect2I(minX: $1.minX, minY: $1.minY, maxX: min($1.maxX, strip), maxY: $1.maxY)) }
        #expect(result.rejectedClusters.filter { $0.reason == .creaseSliver }.map(\.box) == [whole])
        #expect(result.creaseJoinedPieces.isEmpty)
        if !touching { #expect(result.contentBox == clean) }
    }

    @Test("The pieces freed from a crease are written only when there are some, and read from results without them")
    func creaseJoinedPiecesCoding() throws {
        let piece = Rect2I(x: 30, y: 300, width: 36, height: 24)
        let with = ContentBoxDetector.DetectionResult(
            contentBox: piece, mainBodyBox: piece, retainedClusters: [], rejectedClusters: [], creaseJoinedPieces: [piece], confidence: 1)
        let without = ContentBoxDetector.DetectionResult(
            contentBox: piece, mainBodyBox: piece, retainedClusters: [], rejectedClusters: [], confidence: 1)
        let encoder = JSONEncoder()
        #expect(String(decoding: try encoder.encode(with), as: UTF8.self).contains("creaseJoinedPieces"))
        #expect(!String(decoding: try encoder.encode(without), as: UTF8.self).contains("creaseJoinedPieces"))
        let decoder = JSONDecoder()
        #expect(try decoder.decode(ContentBoxDetector.DetectionResult.self, from: try encoder.encode(with)) == with)
        #expect(try decoder.decode(ContentBoxDetector.DetectionResult.self, from: try encoder.encode(without)).creaseJoinedPieces.isEmpty)
    }

    // MARK: - Headers and folios in the outer edge strip (finding A1)

    /// A scan of 3400 × 5000 px: the outer edge strip is 175 px tall at the head and the foot, the tolerance on
    /// the body's columns 136 px.
    private let scanWidth = 3400
    private let scanHeight = 5000

    @Test("Rule A: a header and a folio wholly inside the top strip, 8 px above the body, are kept")
    func headerAndFolioInTheTopStripAreKept() throws {
        // flannery.2001: header 831 × 87 px and folio 37 × 57 px ending at y = 175, the strip's edge, 8 px above
        // the body. The body's top is a short last line of a paragraph, away from the header.
        var page = BinaryBitmap(width: scanWidth, height: scanHeight, initialBlack: false)
        drawLine(&page, Rect2I(x: 400, y: 183, width: 594, height: 40))
        for y in stride(from: 240, through: 4600, by: 56) { drawLine(&page, Rect2I(x: 400, y: y, width: 2594, height: 40)) }
        let header = Rect2I(x: 1300, y: 88, width: 831, height: 87)
        let folio = Rect2I(x: 2957, y: 118, width: 37, height: 57)
        drawLine(&page, header)
        fill(&page, folio)

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        let box = try #require(result.contentBox)
        #expect(box.minY == header.minY)
        for part in [header, folio] {
            #expect(result.retainedClusters.contains { $0.exactBounds == part })
            #expect(!result.rejectedClusters.contains { $0.box == part })
        }
    }

    @Test("Rule A at the foot: a short folio is kept, a wide line (a download stamp) is not")
    func folioAtTheFootIsKeptButNotAStamp() throws {
        var page = BinaryBitmap(width: scanWidth, height: scanHeight, initialBlack: false)
        for y in stride(from: 600, through: 4660, by: 56) { drawLine(&page, Rect2I(x: 400, y: y, width: 2594, height: 40)) }
        // The bottom strip starts at y = 4825; the body ends at 4672. "Digitized by Google": 1378 × 70 px, level
        // with the folio, so it must not be taken as on the folio's line (rule B) either.
        let stamp = Rect2I(x: 1000, y: 4830, width: 1378, height: 70)
        let folio = Rect2I(x: 2900, y: 4830, width: 40, height: 57)
        drawLine(&page, stamp)
        fill(&page, folio)

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        let box = try #require(result.contentBox)
        #expect(box.maxY == folio.maxY)
        #expect(result.retainedClusters.contains { $0.exactBounds == folio })
        #expect(result.rejectedClusters.first { $0.box == stamp }?.reason == .outerEdge)
    }

    @Test("A line that touches the border of the scan is not taken for a header")
    func lineTouchingTheBorderIsNotAHeader() throws {
        var page = BinaryBitmap(width: scanWidth, height: scanHeight, initialBlack: false)
        drawLine(&page, Rect2I(x: 400, y: 183, width: 594, height: 40))
        for y in stride(from: 240, through: 4600, by: 56) { drawLine(&page, Rect2I(x: 400, y: y, width: 2594, height: 40)) }
        let line = Rect2I(x: 1300, y: 1, width: 831, height: 59)
        drawLine(&page, line)

        let result = ContentBoxDetector(configuration: .init(cleanBordersFirst: false)).detect(in: page, dpi: 600)
        #expect(try #require(result.contentBox).minY == 183)
        #expect(result.rejectedClusters.first { $0.box == line }?.reason == .outerEdge)
    }

    @Test("Rule B: a folio in the top strip, level with a header that reaches the interior, is kept")
    func folioLevelWithAHeaderIsKept() throws {
        // The folio (150 × 76 px) stands wholly in the top strip, more than 0.35 in above the body; the header
        // beside it reaches below the strip's edge (y = 175) and is kept as a header.
        var page = BinaryBitmap(width: scanWidth, height: scanHeight, initialBlack: false)
        for y in stride(from: 600, through: 4600, by: 56) { drawLine(&page, Rect2I(x: 400, y: y, width: 2594, height: 40)) }
        let header = Rect2I(x: 1300, y: 100, width: 831, height: 87)
        let folio = Rect2I(x: 2844, y: 99, width: 150, height: 76)
        drawLine(&page, header)
        fill(&page, folio)

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        #expect(result.retainedClusters.contains { $0.exactBounds == header })
        #expect(result.retainedClusters.contains { $0.exactBounds == folio })
        #expect(try #require(result.contentBox).minY == folio.minY)
    }

    @Test("Rule C, then B: the rule under a header in the top strip, and the folio beside the header, are kept")
    func ruleOfAHeaderAndItsFolioAreKept() throws {
        // flannery.2001 scan 15: header 444 × 89, a rule 2528 × 20 px 18 px under it, a folio 111 × 57 px left of
        // the body's columns. All three lie wholly in the top strip (175 px).
        var page = BinaryBitmap(width: 3600, height: scanHeight, initialBlack: false)
        for y in stride(from: 200, through: 4600, by: 56) { drawLine(&page, Rect2I(x: 600, y: y, width: 2400, height: 40)) }
        let header = Rect2I(x: 1600, y: 40, width: 444, height: 89)
        let rule = Rect2I(x: 440, y: 147, width: 2528, height: 20)
        let folio = Rect2I(x: 340, y: 60, width: 111, height: 57)
        drawLine(&page, header)
        fill(&page, rule)
        fill(&page, folio)

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        for part in [header, rule, folio] {
            #expect(result.retainedClusters.contains { $0.exactBounds == part })
        }
        let box = try #require(result.contentBox)
        #expect(box.minY == header.minY && box.minX == folio.minX)
    }

    @Test("Step 4 keeps a folio at the head corner of a narrow block")
    func folioAtTheCornerOfANarrowBlockIsKept() throws {
        // A block 1000 px wide; the folio (114 × 57 px) stands above it at its right corner, past a gap of 20 px.
        var page = BinaryBitmap(width: scanWidth, height: scanHeight, initialBlack: false)
        for y in stride(from: 600, through: 4400, by: 56) { drawLine(&page, Rect2I(x: 1200, y: y, width: 1000, height: 40)) }
        let folio = Rect2I(x: 2220, y: 400, width: 114, height: 57)
        fill(&page, folio)

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        #expect(result.retainedClusters.contains { $0.exactBounds == folio })
        #expect(!result.rejectedClusters.contains { $0.box == folio })
        #expect(try #require(result.contentBox).maxX == folio.maxX)
    }

    @Test("Rule B on a camera page: a folio level with a retained header is kept")
    func folioLevelWithAHeaderOnACameraPage() throws {
        // The body is 2000 px tall, so a header must lie within 80 px of it. The folio stands higher than the
        // header (its top level with the header's top): 101 px from the body, it fails the header test alone.
        var page = BinaryBitmap(width: scanWidth, height: scanHeight, initialBlack: false)
        for y in stride(from: 560, through: 2520, by: 56) { drawLine(&page, Rect2I(x: 600, y: y, width: 2200, height: 40)) }
        let header = Rect2I(x: 1200, y: 400, width: 800, height: 89)
        let folio = Rect2I(x: 2684, y: 400, width: 116, height: 59)
        drawLine(&page, header)
        fill(&page, folio)

        let strict = ContentBoxDetector(configuration: .init(strictMargins: true))
        let result = strict.detect(in: page, dpi: 600)
        #expect(result.retainedClusters.contains { $0.exactBounds == header })
        #expect(result.retainedClusters.contains { $0.exactBounds == folio })
        #expect(!result.rejectedClusters.contains { $0.box == folio })
    }

    // MARK: - Helpers

    /// Lines of a split half from y = 300 to 3000, 1794 px long (100 glyphs), starting (recto) or ending (verso)
    /// `fromCut` px from the cut.
    private func halfLines(side: PageSide, fromCut: Int) -> [Rect2I] {
        stride(from: 300, through: 3000, by: 42).map { y in
            side == .rightRecto
                ? Rect2I(x: fromCut, y: y, width: 1794, height: 24)
                : Rect2I(x: halfWidth - fromCut - 1794, y: y, width: 1794, height: 24)
        }
    }

    /// The glyphs `drawLine` draws for `lines`.
    private func glyphs(of lines: [Rect2I]) -> [Rect2I] {
        lines.flatMap { line in
            stride(from: line.minX, to: line.maxX, by: 18).map { Rect2I(x: $0, y: line.minY, width: min(12, line.maxX - $0), height: line.height) }
        }
    }

    /// A page of 1200 × 1800 px: lines of "type" from x = 220 to 980, 24 px tall, every 42 px from y = 280.
    private func textPage() -> BinaryBitmap {
        var bitmap = BinaryBitmap(width: 1200, height: 1800, initialBlack: false)
        for y in stride(from: 280, through: 1456, by: 42) { drawLine(&bitmap, Rect2I(x: 220, y: y, width: 760, height: 24)) }
        return bitmap
    }

    /// A line of glyphs 12 px wide, 6 px apart, filling `rect`.
    private func drawLine(_ bitmap: inout BinaryBitmap, _ rect: Rect2I) {
        var x = rect.minX
        while x < rect.maxX {
            fill(&bitmap, Rect2I(x: x, y: rect.minY, width: min(12, rect.maxX - x), height: rect.height))
            x += 18
        }
    }

    private func fill(_ bitmap: inout BinaryBitmap, _ rect: Rect2I) {
        for y in max(0, rect.minY)..<min(bitmap.height, rect.maxY) {
            for x in max(0, rect.minX)..<min(bitmap.width, rect.maxX) { bitmap.setPixel(x: x, y: y, isBlack: true) }
        }
    }
}

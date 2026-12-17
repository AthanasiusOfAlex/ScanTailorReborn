import Testing
import ScanTailorContracts
@testable import ScanTailorCore

/// Strokes along the border of the scan (session 6, scan edges). The edge of the scanner glass, of the copier's
/// platen or of a camera slice leaves a thin line a few pixels from the border of the bitmap. Where line ends touch
/// it, the closing fused the line with the text into one cluster, so the content box reached the scan's corner
/// (gury.1866 p13, belmans.1979 p17 to p29, miranda.2014.01 p4, vasquez.1631 p1). A stroke parallel to a border,
/// within 0.03 in of it, at least 0.5 in long and at most 0.06 in thick, is cut up to its inner edge plus 0.01 in for
/// the clustering only, as the crease's spine is: it comes back as a cluster of its own, judged like any other, and
/// the line ends that touched it stay with their lines.
@Suite("Scan-edge strokes: cut for the clustering, line ends stay")
struct ScanEdgeStrokeTests {
    static let width = 3660, height = 5702

    /// gury.1866 p13: a header at y = 200 and lines below, all ending at x = 3634; an L of 16 px along the top
    /// (y 2 to 18, from x 2400) and down the right border (x 3640 to 3656, y 2 to 2866). Ten lines in the rows of the
    /// right leg touch it through their last glyph. Returns the page, the header, the lines and the touching lines.
    func lShapedEdgePage() -> (page: BinaryBitmap, header: Rect2I, lines: [Rect2I], touching: [Rect2I], legs: [Rect2I]) {
        var page = BinaryBitmap(width: Self.width, height: Self.height, initialBlack: false)
        let header = glyphs(&page, x: 1500, y: 200, width: 700)
        var lines: [Rect2I] = []
        for i in 0..<66 { lines.append(glyphs(&page, x: 700, y: 320 + 70 * i, width: 2934)) }
        let top = Rect2I(minX: 2400, minY: 2, maxX: 3656, maxY: 18)
        let right = Rect2I(minX: 3640, minY: 2, maxX: 3656, maxY: 2866)
        fill(&page, top)
        fill(&page, right)
        var touching: [Rect2I] = []
        for i in stride(from: 4, to: 36, by: 3) where touching.count < 10 {
            // The last glyph (3620 to 3634) runs on into the leg.
            fill(&page, Rect2I(minX: 3634, minY: lines[i].minY, maxX: 3640, maxY: lines[i].maxY))
            touching.append(lines[i])
        }
        return (page, header, lines, touching, [top, right])
    }

    @Test("An L-shaped scan-edge line fused with line ends: the header sets the top, the legs are rejected, every letter is drawn",
          arguments: [false, true])
    func scanEdgeLineFusedWithLineEnds(cleanBordersFirst: Bool) throws {
        let (page, header, lines, touching, legs) = lShapedEdgePage()
        let detection = ContentBoxDetector(configuration: .init(cleanBordersFirst: cleanBordersFirst)).detect(in: page, dpi: 600)
        let box = try #require(detection.contentBox)
        #expect(box.minY == header.minY, "the header sets the top: \(box)")
        #expect(box.maxX <= 3634, "the box stops at the line ends: \(box)")
        for cluster in detection.retainedClusters {
            let b = cluster.exactBounds
            #expect(b.minX > 3 && b.minY > 3 && b.maxX < Self.width - 3 && b.maxY < Self.height - 3,
                    "retained cluster \(b) touches the border")
        }
        for leg in legs {
            let holder = detection.rejectedClusters.first { holds($0.box, leg) }
            #expect(holder != nil, "leg \(leg) is in a rejected cluster")
            if let holder { #expect([.borderLine, .outerEdge].contains(holder.reason), "leg \(leg): \(holder.reason)") }
        }

        // Rendered: every letter pixel more than 0.01 in from the leg is drawn; no pixel of the legs is.
        let harmonizer = MarginHarmonizer()
        let model = harmonizer.harmonizeBook(pages: [
            MarginHarmonizer.PageInput(
                pageIndex: 0, side: .recto, pageSize: Size2I(width: page.width, height: page.height), dpi: 600, detection: detection
            )
        ])
        let plan = try #require(model.pagePlans.first)
        let rendered = harmonizer.renderPage(from: page, plan: plan)
        let source = try #require(plan.sourceContentBox)
        func drawn(_ r: Rect2I) -> Int {
            guard let inside = r.intersection(source) else { return 0 }
            return rendered.cropped(to: inside.offsetBy(dx: plan.destinationOrigin.x - source.minX, dy: plan.destinationOrigin.y - source.minY)).countBlackPixels()
        }
        for line in lines + [header] {
            let letters = Rect2I(minX: line.minX, minY: line.minY, maxX: min(line.maxX, 3634), maxY: line.maxY)
            #expect(drawn(letters) == page.cropped(to: letters).countBlackPixels(), "line \(letters) is whole")
        }
        #expect(touching.count == 10)
        for leg in legs { #expect(drawn(leg) == 0, "leg \(leg) is not drawn") }
    }

    @Test("Guard: print that runs off the right border, with no stroke, is not cut and sets the box")
    func printOffTheEdgeStays() throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height, initialBlack: false)
        // Dictionary lines cut by the slice edge (simpson.1968 p13): glyphs to the last column.
        for i in 0..<66 {
            glyphs(&page, x: 700, y: 320 + 70 * i, width: 2946)
            fill(&page, Rect2I(minX: 3646, minY: 320 + 70 * i, maxX: Self.width, maxY: 360 + 70 * i))
        }
        #expect(ContentBoxDetector.scanEdgeStrokes(in: page, scale: 1).isEmpty)
        let detection = ContentBoxDetector(configuration: .init(cleanBordersFirst: false)).detect(in: page, dpi: 600)
        #expect(try #require(detection.contentBox).maxX == Self.width)
    }

    @Test("Guard: a printed rule 0.1 in inside the border, with letters touching it, is no scan-edge stroke")
    func ruleInsideTheBorderIsNotCut() {
        var page = BinaryBitmap(width: Self.width, height: Self.height, initialBlack: false)
        let rule = Rect2I(minX: Self.width - 66, minY: 300, maxX: Self.width - 60, maxY: 5000)
        fill(&page, rule)
        for i in 0..<66 {
            glyphs(&page, x: 700, y: 320 + 70 * i, width: 2880)
            if i % 4 == 0 { fill(&page, Rect2I(minX: 3580, minY: 320 + 70 * i, maxX: rule.minX, maxY: 360 + 70 * i)) }
        }
        #expect(ContentBoxDetector.scanEdgeStrokes(in: page, scale: 1).isEmpty)
    }

    @Test("Guard: a diagonal streak touching the left border is no scan-edge stroke")
    func diagonalStreakIsNotCut() {
        var page = BinaryBitmap(width: Self.width, height: Self.height, initialBlack: false)
        // donagan.1977 p14: a streak from the border at y = 1721 to x = 256 at y = 2666, 3 px thick.
        for y in 1721..<2666 {
            let x = (y - 1721) * 256 / (2666 - 1721)
            fill(&page, Rect2I(x: x, y: y, width: 3, height: 1))
        }
        #expect(ContentBoxDetector.scanEdgeStrokes(in: page, scale: 1).isEmpty)
    }

    @Test("The cut takes the stroke up to its inner edge plus 0.01 in, and nothing beyond", arguments: [0, 1, 2, 3])
    func cutReachesTheInnerEdgePlusPad(side: Int) throws {
        // A stroke 14 px thick, 6 px from the border, 2 in long; a glyph touches its inner side.
        var page = BinaryBitmap(width: 2000, height: 2400, initialBlack: false)
        let (stroke, glyph): (Rect2I, Rect2I)
        switch side {
        case 0: stroke = Rect2I(minX: 6, minY: 400, maxX: 20, maxY: 1600); glyph = Rect2I(minX: 20, minY: 800, maxX: 60, maxY: 840)
        case 1: stroke = Rect2I(minX: 1980, minY: 400, maxX: 1994, maxY: 1600); glyph = Rect2I(minX: 1940, minY: 800, maxX: 1980, maxY: 840)
        case 2: stroke = Rect2I(minX: 400, minY: 6, maxX: 1600, maxY: 20); glyph = Rect2I(minX: 800, minY: 20, maxX: 840, maxY: 60)
        default: stroke = Rect2I(minX: 400, minY: 2380, maxX: 1600, maxY: 2394); glyph = Rect2I(minX: 800, minY: 2340, maxX: 840, maxY: 2380)
        }
        fill(&page, stroke)
        fill(&page, glyph)
        let cuts = ContentBoxDetector.scanEdgeStrokes(in: page, scale: 1)
        #expect(cuts.count == 1)
        let cut = try #require(cuts.first)
        let pad = 6
        let expected: Rect2I
        switch side {
        case 0: expected = Rect2I(minX: stroke.minX, minY: stroke.minY, maxX: stroke.maxX + pad, maxY: stroke.maxY)
        case 1: expected = Rect2I(minX: stroke.minX - pad, minY: stroke.minY, maxX: stroke.maxX, maxY: stroke.maxY)
        case 2: expected = Rect2I(minX: stroke.minX, minY: stroke.minY, maxX: stroke.maxX, maxY: stroke.maxY + pad)
        default: expected = Rect2I(minX: stroke.minX, minY: stroke.minY - pad, maxX: stroke.maxX, maxY: stroke.maxY)
        }
        #expect(cut.component.boundingBox == expected)
        #expect(cut.component.pixelCount == stroke.width * stroke.height + glyph.width * pad)
    }

    @Test("A ragged tip past the end of the stroke's run goes with the stroke; a line that runs into the band does not")
    func raggedTipGoesWithTheStroke() throws {
        // cajetan-ii-ii-64-7 p2: the scan-edge line ends in a tip 0.03 x 0.11 in that leans off the run.
        var page = BinaryBitmap(width: 2000, height: 2400, initialBlack: false)
        let stroke = Rect2I(minX: 4, minY: 1000, maxX: 18, maxY: 2000)
        // The tip stands 2 px above the run: the closing joined it to the stroke, the pixels do not.
        let tip = Rect2I(minX: 8, minY: 936, maxX: 22, maxY: 998)
        // Below the stroke's foot, a line of type starts in the band and touches the stroke.
        let line = Rect2I(minX: 18, minY: 1990, maxX: 900, maxY: 2030)
        for r in [stroke, tip, line] { fill(&page, r) }
        let cut = try #require(ContentBoxDetector.scanEdgeStrokes(in: page, scale: 1).first)
        #expect(cut.component.boundingBox.minY == tip.minY, "the tip goes with the stroke: \(cut.component.boundingBox)")
        #expect(cut.component.boundingBox.maxX <= stroke.maxX + 8, "the line stays: \(cut.component.boundingBox)")
    }

    // MARK: - Helpers

    func holds(_ outer: Rect2I, _ inner: Rect2I) -> Bool { outer.intersection(inner) == inner }

    /// Glyphs 14 × 40 px, 20 px apart, from `x` over `width` px; returns the box of their ink.
    @discardableResult
    func glyphs(_ page: inout BinaryBitmap, x: Int, y: Int, width: Int) -> Rect2I {
        var gx = x, maxX = x
        while gx + 14 <= x + width {
            fill(&page, Rect2I(x: gx, y: y, width: 14, height: 40))
            maxX = gx + 14
            gx += 20
        }
        return Rect2I(minX: x, minY: y, maxX: maxX, maxY: y + 40)
    }

    func fill(_ page: inout BinaryBitmap, _ rect: Rect2I) {
        for y in max(0, rect.minY)..<min(page.height, rect.maxY) {
            for x in max(0, rect.minX)..<min(page.width, rect.maxX) { page.setPixel(x: x, y: y, isBlack: true) }
        }
    }
}

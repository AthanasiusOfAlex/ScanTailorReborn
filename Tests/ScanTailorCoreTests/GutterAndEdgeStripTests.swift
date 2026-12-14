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

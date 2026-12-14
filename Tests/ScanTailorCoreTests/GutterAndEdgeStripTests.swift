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

    // MARK: - Helpers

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

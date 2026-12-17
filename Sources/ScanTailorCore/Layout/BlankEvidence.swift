import ScanTailorContracts

/// What a low-ink page holds that may be print (finding C6): glyph-sized pieces of ink standing in a row, and
/// pictures. OCR can miss a faint or small line (SLE.2 scan 16, read by Tesseract and not by Vision), so a page with
/// a line of glyphs is never blank, whatever OCR reads.
///
/// Calibrated on every page under 1.2 % ink of the 26 samples (35 pages): every page with print has a row of at
/// least 7 glyphs (a faint title page 9, "This page intentionally left blank" 30); every blank page at most 2 (dust,
/// the specks of a scanner streak, leaf edges at the slice's edge). No blank page has a picture.
public struct BlankEvidence: Sendable, Equatable, Codable {
    /// Glyph-sized components on the page, away from its edges.
    public var glyphCount: Int
    /// Glyphs in the longest row (a line of print).
    public var longestLine: Int
    /// Compact components at least 0.2 in on each side, away from the edges, with at least 0.04 in of ink across their
    /// longer side (an ornament, a figure, a large letter; not a slanted streak).
    public var pictureCount: Int

    public init(glyphCount: Int, longestLine: Int, pictureCount: Int) {
        self.glyphCount = glyphCount
        self.longestLine = longestLine
        self.pictureCount = pictureCount
    }

    /// Glyphs in a row that make a line of print.
    public static let lineGlyphs = 5
    /// Glyphs in a row, short of a line, that may be a word of print.
    public static let possibleGlyphs = 3

    /// The page holds a line of print.
    public var hasLine: Bool { longestLine >= Self.lineGlyphs }
    /// The page holds a picture.
    public var hasPicture: Bool { pictureCount > 0 }
    /// No line, but glyphs in a row: a short word may be print.
    public var possiblyPrinted: Bool { !hasLine && longestLine >= Self.possibleGlyphs }

    /// Measures `bitmap` at `dpi`.
    ///
    /// A glyph: 8-connected, 0.025 to 0.25 in tall, 0.006 to 0.6 in wide, no wider than four times its height, at
    /// least 8 % of its box inked, at least 40 px at 600 DPI, and not within 0.1 in of the slice's edge. A row: glyphs
    /// chained from left to right, each starting within 1.5 times the taller one's height of the row's right end,
    /// overlapping it by half the smaller height, at most three times taller or shorter; the median width over
    /// height of its glyphs is at least 0.3 (a stack of leaf edges is not a row).
    public static func measure(_ bitmap: borrowing BinaryBitmap, dpi: Int) -> BlankEvidence {
        let d = Double(max(1, dpi))
        let scale = d / 600.0
        let edge = Int(0.1 * d)
        let width = bitmap.width, height = bitmap.height
        var glyphs: [Rect2I] = []
        var pictures = 0
        for c in ConnectedComponentAnalyzer.extractComponents(from: bitmap, connectivity: .eight) {
            let b = c.boundingBox
            guard b.minX >= edge, b.minY >= edge, b.maxX <= width - edge, b.maxY <= height - edge else { continue }
            let w = Double(b.width), h = Double(b.height)
            let density = Double(c.pixelCount) / max(1, w * h)
            if h >= 0.025 * d, h <= 0.25 * d, w >= 0.006 * d, w <= 0.6 * d, w <= 4 * h, density >= 0.08,
               Double(c.pixelCount) >= 40 * scale * scale {
                glyphs.append(b)
            }
            if w >= 0.2 * d, h >= 0.2 * d, max(w / h, h / w) <= 5, density >= 0.05,
               Double(c.pixelCount) >= 0.04 * d * max(w, h) {   // a slanted streak is too thin
                pictures += 1
            }
        }
        return BlankEvidence(glyphCount: glyphs.count, longestLine: longestRow(glyphs), pictureCount: pictures)
    }

    /// The number of glyphs in the longest row.
    static func longestRow(_ glyphs: [Rect2I]) -> Int {
        let sorted = glyphs.sorted { ($0.minX, $0.minY) < ($1.minX, $1.minY) }
        var used = [Bool](repeating: false, count: sorted.count)
        var best = 0
        for i in sorted.indices where !used[i] {
            used[i] = true
            var chain = [sorted[i]]
            var right = sorted[i].maxX
            var top = sorted[i].minY, bottom = sorted[i].maxY
            for j in (i + 1)..<sorted.count where !used[j] {
                let g = sorted[j]
                let rowHeight = Double(bottom - top), h = Double(g.height)
                if Double(g.minX - right) > 1.5 * max(rowHeight, h) { continue }
                if h > 3 * rowHeight || rowHeight > 3 * h { continue }
                let overlap = Double(min(bottom, g.maxY) - max(top, g.minY))
                if overlap < 0.5 * min(rowHeight, h) { continue }
                chain.append(g)
                used[j] = true
                right = max(right, g.maxX)
                if chain.count <= 3 { top = min(top, g.minY); bottom = max(bottom, g.maxY) }
            }
            let aspects = chain.map { Double($0.width) / Double(max(1, $0.height)) }.sorted()
            if aspects[aspects.count / 2] < 0.3 { continue }
            best = max(best, chain.count)
        }
        return best
    }
}

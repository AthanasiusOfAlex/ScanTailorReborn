import Foundation
import ScanTailorContracts

/// What a low-ink page holds that may be print (finding C6): glyph-sized pieces of ink standing in a row, pictures,
/// and marks (anything larger than a speck that is not a streak). OCR can miss a faint or small line (SLE.2 scan 16,
/// read by Tesseract and not by Vision), so a page with a line of glyphs is never blank, whatever OCR reads.
///
/// Calibrated on every page under 1.2 % ink of the 26 samples (35 pages): every page with print has a row of at
/// least 7 glyphs (a faint title page 9, "This page intentionally left blank" 30); every blank page at most 2 (dust,
/// the specks of a scanner streak, leaf edges at the slice's edge). No blank page has a picture or a mark: the
/// largest piece on a blank page that is not a streak is 0.072 in long (a blot on a scanner streak, belmans.1979 s1L),
/// and every streak there is at least 3.7 times longer than wide and at most 0.030 in wide.
///
/// Small figures (review B F1): a folio of two figures under 0.08 in (old-style figures, 8 pt digits), or of "1"s,
/// is neither a line nor a mark. Two figures of type size side by side, or one small piece shaped like a glyph, make
/// the page possibly printed too. Calibrated on the 21 pages of the corpus laid out blank or left out as blank in
/// run fix-s6a: none has such a pair or such a piece (the nearest: pairs of leaf-edge fragments, 1.3 times taller one
/// than the other or touching; dust of density 0.66 to 0.80, or 0.045 to 0.048 in tall), while every low-ink page
/// with print has dozens.
public struct BlankEvidence: Sendable, Equatable, Codable {
    /// Glyph-sized components on the page, away from its edges.
    public var glyphCount: Int
    /// Glyphs in the longest row (a line of print).
    public var longestLine: Int
    /// Compact components at least 0.2 in on each side, away from the edges, with at least 0.04 in of ink across their
    /// longer side (an ornament, a figure, a large letter; not a slanted streak).
    public var pictureCount: Int
    /// Marks: components away from the edges at least ``markMinimumInches`` long that are not streaks (a number, a
    /// glyph of a title, a figure in outline, a blot). `0` in records written before marks were counted.
    public var markCount: Int
    /// The bounding box of the largest mark, in the page's pixels (`nil` without marks).
    public var largestMark: Rect2I?
    /// Pairs of figures of type size side by side (see ``measure(_:dpi:)``): a folio such as "20" or "11" in figures
    /// too small for marks. `0` in records written before they were counted.
    public var figurePairs: Int
    /// The box of the first such pair, in the page's pixels (`nil` without pairs).
    public var figurePair: Rect2I?
    /// Lone pieces under ``markMinimumInches`` shaped like a glyph (a small figure). `0` in older records.
    public var smallGlyphCount: Int
    /// The box of the largest such piece (`nil` without them).
    public var largestSmallGlyph: Rect2I?
    /// Printed rules: streaks at least ``ruleMinimumInches`` long within ``ruleMaximumSlantDegrees`` of horizontal
    /// (a separator, the lines of a ruled page). `0` in older records.
    public var ruleCount: Int
    /// The box of the longest rule (`nil` without rules).
    public var longestRule: Rect2I?
    /// Pieces in the 0.1 in edge band that would be a mark or a figure there (of type size or longer, not a streak):
    /// what the check cannot judge. `0` means the band holds only specks and streaks, so a long cluster reaching into
    /// it is a streak too (donagan.1977 s14's hairline). `nil` in older records.
    public var edgeBandMarks: Int?
    /// The size of the measured page in pixels, so that a report can tell what lay in the edge band the check does
    /// not look at. `nil` in older records.
    public var pageSize: Size2I?

    public init(
        glyphCount: Int, longestLine: Int, pictureCount: Int, markCount: Int = 0, largestMark: Rect2I? = nil,
        figurePairs: Int = 0, figurePair: Rect2I? = nil, smallGlyphCount: Int = 0, largestSmallGlyph: Rect2I? = nil,
        ruleCount: Int = 0, longestRule: Rect2I? = nil, edgeBandMarks: Int? = nil, pageSize: Size2I? = nil
    ) {
        self.glyphCount = glyphCount
        self.longestLine = longestLine
        self.pictureCount = pictureCount
        self.markCount = markCount
        self.largestMark = largestMark
        self.figurePairs = figurePairs
        self.figurePair = figurePair
        self.smallGlyphCount = smallGlyphCount
        self.largestSmallGlyph = largestSmallGlyph
        self.ruleCount = ruleCount
        self.longestRule = longestRule
        self.edgeBandMarks = edgeBandMarks
        self.pageSize = pageSize
    }

    private enum CodingKeys: String, CodingKey {
        case glyphCount, longestLine, pictureCount, markCount, largestMark, figurePairs, figurePair, smallGlyphCount,
             largestSmallGlyph, ruleCount, longestRule, edgeBandMarks, pageSize
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        glyphCount = try c.decode(Int.self, forKey: .glyphCount)
        longestLine = try c.decode(Int.self, forKey: .longestLine)
        pictureCount = try c.decode(Int.self, forKey: .pictureCount)
        markCount = try c.decodeIfPresent(Int.self, forKey: .markCount) ?? 0
        largestMark = try c.decodeIfPresent(Rect2I.self, forKey: .largestMark)
        figurePairs = try c.decodeIfPresent(Int.self, forKey: .figurePairs) ?? 0
        figurePair = try c.decodeIfPresent(Rect2I.self, forKey: .figurePair)
        smallGlyphCount = try c.decodeIfPresent(Int.self, forKey: .smallGlyphCount) ?? 0
        largestSmallGlyph = try c.decodeIfPresent(Rect2I.self, forKey: .largestSmallGlyph)
        ruleCount = try c.decodeIfPresent(Int.self, forKey: .ruleCount) ?? 0
        longestRule = try c.decodeIfPresent(Rect2I.self, forKey: .longestRule)
        edgeBandMarks = try c.decodeIfPresent(Int.self, forKey: .edgeBandMarks)
        pageSize = try c.decodeIfPresent(Size2I.self, forKey: .pageSize)
    }

    /// Glyphs in a row that make a line of print.
    public static let lineGlyphs = 5
    /// Glyphs in a row, short of a line, that may be a word of print.
    public static let possibleGlyphs = 3
    /// A mark is at least this long (its bounding box's longer side, in inches): the digits of an 8 pt folio. Shorter
    /// pieces are specks.
    public static let markMinimumInches = 0.08
    /// A streak is one straight stroke: its ink is at least this many times longer than wide (the extents of its
    /// pixels along their principal axes)...
    public static let streakElongation = 3.0
    /// ...and at most this wide, in inches. A scanner streak, leaf edges, a hair or a fibre, a rule; also a lone
    /// sans-serif "l", "I" or "1", which cannot be told from a piece of a streak by its shape.
    public static let streakMaximumWidthInches = 0.04
    /// A figure of type size is at least this tall (inches): an old-style figure of 8 pt type, or a "1" of it.
    public static let figureMinimumInches = 0.045
    /// A printed rule is a streak at least this long (inches)...
    public static let ruleMinimumInches = 0.5
    /// ...within this many degrees of horizontal. Every streak on the corpus's blank pages (scanner streaks, leaf
    /// edges, hairs) stands within 15 degrees of vertical (review B P5).
    public static let ruleMaximumSlantDegrees = 5.0
    /// A lone small glyph is at least this tall (inches): dust of 0.045 to 0.048 in occurs on blank pages.
    public static let smallGlyphMinimumInches = 0.05

    /// From this ink density on, a page is blank only when it holds nothing but leaf edges, and it is named wherever it
    /// is not drawn: print inside the strokes of the leaf edges cannot be told from them.
    public static let leafEdgeInkDensity = 0.010

    /// The page holds a line of print.
    public var hasLine: Bool { longestLine >= Self.lineGlyphs }
    /// The page holds a picture.
    public var hasPicture: Bool { pictureCount > 0 }
    /// No line and no picture, but more than specks and streaks: glyphs in a row (a short word), or a mark (a lone
    /// number, a figure in outline). Such a page may be print.
    public var possiblyPrinted: Bool {
        !hasLine && !hasPicture
            && (longestLine >= Self.possibleGlyphs || markCount > 0 || figurePairs > 0 || smallGlyphCount > 0 || ruleCount > 0)
    }
    /// The page holds nothing but specks and streaks: it can be blank without OCR's word.
    public var holdsOnlySpecksAndStreaks: Bool { !hasLine && !hasPicture && !possiblyPrinted }

    /// What makes the page possibly printed, in words, for the reports (`nil` when it is not).
    /// For example "3 glyph-sized pieces stand in a row" or "1 mark larger than a speck and not a streak (0.10 x 0.12 in)".
    public func possiblePrint(dpi: Int) -> String? {
        guard possiblyPrinted else { return nil }
        var parts: [String] = []
        if longestLine >= Self.possibleGlyphs { parts.append("\(longestLine) glyph-sized pieces stand in a row") }
        if markCount > 0 {
            let d = Double(max(1, dpi))
            let size = largestMark.map { String(format: " (%@%.2f x %.2f in)", markCount > 1 ? "largest " : "", Double($0.width) / d, Double($0.height) / d) } ?? ""
            parts.append("\(markCount) mark\(markCount == 1 ? "" : "s") larger than a speck and not a streak\(size)")
        }
        let d = Double(max(1, dpi))
        if figurePairs > 0 {
            let size = figurePair.map { String(format: " (%.2f x %.2f in)", Double($0.width) / d, Double($0.height) / d) } ?? ""
            parts.append("\(figurePairs) pair\(figurePairs == 1 ? "" : "s") of figures of type size side by side, as in a page number\(size)")
        }
        if smallGlyphCount > 0 {
            let size = largestSmallGlyph.map { String(format: " (%@%.2f x %.2f in)", smallGlyphCount > 1 ? "largest " : "", Double($0.width) / d, Double($0.height) / d) } ?? ""
            parts.append("\(smallGlyphCount) small piece\(smallGlyphCount == 1 ? "" : "s") shaped like a glyph\(size)")
        }
        if ruleCount > 0 {
            let size = longestRule.map { String(format: " (%@%.2f in long)", ruleCount > 1 ? "longest " : "", Double(max($0.width, $0.height)) / d) } ?? ""
            parts.append("\(ruleCount) horizontal rule\(ruleCount == 1 ? "" : "s")\(size)")
        }
        return parts.joined(separator: ", and ")
    }

    /// Measures `bitmap` at `dpi`.
    ///
    /// A glyph: 8-connected, 0.025 to 0.25 in tall, 0.006 to 0.6 in wide, no wider than four times its height, at
    /// least 8 % of its box inked, at least 40 px at 600 DPI, and not within 0.1 in of the slice's edge. A row: glyphs
    /// chained from left to right, each starting within 1.5 times the taller one's height of the row's right end,
    /// overlapping it by half the smaller height, at most three times taller or shorter; the median width over
    /// height of its glyphs is at least 0.3 (a stack of leaf edges is not a row).
    ///
    /// A mark: a component of at least 40 px (at 600 DPI), not within 0.1 in of the slice's edge, whose bounding box is
    /// at least ``markMinimumInches`` long, and that is not a streak. The extents of a component along the principal
    /// axes of its pixels are `sqrt(12 λ) + 1` px for the two eigenvalues `λ` of their covariance (the length and width
    /// of a bar); a streak has a length at least ``streakElongation`` times its width and a width of at most
    /// ``streakMaximumWidthInches``, slanted or not. A figure in outline, a curve that closes, a digit other than a
    /// plain "1" or a blot spreads in both directions and is a mark.
    ///
    /// A figure of type size: a component of at least 40 px (at 600 DPI) away from the edge band, ``figureMinimumInches``
    /// to 0.25 in tall, at least 0.006 in wide and at most 1.2 times as wide as tall, at least 10 % inked. Two figures
    /// side by side make a pair: if both are streaks (a "11"), they are of one height (within 15 %), level at top and
    /// bottom (within a tenth of the height), of one width (within 1.5 times), and 0.15 to 1.2 heights apart; else
    /// they are of a height within 1.5 times, level at the top or at the bottom (within 0.15 of the height; old-style
    /// figures rise and descend), and at most 0.6 heights apart. A small glyph: a figure that is not a streak,
    /// ``smallGlyphMinimumInches`` tall or more and shorter than a mark, at least 0.3 times as wide as tall, at most 60 %
    /// inked, whose largest square of solid ink is at most 0.3 of its height (a stroke, not a blot). A rule: a streak
    /// at least ``ruleMinimumInches`` long whose principal axis is within ``ruleMaximumSlantDegrees`` of horizontal.
    public static func measure(_ bitmap: borrowing BinaryBitmap, dpi: Int) -> BlankEvidence {
        let d = Double(max(1, dpi))
        let scale = d / 600.0
        let edge = Int(0.1 * d)
        let width = bitmap.width, height = bitmap.height
        var glyphs: [Rect2I] = []
        var pictures = 0
        var marks = 0
        var largestMark: Rect2I? = nil
        var figures: [(box: Rect2I, streak: Bool)] = []
        var smallGlyphs = 0
        var largestSmallGlyph: Rect2I? = nil
        var rules = 0
        var longestRule: Rect2I? = nil
        var bandMarks = 0
        for item in ConnectedComponentAnalyzer.extractComponentsWithMasks(from: bitmap, connectivity: .eight) {
            let c = item.component
            let b = c.boundingBox
            let w = Double(b.width), h = Double(b.height)
            guard b.minX >= edge, b.minY >= edge, b.maxX <= width - edge, b.maxY <= height - edge else {
                if Double(c.pixelCount) >= 40 * scale * scale, max(w, h) >= figureMinimumInches * d, !isStreak(item.mask, dpi: d) {
                    bandMarks += 1
                }
                continue
            }
            let density = Double(c.pixelCount) / max(1, w * h)
            if h >= 0.025 * d, h <= 0.25 * d, w >= 0.006 * d, w <= 0.6 * d, w <= 4 * h, density >= 0.08,
               Double(c.pixelCount) >= 40 * scale * scale {
                glyphs.append(b)
            }
            if w >= 0.2 * d, h >= 0.2 * d, max(w / h, h / w) <= 5, density >= 0.05,
               Double(c.pixelCount) >= 0.04 * d * max(w, h) {   // a slanted streak is too thin
                pictures += 1
            }
            guard Double(c.pixelCount) >= 40 * scale * scale else { continue }
            let long = max(w, h) >= markMinimumInches * d
            let figure = h >= figureMinimumInches * d && h <= 0.25 * d && w >= 0.006 * d && w <= 1.2 * h && density >= 0.1
            guard long || figure else { continue }
            let axes = principalAxes(item.mask)
            let streak = axes.length >= streakElongation * axes.width && axes.width <= streakMaximumWidthInches * d
            if streak, axes.length >= ruleMinimumInches * d, abs(axes.angleDegrees) <= ruleMaximumSlantDegrees {
                rules += 1
                if longestRule.map({ max($0.width, $0.height) < max(b.width, b.height) }) ?? true { longestRule = b }
            }
            if long, !streak {
                marks += 1
                if largestMark.map({ $0.area < b.area }) ?? true { largestMark = b }
            }
            if figure {
                figures.append((b, streak))
                if !streak, !long, h >= smallGlyphMinimumInches * d, w >= 0.3 * h, density <= 0.6,
                   Double(largestSquare(item.mask)) <= 0.3 * h {
                    smallGlyphs += 1
                    if largestSmallGlyph.map({ $0.area < b.area }) ?? true { largestSmallGlyph = b }
                }
            }
        }
        let pairs = figurePairs(figures)
        return BlankEvidence(
            glyphCount: glyphs.count, longestLine: longestRow(glyphs), pictureCount: pictures,
            markCount: marks, largestMark: largestMark,
            figurePairs: pairs.count, figurePair: pairs.first, smallGlyphCount: smallGlyphs,
            largestSmallGlyph: largestSmallGlyph, ruleCount: rules, longestRule: longestRule, edgeBandMarks: bandMarks, pageSize: Size2I(width: width, height: height)
        )
    }

    /// The pairs of figures of type size side by side (see ``measure(_:dpi:)``), as the union of each pair's boxes.
    static func figurePairs(_ figures: [(box: Rect2I, streak: Bool)]) -> [Rect2I] {
        let sorted = figures.sorted { ($0.box.minX, $0.box.minY) < ($1.box.minX, $1.box.minY) }
        var pairs: [Rect2I] = []
        for i in sorted.indices {
            let f = sorted[i]
            for g in sorted[(i + 1)...] {
                let a = f.box, b = g.box
                let tall = Double(max(a.height, b.height)), short = Double(min(a.height, b.height))
                let gap = Double(b.minX - a.maxX)
                if gap > 1.2 * tall { continue }
                guard gap >= 0 else { continue }
                let top = Double(abs(a.minY - b.minY)), bottom = Double(abs(a.maxY - b.maxY))
                let paired: Bool
                if f.streak && g.streak {
                    paired = tall <= 1.15 * short && top <= 0.1 * tall && bottom <= 0.1 * tall
                        && gap >= 0.15 * tall && gap <= 1.2 * tall
                        && Double(max(a.width, b.width)) <= 1.5 * Double(min(a.width, b.width))
                } else {
                    paired = tall <= 1.5 * short && (top <= 0.15 * tall || bottom <= 0.15 * tall) && gap <= 0.6 * tall
                }
                if paired { pairs.append(a.union(b)) }
            }
        }
        return pairs
    }

    /// The side of the largest square of solid ink in `mask`.
    static func largestSquare(_ mask: borrowing BinaryBitmap) -> Int {
        let w = mask.width
        var previous = [Int](repeating: 0, count: w + 1), current = previous
        var best = 0
        for y in 0..<mask.height {
            for x in 0..<w {
                current[x + 1] = mask[x, y] ? 1 + min(previous[x + 1], current[x], previous[x]) : 0
                best = max(best, current[x + 1])
            }
            swap(&previous, &current)
        }
        return best
    }

    /// Whether the ink of `mask` (one component) is one straight stroke: see ``measure(_:dpi:)``.
    static func isStreak(_ mask: borrowing BinaryBitmap, dpi: Double) -> Bool {
        let axes = principalAxes(mask)
        return axes.length >= streakElongation * axes.width && axes.width <= streakMaximumWidthInches * dpi
    }

    /// The length and width of the ink of `mask` along the principal axes of its pixels (`sqrt(12 λ) + 1` px), and
    /// the angle of the major axis from horizontal, in degrees (-90 to 90).
    static func principalAxes(_ mask: borrowing BinaryBitmap) -> (length: Double, width: Double, angleDegrees: Double) {
        var n = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, syy = 0.0, sxy = 0.0
        for y in 0..<mask.height {
            for x in 0..<mask.width where mask[x, y] {
                let fx = Double(x), fy = Double(y)
                n += 1; sx += fx; sy += fy; sxx += fx * fx; syy += fy * fy; sxy += fx * fy
            }
        }
        guard n > 1 else { return (1, 1, 0) }
        let vx = sxx / n - (sx / n) * (sx / n)
        let vy = syy / n - (sy / n) * (sy / n)
        let cxy = sxy / n - (sx / n) * (sy / n)
        let mean = (vx + vy) / 2
        let spread = ((vx - vy) * (vx - vy) / 4 + cxy * cxy).squareRoot()
        let length = (12 * max(0, mean + spread)).squareRoot() + 1
        let widthAcross = (12 * max(0, mean - spread)).squareRoot() + 1
        let angle = 0.5 * atan2(2 * cxy, vx - vy) * 180 / .pi
        return (length, widthAcross, angle)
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

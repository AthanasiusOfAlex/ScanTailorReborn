import Foundation
import ScanTailorContracts

/// Decisions about the first and last pages of a book and about scans whose split disagrees with the rest of
/// the book (Substep 7.1.1d). Pure functions on sizes and verdicts; no pixels.
public enum BookEnds {
    /// Why a slice is left out of the output.
    public enum Verdict: String, Sendable, Equatable {
        /// Blank, and before the first page with content (an unnumbered flyleaf, a blank half of a title scan).
        case leadingBlank
        /// Blank, and after the last page with content.
        case trailingBlank
        /// A cover sheet added by a digital library.
        case coverSheet
        /// A cover, cloth or printed (``BookEnds/covers(grounds:sizes:firstScan:lastScan:tolerance:)``), with
        /// `CoverHandling.auto`.
        case cover
    }

    /// Which part of a scan a cover is.
    public enum CoverPart: String, Sendable, Equatable, Codable {
        /// The whole scan.
        case whole
        /// The left half of the first scan, when it is a spread.
        case left
        /// The right half of the last scan, when it is a spread.
        case right
    }

    /// A scan recognized as a cover.
    public struct CoverFinding: Sendable, Equatable, Codable {
        public var half: CoverPart
        /// Whether its sheet is not paper (else it is odd-sized and carries a dark area).
        public var notPaper: Bool
        /// Its ground's median level relative to the book's paper.
        public var groundRatio: Double
        /// Fraction of its inner blocks darker than the cover limit.
        public var darkFraction: Double

        /// The explanation for "Pages left out".
        public var reason: String {
            let ground = Int((groundRatio * 100).rounded())
            let dark = Int((darkFraction * 100).rounded())
            return notPaper
                ? "cover: a dark sheet, not a paper page (\(dark) % of it dark; its ground \(ground) % as light as the book's paper)"
                : "cover: \(half == .whole ? "a" : "the outer half of a") first or last scan of another size, with a dark area (\(dark) % of it)"
        }
    }

    /// Thresholds of the cover test, calibrated on the first two and last two scans of the 26 samples of the corpus
    /// (covers: ground at 22 to 45 % of the paper, 92 to 99 % of the blocks dark; no other end scan below 89 % or
    /// above 29 % dark; the two printed covers of the same paper as the book, 13 and 25 % dark, are odd-sized).
    public enum CoverLimits {
        /// A block darker than this fraction of the book's paper level is dark.
        public static let darkLevel = 0.6
        /// Not paper: the ground's median below this fraction of the book's paper...
        public static let notPaperGround = 0.6
        /// ...at least this fraction of the inner blocks dark...
        public static let notPaperDark = 0.6
        /// ...and at least this fraction of the ring dark (a plate keeps a margin of paper; a cover does not).
        public static let notPaperRing = 0.5
        /// An odd-sized end scan is a cover when at least this fraction of its inner blocks is dark.
        public static let oddSizedDark = 0.05
        /// A scan bordered by a dark surround with at least this fraction of its inner blocks light is a page on a
        /// desk, not a cover, however dark (review B1; the corpus's covers have at most 0.085 light).
        public static let borderedPageLight = 0.2
        /// The book's paper level needs this many measured scans: with two, the median is the brighter one.
        public static let minimumScans = 3
    }

    /// The covers among the first and the last scan of the PDF.
    ///
    /// A cover's sheet is not paper (a dark, coloured or cloth ground over the whole sheet, white type on a dark
    /// ground), or it is odd-sized as ``printedCoverScans(sizes:tolerance:)`` finds and carries a dark area (a
    /// picture, a band) on the sheet itself: a dark surround round a light page (a desk, a copier's border; see
    /// ``SheetGround/Region/sheet(below:cut:)``) does not count. An odd-sized page of plain paper (a title page cropped
    /// otherwise, a page of text, also in a copier's border) is not a cover: losing print is worse than keeping a cover. On a spread only the outer half is tested: the left half of
    /// the first scan, the right half of the last. The book's paper level is the median of every scan's; with fewer than
    /// three measured scans no cover is found. A dark scan bordered by a surround (``SheetGround/Region/Sheet/bordered``)
    /// with a fifth or more of its inner blocks light is a page photographed on a desk, not a cover (review B1).
    /// - Parameters:
    ///   - grounds: The measure of every scan of the run (`nil` where it is not known).
    ///   - sizes: Raster size of every scan.
    ///   - firstScan: Index of the PDF's first scan in the run, if the run has it.
    ///   - lastScan: Index of the PDF's last scan in the run, if the run has it.
    /// - Returns: The covers, by scan index.
    public static func covers(
        grounds: [SheetGround?], sizes: [Size2I], firstScan: Int?, lastScan: Int?, tolerance: Double = 0.08
    ) -> [Int: CoverFinding] {
        let levels = grounds.compactMap { $0?.whole.innerMedian }.sorted()
        guard levels.count >= CoverLimits.minimumScans else { return [:] }
        let paper = levels[levels.count / 2]
        guard paper > 0 else { return [:] }
        let odd = Set(printedCoverScans(sizes: sizes, tolerance: tolerance))
        var result: [Int: CoverFinding] = [:]
        for (index, isFirst) in [(firstScan, true), (lastScan, false)] {
            guard let index, grounds.indices.contains(index), let ground = grounds[index] else { continue }
            if isFirst && index == lastScan { continue }   // a run of one scan has nothing to compare it with
            let half: CoverPart
            let region: SheetGround.Region
            if let outer = isFirst ? ground.left : ground.right {
                half = isFirst ? .left : .right
                region = outer
            } else {
                half = .whole
                region = ground.whole
            }
            let limit = CoverLimits.darkLevel * paper
            let ratio = region.innerMedian / paper
            let dark = region.fraction(below: limit, ring: false)
            let ring = region.fraction(below: limit, ring: true)
            // A dark surround round a light page (a desk, a copier's border) is not the sheet's dark area (review A2).
            let cut: SheetGround.FrameSide? = half == .left ? .right : half == .right ? .left : nil
            let sheet = region.sheet(below: limit, cut: cut)
            let sheetDark = sheet?.darkOnSheet ?? dark
            let pageOnDesk = sheet.map { $0.bordered && $0.light >= CoverLimits.borderedPageLight } ?? false
            let notPaper = ratio < CoverLimits.notPaperGround && dark >= CoverLimits.notPaperDark && ring >= CoverLimits.notPaperRing
                && !pageOnDesk
            if notPaper {
                result[index] = CoverFinding(half: half, notPaper: true, groundRatio: ratio, darkFraction: dark)
            } else if odd.contains(index) && sheetDark >= CoverLimits.oddSizedDark {
                result[index] = CoverFinding(half: half, notPaper: false, groundRatio: ratio, darkFraction: sheetDark)
            }
        }
        return result
    }

    /// Scans of one size that the book splits as spreads, but one of them was left whole because its own gutter
    /// was too faint (a title page beside a blank half).
    ///
    /// A scan qualifies when it is landscape, was not split, may still be split automatically, and at least three
    /// other scans of its size (within 5%) were split and make up at least three quarters of that group.
    /// - Parameters:
    ///   - sizes: Raster size of every scan.
    ///   - sliceCounts: How many pages each scan produced (1 = not split, 2 = split).
    ///   - eligible: Whether the scan's split is still up to the automatic decision (not forced, not vetoed).
    /// - Returns: Indices of the scans to split.
    public static func consensusSplitScans(sizes: [Size2I], sliceCounts: [Int], eligible: [Bool]) -> [Int] {
        func similar(_ a: Size2I, _ b: Size2I) -> Bool {
            abs(Double(a.width - b.width)) <= 0.05 * Double(a.width) && abs(Double(a.height - b.height)) <= 0.05 * Double(a.height)
        }
        var result: [Int] = []
        for i in sizes.indices where eligible[i] && sliceCounts[i] == 1 && sizes[i].width > sizes[i].height {
            let group = sizes.indices.filter { $0 != i && similar(sizes[$0], sizes[i]) }
            let split = group.filter { sliceCounts[$0] == 2 }.count
            if split >= 3 && split * 4 >= group.count * 3 { result.append(i) }
        }
        return result
    }

    /// The scans a library cover sheet can be on: the first two and the last.
    public static func coverSheetCandidates(scanCount: Int) -> [Int] {
        Array(Set([0, 1, scanCount - 1].filter { $0 >= 0 && $0 < scanCount })).sorted()
    }

    /// First or last scans whose size differs from the book's median by more than `tolerance` in width or height
    /// (a printed cover, a foldout). Empty for fewer than five scans.
    public static func printedCoverScans(sizes: [Size2I], tolerance: Double = 0.08) -> [Int] {
        guard sizes.count >= 5 else { return [] }
        let width = Double(sizes.map(\.width).sorted()[sizes.count / 2])
        let height = Double(sizes.map(\.height).sorted()[sizes.count / 2])
        return [0, sizes.count - 1].filter { i in
            abs(Double(sizes[i].width) - width) > tolerance * width || abs(Double(sizes[i].height) - height) > tolerance * height
        }
    }

    /// Which slices to leave out, in book order. A cover is always left out. A blank slice is left out only when
    /// no page with content lies before it (leading) or after it (trailing): a blank page between two pages keeps
    /// the book's recto/verso order and stays.
    public static func verdicts(isBlank: [Bool], isCover: [Verdict?]) -> [Verdict?] {
        let isContent = isBlank.indices.map { !isBlank[$0] && isCover[$0] == nil }
        let first = isContent.firstIndex(of: true)
        let last = isContent.lastIndex(of: true)
        return isBlank.indices.map { i in
            if let cover = isCover[i] { return cover }
            guard isBlank[i] else { return nil }
            guard let first, let last else { return .leadingBlank }
            if i < first { return .leadingBlank }
            if i > last { return .trailingBlank }
            return nil
        }
    }
}

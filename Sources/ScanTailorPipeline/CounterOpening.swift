import Foundation
import ScanTailorContracts
import ScanTailorCore

/// Whether the small shapes that fill in on a soft scan are opened again (`--open-counters`).
public enum CounterOpeningMode: String, Sendable, Equatable, Codable, CaseIterable {
    /// Decided once per book, from how many of them are filled in on its pages.
    case auto
    case on
    case off
}

/// The decision of a run about opening filled-in shapes, and the measure behind it (``CounterOpener``).
public struct CounterOpeningReport: Sendable, Equatable, Codable {
    /// Where ``CounterOpeningMode/auto`` starts to open: filled eyes per 1000 pieces of type on the median page. The soft
    /// samples have 64 to 188, the others 11 and less, and made-up pages of small, bold, Greek and blackletter type in
    /// focus have 0.
    public static let threshold = 30.0
    /// Pages with fewer pieces of type say nothing about the book.
    static let leastPieces = 50

    public var mode: CounterOpeningMode
    /// Whether the pages were opened.
    public var isOpen: Bool
    /// Filled openings per 1000 pieces of type on the median page (`nil` when no page had enough type to measure).
    public var medianPerThousand: Double?
    /// The pages behind the median.
    public var pagesMeasured: Int

    public init(mode: CounterOpeningMode, isOpen: Bool, medianPerThousand: Double?, pagesMeasured: Int) {
        self.mode = mode
        self.isOpen = isOpen
        self.medianPerThousand = medianPerThousand
        self.pagesMeasured = pagesMeasured
    }

    /// The decision for a book with these pages.
    public static func decide(_ mode: CounterOpeningMode, pages: [CounterOpener.Census?]) -> CounterOpeningReport {
        let rates = pages.compactMap { $0 }.filter { $0.pieces >= leastPieces }.map(\.perThousand).sorted()
        let median = rates.isEmpty ? nil : (rates[(rates.count - 1) / 2] + rates[rates.count / 2]) / 2
        let isOpen = switch mode {
        case .on: true
        case .off: false
        case .auto: (median ?? 0) >= threshold
        }
        return CounterOpeningReport(mode: mode, isOpen: isOpen, medianPerThousand: median, pagesMeasured: rates.count)
    }
}

/// The filled-in shapes of one page.
public struct PageOpenings: Sendable, Equatable, Codable {
    /// How many there were before any was opened.
    public var census: CounterOpener.Census
    /// Whether the page was drawn with them opened.
    public var isOpen: Bool
    /// The words that are solid bars of ink on the page as drawn, in the pixels of the cleaned page (`nil`: none).
    public var solidWords: [Rect2I]?
    /// Pieces of type that are in one piece before the opening and in two or more after it, at the resolution of the
    /// output (`nil`: the page was not opened).
    public var piecesApart: Int?

    public init(census: CounterOpener.Census, isOpen: Bool, solidWords: [Rect2I]? = nil, piecesApart: Int? = nil) {
        self.census = census
        self.isOpen = isOpen
        self.solidWords = solidWords
        self.piecesApart = piecesApart
    }
}

/// The ink of a cleaned page that fills openings, as pass 1 finds it: kept beside the page (compressed, it is mostly
/// white) until the book's decision is made.
struct PageFillings: Sendable, Codable {
    private var width: Int
    private var height: Int
    private var compressedWords: Data
    /// Width of the strokes of the page's type in pixels.
    var strokeWidth: Double

    init?(_ bitmap: borrowing BinaryBitmap, strokeWidth: Double) {
        guard let words = PipelineCache.compress(bitmap.words.withUnsafeBytes { Data($0) }) else { return nil }
        width = bitmap.width
        height = bitmap.height
        compressedWords = words
        self.strokeWidth = strokeWidth
    }

    var bitmap: BinaryBitmap? {
        guard let words = PipelineCache.decompress(compressedWords) else { return nil }
        return CachedBitmap(width: width, height: height, words: words).bitmap
    }

    /// For the page resampled by `scale` (``TextBlockScaleNormalizer``): `cleaned` is the page as it was, `resampled` as it is.
    func resampled(by scale: Size2D, cleaned: borrowing BinaryBitmap, resampled: borrowing BinaryBitmap) -> PageFillings? {
        guard let bitmap, bitmap.width == cleaned.width, bitmap.height == cleaned.height else { return nil }
        let opened = TextBlockScaleNormalizer.resample(cleaned.subtracting(bitmap), by: scale)
        guard opened.width == resampled.width, opened.height == resampled.height else { return nil }
        return PageFillings(resampled.subtracting(opened), strokeWidth: strokeWidth * (scale.width * scale.height).squareRoot())
    }
}

/// A page of the book as the opening step sees it.
struct CounterOpeningPage: Sendable {
    var bitmap: BinaryBitmap
    /// `nil` for a cover drawn whole.
    var fillings: PageFillings?
    var contentBox: Rect2I?
    /// Height of a lower-case letter of the body, in pixels.
    var coreHeight: Double
    /// The pixels of the page's flat printed tints, black in ``bitmap``: they are no type, and would join the letters
    /// that lie on them.
    var tint: BinaryBitmap? = nil

    /// `page` without its tints.
    private func type(of page: borrowing BinaryBitmap) -> BinaryBitmap { tint.map { page.subtracting($0) } ?? copy page }

    /// The part of the content box that lies on the bitmap.
    private var drawnBox: Rect2I? {
        contentBox?.intersection(Rect2I(x: 0, y: 0, width: bitmap.width, height: bitmap.height)).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The words in the content box of `drawn` (this page as it is drawn) that are solid bars of ink, `nil` without any.
    func solidWords(on drawn: borrowing BinaryBitmap, dpi: Int) -> [Rect2I]? {
        guard fillings != nil, let box = drawnBox else { return nil }
        let words = CounterOpener.solidWords(in: type(of: drawn), box: box, coreHeight: coreHeight, dpi: dpi)
        return words.isEmpty ? nil : words
    }

    /// Counts the filled openings in the content box.
    func census(dpi: Int) -> CounterOpener.Census? {
        guard let box = drawnBox, let filled = fillings?.bitmap,
              filled.width == bitmap.width, filled.height == bitmap.height else { return nil }
        return CounterOpener.census(of: type(of: bitmap), fillings: filled, in: box, coreHeight: coreHeight, strokeWidth: fillings?.strokeWidth ?? 0, dpi: dpi)
    }

    /// The pieces of type in the content box that are in two or more parts in `drawn`, this page as it is drawn.
    func piecesApart(in drawn: borrowing BinaryBitmap, dpi: Int) -> Int? {
        guard let fillings, let box = drawnBox else { return nil }
        return CounterOpener.piecesApart(from: bitmap, to: drawn, in: box, coreHeight: coreHeight, strokeWidth: fillings.strokeWidth, dpi: dpi)
    }

    /// The page with its openings open; `nil` when it stays as it is.
    func opened() -> BinaryBitmap? {
        guard let fillings, let filled = fillings.bitmap,
              filled.width == bitmap.width, filled.height == bitmap.height else { return nil }
        var page = CounterOpener.open(type(of: bitmap), removing: filled, coreHeight: coreHeight, strokeWidth: fillings.strokeWidth)
        if let tint { page.formBitwiseOr(tint) }
        return page
    }
}

extension BookPipelineCoordinator {
    /// Measures the filled openings of every page, decides for the book, and hands the opened pages to `replace`.
    ///
    /// It runs when the layout is settled, so that a book is laid out the same with and without it. Pages are taken a
    /// few at a time: the book is never held twice.
    func openCounters(
        count: Int, page: (Int) -> CounterOpeningPage, replace: (Int, BinaryBitmap) -> Void
    ) async -> (report: CounterOpeningReport, pages: [PageOpenings?]) {
        let dpi = configuration.processingDPI
        let batch = 4 * configuration.jobs
        var openings: [PageOpenings?] = []
        for start in stride(from: 0, to: count, by: batch) {
            let pages = (start..<min(count, start + batch)).map(page)
            openings += await BoundedParallel.map(count: pages.count, jobs: configuration.jobs) { (i: Int) async -> PageOpenings? in
                pages[i].census(dpi: dpi).map {
                    PageOpenings(census: $0, isOpen: false, solidWords: pages[i].solidWords(on: pages[i].bitmap, dpi: dpi))
                }
            }
        }
        let report = CounterOpeningReport.decide(configuration.openCounters, pages: openings.map { $0?.census })
        guard report.isOpen else { return (report, openings) }
        for start in stride(from: 0, to: count, by: batch) {
            let pages = (start..<min(count, start + batch)).map(page)
            let opened = await BoundedParallel.map(count: pages.count, jobs: configuration.jobs) { (i: Int) async -> (page: BinaryBitmap, solidWords: [Rect2I]?, apart: Int?)? in
                pages[i].opened().map { ($0, pages[i].solidWords(on: $0, dpi: dpi), pages[i].piecesApart(in: $0, dpi: dpi)) }
            }
            for (i, result) in opened.enumerated() {
                guard let result else { continue }
                openings[start + i]?.isOpen = true
                openings[start + i]?.solidWords = result.solidWords
                openings[start + i]?.piecesApart = result.apart
                replace(start + i, result.page)
            }
        }
        return (report, openings)
    }
}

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
    /// `true` when the decision was taken from the manifest of the book instead of from the pages of this run.
    public var isFromManifest: Bool?
    /// `true` when ``CounterOpeningMode/auto`` had only a part of the book to measure (`--page-range`).
    public var sawPartOfBook: Bool?
    /// `true` when only shapes with ink all round were opened (``CounterOpener/eyes(in:of:strokeWidth:)``): what
    /// ``CounterOpeningMode/auto`` does, for a letter must not turn into another where nobody asked for the opening.
    /// ``CounterOpeningMode/on`` opens the bays and the gaps between letters too. `nil` in a manifest from before.
    public var onlyEyes: Bool?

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
        var report = CounterOpeningReport(mode: mode, isOpen: isOpen, medianPerThousand: median, pagesMeasured: rates.count)
        if isOpen { report.onlyEyes = mode == .auto }
        return report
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
    /// How many of the filled-in shapes of ``census`` are still filled on the opened page (`nil`: the page was not opened).
    public var stillFilled: Int?

    public init(census: CounterOpener.Census, isOpen: Bool, solidWords: [Rect2I]? = nil, piecesApart: Int? = nil, stillFilled: Int? = nil) {
        self.census = census
        self.isOpen = isOpen
        self.solidWords = solidWords
        self.piecesApart = piecesApart
        self.stillFilled = stillFilled
    }
}

/// The ink of a cleaned page that fills openings, as pass 1 finds it: kept beside the page (compressed, it is mostly
/// white) until the book's decision is made.
struct PageFillings: Sendable, Codable {
    private var width: Int
    private var height: Int
    private var compressedWords: Data
    /// The openings that were found and are left filled, or differ otherwise from ``bitmap`` (`nil`: none).
    private var compressedDifference: Data?
    /// Width of the strokes of the page's type in pixels.
    var strokeWidth: Double

    /// - Parameters:
    ///   - bitmap: ``CounterOpener/Fillings/ink``.
    ///   - found: ``CounterOpener/Fillings/found``, when it is another.
    init?(_ bitmap: borrowing BinaryBitmap, found: BinaryBitmap? = nil, strokeWidth: Double) {
        guard let words = PipelineCache.compress(bitmap.words.withUnsafeBytes { Data($0) }) else { return nil }
        if let found, found != bitmap {
            guard let difference = PipelineCache.compress(zip(found.words, bitmap.words).map { $0 ^ $1 }.withUnsafeBytes { Data($0) }) else { return nil }
            compressedDifference = difference
        }
        width = bitmap.width
        height = bitmap.height
        compressedWords = words
        self.strokeWidth = strokeWidth
    }

    var bitmap: BinaryBitmap? {
        guard let words = PipelineCache.decompress(compressedWords) else { return nil }
        return CachedBitmap(width: width, height: height, words: words).bitmap
    }

    /// Every opening that was found, for the measure.
    var found: BinaryBitmap? {
        guard var result = bitmap else { return nil }
        guard let compressedDifference else { return result }
        guard let words = PipelineCache.decompress(compressedDifference),
              let difference = CachedBitmap(width: width, height: height, words: words).bitmap else { return nil }
        for i in result.words.indices { result.words[i] ^= difference.words[i] }
        return result
    }

    /// For the page resampled by `scale` (``TextBlockScaleNormalizer``): `cleaned` is the page as it was, `resampled` as it is.
    func resampled(by scale: Size2D, cleaned: borrowing BinaryBitmap, resampled: borrowing BinaryBitmap) -> PageFillings? {
        guard let bitmap, let found, bitmap.width == cleaned.width, bitmap.height == cleaned.height else { return nil }
        let opened = TextBlockScaleNormalizer.resample(cleaned.subtracting(bitmap), by: scale)
        let all = TextBlockScaleNormalizer.resample(cleaned.subtracting(found), by: scale)
        guard opened.width == resampled.width, opened.height == resampled.height else { return nil }
        return PageFillings(
            resampled.subtracting(opened), found: resampled.subtracting(all), strokeWidth: strokeWidth * (scale.width * scale.height).squareRoot())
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

    /// Counts the filled openings in the content box: all, or those that are still filled on `drawn`.
    func census(dpi: Int, stillFilledOn drawn: BinaryBitmap? = nil) -> CounterOpener.Census? {
        guard let box = drawnBox, let filled = fillings?.found,
              filled.width == bitmap.width, filled.height == bitmap.height else { return nil }
        return CounterOpener.census(
            of: type(of: bitmap), fillings: filled, in: box, coreHeight: coreHeight, strokeWidth: fillings?.strokeWidth ?? 0, dpi: dpi,
            drawn: drawn.map { type(of: $0) })
    }

    /// The pieces of type in the content box that are in two or more parts in `drawn`, this page as it is drawn.
    func piecesApart(in drawn: borrowing BinaryBitmap, dpi: Int) -> Int? {
        guard let fillings, let box = drawnBox else { return nil }
        return CounterOpener.piecesApart(from: type(of: bitmap), to: type(of: drawn), in: box, coreHeight: coreHeight, strokeWidth: fillings.strokeWidth, dpi: dpi)
    }

    /// The page with its openings open; `nil` when it stays as it is.
    func opened(onlyEyes: Bool = false) -> BinaryBitmap? {
        guard let fillings, var filled = fillings.bitmap,
              filled.width == bitmap.width, filled.height == bitmap.height else { return nil }
        if onlyEyes { filled = CounterOpener.eyes(in: filled, of: bitmap, strokeWidth: fillings.strokeWidth) }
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
    ///
    /// The pages of a part of the book come out as in the whole of it when its manifest is at hand: they follow its
    /// decision, and are measured with the size of its type (`isOfBook`).
    /// - Parameters:
    ///   - book: The manifest given to the run, if any.
    ///   - page: Page `k`; `isOfBook` when the size of the type is to be that of `book`.
    func openCounters(
        count: Int, book: BookProcessingManifest?, page: (_ k: Int, _ isOfBook: Bool) -> CounterOpeningPage, replace: (Int, BinaryBitmap) -> Void
    ) async -> (report: CounterOpeningReport, pages: [PageOpenings?]) {
        let dpi = configuration.processingDPI
        let batch = 4 * configuration.jobs
        func measured(isOfBook: Bool) async -> [PageOpenings?] {
            var openings: [PageOpenings?] = []
            for start in stride(from: 0, to: count, by: batch) {
                let pages = (start..<min(count, start + batch)).map { page($0, isOfBook) }
                openings += await BoundedParallel.map(count: pages.count, jobs: configuration.jobs) { (i: Int) async -> PageOpenings? in
                    pages[i].census(dpi: dpi).map {
                        PageOpenings(census: $0, isOpen: false, solidWords: pages[i].solidWords(on: pages[i].bitmap, dpi: dpi))
                    }
                }
            }
            return openings
        }
        var isOfBook = configuration.takesOpenCountersFromManifest
        var openings = await measured(isOfBook: isOfBook)
        var report = CounterOpeningReport.decide(configuration.openCounters, pages: openings.map { $0?.census })
        if let whole = book?.counterOpening,
           isOfBook || configuration.openCounters == .auto && whole.pagesMeasured > report.pagesMeasured
               // A choice made by hand for the book holds for a part of it, not for another run of (almost) the whole.
               && (whole.mode == .auto || configuration.pageRange != nil) {
            if !isOfBook { openings = await measured(isOfBook: true) }
            isOfBook = true
            report = whole
            report.isFromManifest = true
        } else if isOfBook {
            report.isFromManifest = true    // a book from before the opening: drawn as found
        } else if configuration.openCounters == .auto, configuration.pageRange != nil {
            report.sawPartOfBook = true
        }
        guard report.isOpen else { return (report, openings) }
        let onlyEyes = report.onlyEyes ?? false
        for start in stride(from: 0, to: count, by: batch) {
            let pages = (start..<min(count, start + batch)).map { page($0, isOfBook) }
            let opened = await BoundedParallel.map(count: pages.count, jobs: configuration.jobs) { (i: Int) async -> (page: BinaryBitmap, solidWords: [Rect2I]?, apart: Int?, filled: Int?)? in
                pages[i].opened(onlyEyes: onlyEyes).map {
                    ($0, pages[i].solidWords(on: $0, dpi: dpi), pages[i].piecesApart(in: $0, dpi: dpi),
                     pages[i].census(dpi: dpi, stillFilledOn: $0)?.filledOpenings)
                }
            }
            for (i, result) in opened.enumerated() {
                guard let result else { continue }
                openings[start + i]?.isOpen = true
                openings[start + i]?.solidWords = result.solidWords
                openings[start + i]?.piecesApart = result.apart
                openings[start + i]?.stillFilled = result.filled
                replace(start + i, result.page)
            }
        }
        return (report, openings)
    }
}

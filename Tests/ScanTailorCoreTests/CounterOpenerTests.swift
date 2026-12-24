import Foundation
import Testing
import ScanTailorCLI
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend

private struct DiscardingWriter: PDFDocumentWriter, ~Copyable {
    mutating func appendPage(
        bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]
    ) throws(PDFWriteError) {}
    consuming func finalize() throws(PDFWriteError) {}
}

/// Small shapes that fill in on a soft scan, and the step that opens them.
@Suite("Opening of filled-in shapes")
struct CounterOpenerTests {

    // MARK: - Made-up type

    /// Letters of five by five cells, one stroke to a cell; `o` is an opening (closed or half closed) of the letter.
    static let letters: [Character: [String]] = [
        "e": ["#####", "#ooo#", "#####", "#oooo", "#####"],
        "a": ["#####", "oooo#", "#####", "#ooo#", "#####"],
        "3": ["#####", "oooo#", "#####", "oooo#", "#####"],
        "*": ["#####", "#o#o#", "#####", "#o#o#", "#####"],
        "l": ["  #  ", "  #  ", "  #  ", "  #  ", "  #  "],
    ]
    static let ink: UInt8 = 50, paper: UInt8 = 245, soft: UInt8 = 165
    static let stroke = 10
    static let core = 50.0

    static func blank(_ width: Int, _ height: Int) -> GrayscaleBuffer {
        GrayscaleBuffer(width: width, height: height, dpi: 600, initialValue: paper)
    }

    static func fill(_ page: inout GrayscaleBuffer, _ x: Int, _ y: Int, _ w: Int, _ h: Int, _ value: UInt8) {
        for v in y..<(y + h) { for u in x..<(x + w) { page[u, v] = value } }
    }

    static func draw(_ letter: Character, on page: inout GrayscaleBuffer, x: Int, y: Int, cell: Int = stroke, ink: UInt8 = ink, opening: UInt8) {
        for (r, row) in (letters[letter] ?? []).enumerated() {
            for (c, mark) in row.enumerated() where mark != " " {
                fill(&page, x + c * cell, y + r * cell, cell, cell, mark == "#" ? ink : opening)
            }
        }
    }

    /// The page as a lens would give it.
    static func scanned(_ page: GrayscaleBuffer, blur: Double = 1.5) -> GrayscaleBuffer {
        PortableComputeAccelerator().gaussianBlur(page, sigma: blur)
    }

    /// A line of letters with openings of the given tone.
    static func line(_ text: String, opening: UInt8) -> GrayscaleBuffer {
        var page = blank(80 * text.count + 60, 170)
        for (i, letter) in text.enumerated() { draw(letter, on: &page, x: 40 + 80 * i, y: 60, opening: opening) }
        return scanned(page)
    }

    /// `page` thresholded at 195, as a page is where the threshold stands close to the paper, and its trace.
    static func thresholded(_ page: GrayscaleBuffer) -> (BinaryBitmap, ThresholdTrace) {
        let trace = ThresholdTrace()
        trace.record(page, strokeWidth: Double(stroke), smoothing: .both)
        var margin = page
        for i in margin.pixels.indices { margin.pixels[i] = AdaptiveBinarizer.marginValue(threshold: 195, pixel: Double(page.pixels[i])) }
        trace.margin = margin
        return (BinaryMorphology.smoothEdges(ContourSmoother.smoothed(margin: margin, filtering: true, halving: false)), trace)
    }

    struct Result {
        var before: BinaryBitmap
        var fillings: BinaryBitmap
        var after: BinaryBitmap
    }

    static func open(_ page: GrayscaleBuffer) throws -> Result {
        let (before, trace) = thresholded(page)
        let fillings = try #require(CounterOpener.fillings(of: before, trace: trace, accelerator: PortableComputeAccelerator()))
        let after = CounterOpener.open(before, removing: fillings.ink, coreHeight: core, strokeWidth: trace.strokeWidth)
        return Result(before: before, fillings: fillings.ink, after: after)
    }

    /// The enclosed openings of a bitmap of at least 12 px.
    static func holes(_ bitmap: BinaryBitmap) -> Int {
        InkRuns(bitmap.inverted()).pieces.filter {
            $0.minX > 0 && $0.minY > 0 && $0.maxX < bitmap.width && $0.maxY < bitmap.height && $0.ink >= 12
        }.count
    }

    /// The pieces of `before` that have no pixel left in `after`, and those that came apart.
    static func compare(_ before: BinaryBitmap, _ after: BinaryBitmap) -> (vanished: Int, broken: Int) {
        let first = InkRuns(before), second = InkRuns(after)
        var parts = [Set<Int32>](repeating: [], count: first.pieces.count)
        for run in second.runs { if let p = first.piece(atX: Int(run.start), y: Int(run.y)) { parts[p].insert(run.piece) } }
        return (parts.filter(\.isEmpty).count, parts.filter { $0.count > 1 }.count)
    }

    // MARK: - The opening

    @Test("The eyes of e, a, 3 and a small ornament, filled in by the threshold, come out open")
    func opensFilledShapes() throws {
        let result = try Self.open(Self.line("ea3*", opening: Self.soft))
        #expect(Self.holes(result.before) == 0)
        // One eye in e and a, four in the ornament; the bays of the 3 are open to the left.
        #expect(Self.holes(result.after) == 6)
        for y in [75, 95] { #expect(result.before[215, y] && !result.after[215, y], "a bay of the 3 at \(y)") }
        #expect(Self.compare(result.before, result.after) == (0, 0))
    }

    @Test("It only takes ink away")
    func onlyRemoves() throws {
        let result = try Self.open(Self.line("ea3*l", opening: Self.soft))
        #expect(result.after.subtracting(result.before).isEmpty)
        #expect(result.fillings.subtracting(result.before).isEmpty)
    }

    @Test("Crisp letters keep their eyes, and no filled opening is counted in them")
    func crispLetters() throws {
        let page = Self.line("ea3*l", opening: Self.paper)
        let result = try Self.open(page)
        #expect(Self.holes(result.before) == 6)
        let box = Rect2I(x: 0, y: 0, width: page.width, height: page.height)
        let census = CounterOpener.census(of: result.before, fillings: result.fillings, in: box, coreHeight: Self.core, strokeWidth: Double(Self.stroke), dpi: 600)
        #expect(census.filledOpenings == 0 && census.pieces == 5, "\(census)")
        #expect(Self.compare(result.before, result.after) == (0, 0))
    }

    @Test("A hairline and the thin bar of a letter are not broken")
    func hairlines() throws {
        var page = Self.blank(500, 200)
        // Two stems joined by a thin, gray bar; a hairline that runs out from a stem; a hairline of its own.
        for x in [50, 100] { Self.fill(&page, x, 60, 10, 50, Self.ink) }
        Self.fill(&page, 60, 83, 40, 4, 130)
        Self.fill(&page, 200, 60, 10, 50, Self.ink)
        Self.fill(&page, 210, 80, 40, 3, 120)
        Self.fill(&page, 320, 85, 120, 3, 110)
        let result = try Self.open(Self.scanned(page, blur: 1))
        #expect(InkRuns(result.before).pieces.count == 3)
        #expect(Self.compare(result.before, result.after) == (0, 0))
        let widths = { (b: BinaryBitmap) in InkRuns(b).pieces.map(\.width) }
        for (a, b) in zip(widths(result.before), widths(result.after)) { #expect(a - b <= 4, "\(a) to \(b)") }
    }

    @Test("A thin stroke that the second look broke or cut short is put back; what fills an eye is not")
    func thinStrokes() {
        func bitmap(_ boxes: [(x: Int, y: Int, w: Int, h: Int)]) -> BinaryBitmap {
            var result = BinaryBitmap(width: 300, height: 100)
            for b in boxes { for y in b.y..<(b.y + b.h) { for x in b.x..<(b.x + b.w) { result[x, y] = true } } }
            return result
        }
        let stems = [(x: 20, y: 20, w: 10, h: 50), (x: 60, y: 20, w: 10, h: 50)]
        let bar = (x: 30, y: 40, w: 30, h: 4)
        // The bar between two stems, lost in its middle.
        let joined = bitmap(stems + [bar]), broken = bitmap(stems + [(30, 40, 8, 4), (52, 40, 8, 4)])
        #expect(CounterOpener.keepingThinStrokes(of: joined, in: broken, strokeWidth: 10) == joined)
        // A hairline that runs out from a stem, lost but for its root.
        let hair = bitmap([stems[0], (30, 40, 40, 3)]), short = bitmap([stems[0], (30, 40, 5, 3)])
        #expect(CounterOpener.keepingThinStrokes(of: hair, in: short, strokeWidth: 10) == hair)
        // A solid letter whose eye was opened, and a letter thinned by a pixel on one side, stay as they are.
        let solid = bitmap([(100, 20, 50, 50)]), eye = solid.subtracting(bitmap([(115, 30, 20, 14)]))
        #expect(CounterOpener.keepingThinStrokes(of: solid, in: eye, strokeWidth: 10) == eye)
        let stem = bitmap([stems[0]]), thinner = bitmap([(21, 20, 9, 50)])
        #expect(CounterOpener.keepingThinStrokes(of: stem, in: thinner, strokeWidth: 10) == thinner)
    }

    @Test("A weak letter at the end of a line is not broken")
    func weakLetter() throws {
        var page = Self.blank(400, 170)
        Self.draw("e", on: &page, x: 40, y: 60, opening: Self.soft)
        Self.draw("e", on: &page, x: 120, y: 60, ink: 150, opening: 200)
        Self.draw("l", on: &page, x: 200, y: 60, ink: 170, opening: 200)
        let result = try Self.open(Self.scanned(page))
        #expect(InkRuns(result.before).pieces.count == 3)
        #expect(Self.compare(result.before, result.after) == (0, 0))
    }

    @Test("Large letters, rules and pictures keep every pixel")
    func largeInk() throws {
        var page = Self.blank(1200, 500)
        Self.draw("e", on: &page, x: 60, y: 60, cell: 50, opening: Self.soft)       // a title letter, 250 px high
        for (x, y) in [(75, 80), (200, 180), (75, 280)] { Self.fill(&page, x, y, 14, 14, Self.soft) } // pits in it
        Self.fill(&page, 400, 60, 700, 12, 120)                                       // a rule with a light spot
        Self.fill(&page, 600, 63, 60, 6, Self.soft)
        Self.fill(&page, 450, 150, 500, 250, 120)                                     // a picture
        for x in stride(from: 470, to: 900, by: 40) { Self.fill(&page, x, 200, 15, 90, Self.soft) }
        let result = try Self.open(Self.scanned(page))
        #expect(!result.fillings.isEmpty)
        #expect(result.after == result.before)
    }

    @Test("Print joined to a vertical rule is opened, and the rule keeps every pixel")
    func printJoinedToARule() throws {
        var page = Self.blank(500, 900)
        Self.fill(&page, 40, 20, 14, 860, Self.ink)
        Self.fill(&page, 44, 300, 6, 60, Self.soft)                                   // a light spot in the rule
        Self.draw("e", on: &page, x: 60, y: 400, opening: Self.soft)
        Self.fill(&page, 50, 418, 14, 12, Self.ink)
        Self.draw("a", on: &page, x: 200, y: 400, opening: Self.soft)
        let result = try Self.open(Self.scanned(page))
        #expect(InkRuns(result.before).pieces.count == 2)
        #expect(Self.holes(result.before) == 0 && Self.holes(result.after) == 2, "\(Self.holes(result.before)) to \(Self.holes(result.after))")
        let rule = Rect2I(x: 0, y: 0, width: 54, height: 900)
        #expect(result.after.cropped(to: rule) == result.before.cropped(to: rule))
    }

    @Test("A piece that would lose most of its ink keeps its first form, and none vanishes")
    func keepsPieces() throws {
        var page = Self.blank(600, 200)
        for i in 0..<6 { Self.fill(&page, 40 + 80 * i, 80, 6 + 3 * i, 6 + 3 * i, UInt8(150 + 8 * i)) }
        let result = try Self.open(Self.scanned(page))
        #expect(Self.compare(result.before, result.after).vanished == 0)

        // Whatever the fillings say: all of a piece, or all but a third of it.
        var bitmap = BinaryBitmap(width: 200, height: 100), all = BinaryBitmap(width: 200, height: 100)
        for y in 20..<50 { for x in 20..<50 { bitmap[x, y] = true; bitmap[x + 100, y] = true; all[x, y] = true; if x < 40 { all[x + 100, y] = true } } }
        #expect(CounterOpener.open(bitmap, removing: all, coreHeight: 40, strokeWidth: 10) == bitmap)
    }

    @Test("Runs and pieces of a bitmap")
    func inkRuns() {
        var bitmap = BinaryBitmap(width: 200, height: 20)
        for x in 60..<130 { bitmap[x, 5] = true }     // across two word borders
        bitmap[59, 6] = true                           // joined at a corner
        for y in 8..<12 { for x in 10..<14 { bitmap[x, y] = true } }
        for (x, y) in [(150, 3), (152, 3), (151, 4)] { bitmap[x, y] = true } // two runs that a third joins
        let ink = InkRuns(bitmap)
        #expect(ink.pieces.count == 3)
        #expect(ink.piece(atX: 59, y: 6) == ink.piece(atX: 129, y: 5))
        #expect(ink.piece(atX: 150, y: 3) == ink.piece(atX: 152, y: 3))
        #expect(ink.piece(atX: 130, y: 5) == nil && ink.piece(atX: 0, y: 0) == nil)
        #expect(ink.pieces.map(\.ink).sorted() == [3, 16, 71])
        let square = ink.pieces.first { $0.ink == 16 }
        #expect(square.map { [$0.minX, $0.minY, $0.maxX, $0.maxY] } == [10, 8, 14, 12])
    }

    // MARK: - Words that are bars of ink

    @Test("A word that is a bar of ink is found; letters, open words, rules and large letters are not")
    func solidWords() {
        var page = BinaryBitmap(width: 1600, height: 800)
        func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ black: Bool = true) {
            for v in y..<(y + h) { for u in x..<(x + w) { page[u, v] = black } }
        }
        fill(100, 100, 200, 48)                                     // a word filled in from end to end
        fill(130, 92, 10, 8)                                        // with a bump on it
        fill(400, 100, 50, 50)                                      // a letter
        fill(500, 100, 200, 48)                                     // a word with its openings
        for x in stride(from: 510, to: 690, by: 20) { fill(x, 108, 10, 32, false) }
        fill(100, 300, 1200, 10)                                    // a rule
        fill(100, 400, 400, 180)                                    // a block
        fill(800, 100, 1, 1)
        let box = Rect2I(x: 40, y: 40, width: 1500, height: 700)
        let words = CounterOpener.solidWords(in: page, box: box, coreHeight: 50, dpi: 600)
        #expect(words.count == 1)
        let word = Rect2I(x: 100, y: 92, width: 200, height: 56)
        #expect(words.allSatisfy { abs($0.minX - word.minX) <= 2 && abs($0.minY - word.minY) <= 2 && abs($0.maxX - word.maxX) <= 2 && abs($0.maxY - word.maxY) <= 2 }, "\(words)")
        // Not outside the box, and not at the size of a larger type.
        #expect(CounterOpener.solidWords(in: page, box: Rect2I(x: 350, y: 40, width: 1000, height: 700), coreHeight: 50, dpi: 600).isEmpty)
        #expect(CounterOpener.solidWords(in: page, box: box, coreHeight: 25, dpi: 600).isEmpty)
    }

    @Test("A solid word is found where it hangs together with the next line, a neighbour or a strip; a title or a rule is not one")
    func solidWordsInLargerPieces() {
        var page = BinaryBitmap(width: 1600, height: 900)
        func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ black: Bool = true) {
            for v in y..<(y + h) { for u in x..<(x + w) { page[u, v] = black } }
        }
        func open(_ x: Int, _ y: Int) {         // a word with its openings
            fill(x, y, 200, 48)
            for u in stride(from: x + 10, to: x + 190, by: 20) { fill(u, y + 8, 10, 32, false) }
        }
        fill(100, 100, 160, 48); open(260, 100)                     // a solid word and an open one, run together
        open(700, 100); fill(740, 148, 10, 40); fill(700, 188, 160, 48) // a solid word under an open one
        fill(1200, 60, 10, 270); fill(1210, 180, 150, 48)           // a solid word and a strip
        open(100, 500); fill(140, 548, 10, 40); open(100, 588)      // two open words
        fill(600, 500, 130, 130); fill(600, 630, 400, 60)           // the strokes of a title
        fill(100, 800, 1200, 12)                                    // a rule
        let words = CounterOpener.solidWords(
            in: page, box: Rect2I(x: 40, y: 40, width: 1500, height: 820), coreHeight: 50, dpi: 600)
        #expect(words.count == 3, "\(words)")
        for (x, y) in [(160, 124), (780, 210), (1280, 204)] {
            #expect(words.contains { $0.minX <= x && x < $0.maxX && $0.minY <= y && y < $0.maxY && $0.width < 260 }, "\(x), \(y): \(words)")
        }
    }

    @Test("The run lists a page with filled-in shapes only where they were not opened, and a word that stays solid")
    func listedPages() async throws {
        var page = Self.blank(1800, 1500)
        for row in 0..<9 {
            for (i, letter) in "ea3l*eaea3lea*eal".enumerated() where row != 4 || i > 4 {
                Self.draw(letter, on: &page, x: 210 + 80 * i, y: 200 + 120 * row, opening: Self.soft)
            }
        }
        Self.fill(&page, 210, 200 + 120 * 4, 300, 50, Self.ink)
        func kinds(_ mode: CounterOpeningMode) async throws -> [String] {
            ScanTailorCLI.reviewFindings(try await Self.run([Self.scanned(page)], mode).manifest).flatMap(\.lossKinds)
        }
        let on = try await kinds(.on), off = try await kinds(.off)
        #expect(on.contains("solid") && !on.contains("filled"), "\(on)")
        #expect(off.contains("filled"), "\(off)")
        let crisp = try await Self.run([Self.textPage(opening: Self.paper)], .auto).manifest
        #expect(ScanTailorCLI.reviewFindings(crisp).allSatisfy { !$0.lossKinds.contains("filled") && !$0.lossKinds.contains("solid") })
    }

    // MARK: - The book's decision

    @Test("The median page decides; pages without type have no say")
    func decision() {
        func page(_ filled: Int, _ pieces: Int) -> CounterOpener.Census { .init(filledOpenings: filled, pieces: pieces) }
        let softBook = [page(70, 1000), page(400, 1000), page(60, 1000), page(0, 10), nil]
        var soft = CounterOpeningReport(mode: .auto, isOpen: true, medianPerThousand: 70, pagesMeasured: 3)
        soft.onlyEyes = true
        #expect(CounterOpeningReport.decide(.auto, pages: softBook) == soft)
        #expect(CounterOpeningReport.decide(.on, pages: softBook).onlyEyes == false)
        // The stamps of one page do not switch a crisp book.
        let crispBook = [page(2000, 1000), page(12, 1000), page(10, 1000)]
        #expect(!CounterOpeningReport.decide(.auto, pages: crispBook).isOpen)
        #expect(!CounterOpeningReport.decide(.off, pages: softBook).isOpen)
        #expect(CounterOpeningReport.decide(.on, pages: crispBook).isOpen)
        #expect(!CounterOpeningReport.decide(.auto, pages: [nil, page(5, 10)]).isOpen)
    }

    // MARK: - The whole run

    /// A page of made-up text at 600 DPI.
    static func textPage(opening: UInt8) -> GrayscaleBuffer {
        var page = blank(1800, 1500)
        for row in 0..<9 {
            for (i, letter) in "ea3l*eaea3lea*eal".enumerated() {
                draw(letter, on: &page, x: 210 + 80 * i, y: 200 + 120 * row, opening: opening)
            }
        }
        return scanned(page)
    }

    static func run(
        _ pages: [GrayscaleBuffer], _ mode: CounterOpeningMode, range: ClosedRange<Int>? = nil, book: BookProcessingManifest? = nil,
        applies: Bool = false, cache: PipelineCacheOptions? = nil
    ) async throws -> BookPipelineCoordinator.PipelineOutput {
        var configuration = BookPipelineCoordinator.Configuration(
            processingDPI: 600, outputDPI: 300, splitMode: .singlePage,
            enableDewarp: false, enableAutomaticFontScaleCalibration: false,
            enablePerspectiveRectification: false, enableDeskMasking: false, cache: cache
        )
        configuration.openCounters = mode
        configuration.takesOpenCountersFromManifest = applies
        configuration.pageRange = range
        return try await BookPipelineCoordinator(configuration: configuration)
            .processGrayscalePages(pages, writer: DiscardingWriter(), accelerator: PortableComputeAccelerator(), existingManifest: book)
    }

    @Test("A soft book is opened by auto, laid out as without the opening, and the manifest says why")
    func softBook() async throws {
        let pages = [Self.textPage(opening: Self.soft), Self.textPage(opening: Self.soft)]
        let off = try await Self.run(pages, .off), auto = try await Self.run(pages, .auto)
        let report = try #require(auto.manifest.counterOpening)
        #expect(report.isOpen && report.mode == .auto && report.pagesMeasured == 2, "\(report)")
        #expect((report.medianPerThousand ?? 0) > 500, "\(report)")
        #expect(off.manifest.counterOpening?.isOpen == false)
        #expect(auto.manifest.pages.map(\.layoutPlan) == off.manifest.pages.map(\.layoutPlan))
        for i in 0..<2 {
            #expect(auto.manifest.pages[i].openings?.isOpen == true && off.manifest.pages[i].openings?.isOpen == false)
            #expect(auto.manifest.pages[i].openings?.census == off.manifest.pages[i].openings?.census)
            let before = off.outputBitmapsAtOutputDPI[i], after = auto.outputBitmapsAtOutputDPI[i]
            #expect(Self.holes(before) == 0 && Self.holes(after) > 150, "\(Self.holes(before)) and \(Self.holes(after))")
            #expect(after.subtracting(before).isEmpty)
        }
        let decoded = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONEncoder().encode(auto.manifest))
        #expect(decoded.counterOpening == report && decoded.pages[0].openings == auto.manifest.pages[0].openings)
        let line = try #require(ScanTailorCLI.formatOpeningLine(auto.manifest))
        #expect(line.contains("opened, because the scan is soft") && line.contains("check figures and note numbers against the scan"))
        // The bays of the "3" are not eyes, and stay as they are under auto; every "e" and "a" is open.
        let openings = try #require(auto.manifest.pages[0].openings), still = try #require(openings.stillFilled)
        #expect(still * 3 <= openings.census.filledOpenings, "\(still) of \(openings.census.filledOpenings)")
        #expect(off.manifest.pages[0].openings?.stillFilled == nil)
        #expect(ScanTailorCLI.formatOpeningLine(off.manifest)?.contains("note numbers") == false)
        #expect(ScanTailorCLI.formatManifestSummary(auto.manifest).contains(line))
        #expect(ScanTailorCLI.formatOpeningLine(off.manifest)?.contains("as asked (--open-counters off") == true)
    }

    @Test("A page drawn again comes out as in the whole book when the book's manifest is given; without it the run says so")
    func partOfABook() async throws {
        // Two soft pages and a crisp one, which on its own would stay as it is.
        let pages = [Self.textPage(opening: Self.soft), Self.textPage(opening: Self.soft), Self.textPage(opening: Self.paper)]
        let whole = try await Self.run(pages, .auto)
        #expect(whole.manifest.counterOpening?.isOpen == true && whole.manifest.counterOpening?.sawPartOfBook == nil)

        let alone = try await Self.run([pages[2]], .auto, range: 1...1)
        let report = try #require(alone.manifest.counterOpening)
        #expect(!report.isOpen && report.sawPartOfBook == true && report.isFromManifest == nil, "\(report)")
        let line = try #require(ScanTailorCLI.formatOpeningLine(alone.manifest))
        #expect(line.contains("judged from the pages of this run alone") && line.contains("--apply-manifest"), "\(line)")

        // --manifest (auto, with the stored manifest) and --apply-manifest (its decision).
        for (mode, applies) in [(CounterOpeningMode.auto, false), (.on, true)] {
            let again = try await Self.run([pages[2]], mode, range: 1...1, book: whole.manifest, applies: applies)
            let taken = try #require(again.manifest.counterOpening)
            #expect(taken.isOpen && taken.isFromManifest == true && taken.pagesMeasured == 3, "\(taken)")
            #expect(taken.medianPerThousand == whole.manifest.counterOpening?.medianPerThousand)
            #expect(again.cleanedBitmapsAtProcessingDPI == [whole.cleanedBitmapsAtProcessingDPI[2]])
            #expect(ScanTailorCLI.formatOpeningLine(again.manifest)?.contains("as in the book whose manifest was given") == true)
        }
        // The command line has the last word, and a new run of the whole book is measured anew.
        #expect(try await Self.run([pages[2]], .off, range: 1...1, book: whole.manifest).manifest.counterOpening?.isOpen == false)
        #expect(try await Self.run(pages, .auto, book: whole.manifest).manifest.counterOpening?.isFromManifest == nil)
    }

    @Test("A crisp book is not switched, and its pages are the same to the pixel")
    func crispBook() async throws {
        let pages = [Self.textPage(opening: Self.paper)]
        let off = try await Self.run(pages, .off), auto = try await Self.run(pages, .auto)
        #expect(auto.manifest.counterOpening?.isOpen == false)
        #expect(auto.outputBitmapsAtOutputDPI == off.outputBitmapsAtOutputDPI)
        #expect(auto.cleanedBitmapsAtProcessingDPI == off.cleanedBitmapsAtProcessingDPI)
        #expect(ScanTailorCLI.formatOpeningLine(auto.manifest)?.contains("drawn as found (about 0 eyes filled in") == true)
    }

    @Test("The switch changes no cached page: a run from the cache draws the same with either setting")
    func fromTheCache() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("counter-opener-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = PipelineCacheOptions(directory: folder, codeVersion: "test", sourceFingerprint: nil)
        let pages = [Self.textPage(opening: Self.soft)]
        let off = try await Self.run(pages, .off, cache: cache), auto = try await Self.run(pages, .auto, cache: cache)
        #expect(auto.manifest.run?.cache?.scansReused == 1)
        #expect(auto.outputBitmapsAtOutputDPI != off.outputBitmapsAtOutputDPI)
        #expect(try await Self.run(pages, .auto).outputBitmapsAtOutputDPI == auto.outputBitmapsAtOutputDPI)
    }

    @Test("A manifest without the new fields is read, and has no line")
    func olderManifest() async throws {
        let run = try await Self.run([Self.textPage(opening: Self.paper)], .off)
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(run.manifest)) as? [String: Any])
        json["counterOpening"] = nil
        json["pages"] = (json["pages"] as? [[String: Any]])?.map { var p = $0; p["openings"] = nil; return p }
        let old = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.counterOpening == nil && old.pages[0].openings == nil)
        #expect(ScanTailorCLI.formatOpeningLine(old) == nil)
    }

    @Test("--open-counters takes auto, on and off")
    func option() throws {
        func mode(_ args: [String]) throws -> CounterOpeningMode { try ScanTailorCLI.parseProcessOptions(["in.pdf", "-o", "out.pdf"] + args).openCounters }
        #expect(try mode([]) == .auto)
        #expect(try mode(["--open-counters", "on", "--no-ocr"]) == .on)
        #expect(try mode(["--open-counters", "OFF"]) == .off)
        #expect(throws: (any Error).self) { try mode(["--open-counters"]) }
        #expect(throws: (any Error).self) { try mode(["--open-counters", "perhaps"]) }
        #expect(ScanTailorCLI.usageText.contains("--open-counters <mode>"))
    }
}

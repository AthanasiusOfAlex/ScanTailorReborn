import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend
@testable import ScanTailorCLI

/// Scans held in memory, so that a run can take a part of them (`--page-range`) as from a PDF.
struct ScanReader: PDFSourceReader {
    var scans: [GrayscaleBuffer]
    var pageCount: Int { scans.count }
    /// By scan (from 0): how many times too large the file says its page is.
    var oversize: [Int: Double] = [:]

    func pageBoxPoints(at index: Int) throws(PDFReadError) -> Rect2D {
        let scan = scans[index], points = 72.0 / Double(scan.dpi) * (oversize[index] ?? 1)
        return Rect2D(x: 0, y: 0, width: Double(scan.width) * points, height: Double(scan.height) * points)
    }

    /// The scan as it is when its own resolution is asked for, else the nearest pixels.
    func rasterizePage(at index: Int, targetDPI: Int) async throws(PDFReadError) -> GrayscaleBuffer {
        let scan = scans[index], box = try pageBoxPoints(at: index)
        let width = max(1, Int((box.width * Double(targetDPI) / 72).rounded())), height = max(1, Int((box.height * Double(targetDPI) / 72).rounded()))
        if width == scan.width, height == scan.height { return GrayscaleBuffer(width: width, height: height, dpi: targetDPI, pixels: scan.pixels) }
        var out = GrayscaleBuffer(width: width, height: height, dpi: targetDPI, initialValue: 255)
        for y in 0..<height {
            for x in 0..<width { out.pixels[y * width + x] = scan.pixels[y * scan.height / height * scan.width + x * scan.width / width] }
        }
        return out
    }
}

/// What a book decides from all its pages, a page drawn again from its manifest takes over.
@Suite("A page drawn again comes out as in its book")
struct PageOfItsBookTests {
    typealias Marks = RecurringLightMarksTests

    static func run(
        _ reader: ScanReader, range: ClosedRange<Int>? = nil, book: BookProcessingManifest? = nil,
        dpi: Int = 300, set: (inout BookPipelineCoordinator.Configuration) -> Void = { _ in }
    ) async throws -> Marks.Run {
        var configuration = BookPipelineCoordinator.Configuration(
            processingDPI: dpi, outputDPI: dpi / 2, splitMode: .singlePage,
            enableDewarp: false, enableAutomaticFontScaleCalibration: false,
            enablePerspectiveRectification: false, enableDeskMasking: false, jobs: 4)
        configuration.pageRange = range
        configuration.tint = .off
        set(&configuration)
        // As it comes from the file.
        let stored = try book.map { try JSONDecoder().decode(BookProcessingManifest.self, from: JSONEncoder().encode($0)) }
        let output = try await BookPipelineCoordinator(configuration: configuration).processBook(
            reader: reader, writer: DiscardingPDFWriter(), accelerator: PortableComputeAccelerator(), existingManifest: stored)
        return Marks.Run(output: output, words: [])
    }

    // MARK: - Light marks at the foot

    /// Ten scans with the mark; a pen stroke runs through it on the fifth.
    static let marked = ScanReader(scans: (0..<10).map { Marks.page(Marks.marked() + Marks.strokeInk(on: $0), dx: Marks.shift($0)) })

    @Test("The light mark a book learned leaves a scan drawn again; without the manifest it stays, and the run says so", arguments: [3, 5])
    func lightMark(scan: Int) async throws {
        let book = try await Self.run(Self.marked)
        #expect(book.manifest.leftOutMarks?.first?.scans == Array(1...10))

        let alone = try await Self.run(Self.marked, range: scan...scan)
        #expect(alone.ink(1, Marks.around) > 2000 && alone.manifest.leftOutMarks == nil)
        #expect(alone.manifest.keptLightMarks?.first?.reason == .tooFewScans)

        let again = try await Self.run(Self.marked, range: scan...scan, book: book.manifest)
        #expect(again.output.cleanedBitmapsAtProcessingDPI[0] == book.output.cleanedBitmapsAtProcessingDPI[scan - 1])
        #expect(again.box(1) == book.box(scan))
        #expect(again.manifest.pages[0].strokesAtMarkBoxes == book.manifest.pages[scan - 1].strokesAtMarkBoxes)
        #expect(again.manifest.leftOutMarks?.map(\.scans) == [[scan]] && again.manifest.keptLightMarks == nil)
        #expect(ScanTailorCLI.formatLeftOutMarks(again.manifest)?.hasPrefix("Left out: a light mark that recurs at the foot of 1 scan ") == true)

        // `--manifest book.json --page-range 3` writes the manifest of the page over that of the book; the same command again
        // finds only the former.
        let same = try await Self.run(Self.marked, range: scan...scan, book: again.manifest)
        #expect(same.output.cleanedBitmapsAtProcessingDPI == again.output.cleanedBitmapsAtProcessingDPI)
        #expect(same.manifest.leftOutMarks == again.manifest.leftOutMarks && same.manifest.isPartOfItsBook == true)
        #expect(book.manifest.isPartOfItsBook == nil)

        // Its own manifest has what it takes to draw the page a third time.
        let third = try await Self.run(Self.marked, range: scan...scan, book: again.manifest) { $0.takesBookDecisionsFromManifest = true }
        #expect(third.output.cleanedBitmapsAtProcessingDPI == again.output.cleanedBitmapsAtProcessingDPI)
    }

    @Test("A manifest without the picture of the mark, or of other scans, decides nothing")
    func manifestThatCannotTell() async throws {
        let book = try await Self.run(Self.marked)
        var old = book.manifest
        old.leftOutMarks = old.leftOutMarks?.map { LeftOutMark(edge: $0.edge, size: $0.size, darkness: $0.darkness, scans: $0.scans) }
        let again = try await Self.run(Self.marked, range: 3...3, book: old)
        #expect(again.manifest.leftOutMarks == nil && again.manifest.keptLightMarks?.first?.reason == .tooFewScans)
        #expect(again.ink(1, Marks.around) > 2000)

        // The manifest of three scans, which learned nothing, does not speak for ten.
        let part = try await Self.run(Self.marked, range: 1...3)
        #expect(part.manifest.leftOutMarks == nil)
        let whole = try await Self.run(Self.marked, book: part.manifest) { $0.takesBookDecisionsFromManifest = true }
        #expect(whole.manifest.leftOutMarks == book.manifest.leftOutMarks)
        #expect(whole.output.cleanedBitmapsAtProcessingDPI == book.output.cleanedBitmapsAtProcessingDPI)
    }

    @Test("The whole book from its own manifest is the same; a book that keeps its marks keeps them on a page drawn again")
    func wholeBookAndKeptMarks() async throws {
        let book = try await Self.run(Self.marked)
        let again = try await Self.run(Self.marked, book: book.manifest) { $0.takesBookDecisionsFromManifest = true }
        #expect(again.output.cleanedBitmapsAtProcessingDPI == book.output.cleanedBitmapsAtProcessingDPI)
        #expect(again.manifest.leftOutMarks == book.manifest.leftOutMarks)

        let keeps = try await Self.run(Self.marked) { $0.keepsLightMarks = true }
        let page = try await Self.run(Self.marked, range: 3...3, book: keeps.manifest)
        #expect(page.output.cleanedBitmapsAtProcessingDPI[0] == keeps.output.cleanedBitmapsAtProcessingDPI[2])
        #expect(page.manifest.keepsLightMarks == true && page.manifest.keptLightMarks == nil)
        // The command line has the last word.
        let told = try await Self.run(Self.marked, range: 3...3, book: book.manifest) { $0.keepsLightMarks = true }
        #expect(told.ink(1, Marks.around) > 2000 && told.manifest.leftOutMarks == nil)
    }

    @Test("What the book kept and named is named again for the scans of the run; what it passed over is not")
    func keptLines() async throws {
        // The paper lies at one place under the line on every scan: nobody can tell it from a mark.
        let still = ScanReader(scans: (0..<10).map { _ in Marks.page(Marks.marked()) })
        let book = try await Self.run(still)
        #expect(book.manifest.keptLightMarks?.map(\.reason) == [.pageStandsStill])
        let again = try await Self.run(still, range: 4...5, book: book.manifest)
        let kept = try #require(again.manifest.keptLightMarks?.first)
        #expect(kept.reason == .pageStandsStill && kept.scans == [4, 5] && kept.firstBox == book.manifest.keptLightMarks?.first?.firstBox)
        #expect(again.output.cleanedBitmapsAtProcessingDPI == Array(book.output.cleanedBitmapsAtProcessingDPI[3...4]))
        let line = try #require(ScanTailorCLI.formatKeptLightMarks(again.manifest))
        #expect(line.hasPrefix("Kept: a light line recurs at the foot of 2 scans.") && line.contains("\"s4\": { \"erase\""), "\(line)")
        let one = try await Self.run(still, range: 4...4, book: book.manifest)
        #expect(ScanTailorCLI.formatKeptLightMarks(one.manifest)?.hasPrefix("Kept: a light line recurs at the foot of 1 scan. ") == true)

        // On two scans of ten: the whole book says nothing of it.
        let rare = ScanReader(scans: (0..<10).map { Marks.page($0 < 2 ? Marks.marked() : [], dx: Marks.shift($0)) })
        let quiet = try await Self.run(rare)
        #expect(quiet.manifest.keptLightMarks == nil && quiet.manifest.leftOutMarks == nil)
        #expect(try await Self.run(rare, range: 1...1).manifest.keptLightMarks != nil)
        #expect(try await Self.run(rare, range: 1...1, book: quiet.manifest).manifest.keptLightMarks == nil)
    }

    @Test("A scan that kept the mark because pale print runs into it keeps it when it is drawn again, and says so each time")
    func printOnTheMark() async throws {
        // Pale letters between and over those of the mark, and past its end.
        let word: [(Rect2I, UInt8)] = (0..<8).map { (Rect2I(x: 900 + $0 * 22, y: 1410, width: 9, height: 34), UInt8(120)) }
        let reader = ScanReader(scans: (0..<10).map { Marks.page(Marks.marked() + ($0 == 5 ? word : []), dx: Marks.shift($0)) })
        let book = try await Self.run(reader)
        #expect(book.manifest.leftOutMarks?.map(\.scans) == [[1, 2, 3, 4, 5, 7, 8, 9, 10]])
        #expect(book.manifest.keptLightMarks?.map(\.scans) == [[6]])
        let again = try await Self.run(reader, range: 5...6, book: book.manifest)
        #expect(again.output.cleanedBitmapsAtProcessingDPI == Array(book.output.cleanedBitmapsAtProcessingDPI[4...5]))
        #expect(again.manifest.leftOutMarks?.map(\.scans) == [[5]] && again.manifest.keptLightMarks == book.manifest.keptLightMarks)
        // Alone, no mark is left out of the run: its manifest still tells why the mark stands there.
        let alone = try await Self.run(reader, range: 6...6, book: book.manifest)
        let third = try await Self.run(reader, range: 6...6, book: alone.manifest)
        for run in [alone, third] {
            #expect(run.output.cleanedBitmapsAtProcessingDPI[0] == book.output.cleanedBitmapsAtProcessingDPI[5])
            #expect(run.manifest.leftOutMarks == nil && run.manifest.keptLightMarks == book.manifest.keptLightMarks)
        }
    }

    @Test("The manifest of a book drawn before the rule existed keeps the mark on a page drawn again, as on the pages of that book", arguments: [false, true])
    func manifestFromBeforeTheRule(given: Bool) async throws {
        let book = try await Self.run(Self.marked) { $0.keepsLightMarks = true }
        var old = book.manifest
        old.keepsLightMarks = nil
        // All ten scans, or three of them, which without the manifest would name the mark.
        for range in given ? [1...10, 3...5] : [3...5] {
            let again = try await Self.run(Self.marked, range: range, book: old) { $0.takesBookDecisionsFromManifest = given }
            #expect(again.output.cleanedBitmapsAtProcessingDPI == Array(book.output.cleanedBitmapsAtProcessingDPI[(range.lowerBound - 1)..<range.upperBound]))
            #expect(again.manifest.leftOutMarks == nil && again.manifest.keptLightMarks == nil)
            #expect(again.manifest.keepsLightMarks == true)
        }
    }

    @Test("A line that the whole book could not judge is not said to be judged by a run of the whole book, on a page drawn again either")
    func wholeBookCouldNotTell() async throws {
        let short = ScanReader(scans: (0..<4).map { Marks.page(Marks.marked(), dx: Marks.shift($0)) })
        let book = try await Self.run(short)
        let again = try await Self.run(short, range: 2...2, book: book.manifest), alone = try await Self.run(short, range: 2...2)
        for (run, isPart) in [(book, false), (again, false), (alone, true)] {
            let line: String = ScanTailorCLI.formatKeptLightMarks(run.manifest) ?? ""
            #expect(line.contains("too few scans") && line.contains("a run of the whole book") == isPart, "\(line)")
        }
    }

    // MARK: - The text blocks and the zones of a tight book with side notes

    /// Six scans of a book whose paragraphs fuse with the notes beside them, at 600 dpi.
    static func tightBook() -> ScanReader {
        ScanReader(scans: [(600, true, false), (480, false, true), (720, true, true), (612, false, false), (540, true, true), (660, false, true)].map {
            let ink = ColumnProfileBlockTests.draw(x: $0.0, left: $0.1, right: $0.2)
            var gray = GrayscaleBuffer(width: ink.width, height: ink.height, dpi: 600, initialValue: 235)
            for y in 0..<ink.height { for x in 0..<ink.width where ink[x, y] { gray.pixels[y * ink.width + x] = 30 } }
            return gray
        })
    }

    @Test("A page of a tight book with side notes gets the columns of its book as its text block, and the book's zones")
    func tightPage() async throws {
        let reader = Self.tightBook()
        let book = try await Self.run(reader, dpi: 600)
        let width = try #require(book.manifest.columnGate?.columnWidthInches)
        #expect(abs(width - 4.99) < 0.05, "\(width)")
        let whole = book.manifest.pages[2].layoutPlan

        let alone = try await Self.run(reader, range: 3...3, dpi: 600)
        #expect(alone.manifest.columnGate == .init(columnWidthInches: nil))
        #expect(alone.manifest.pages[0].layoutPlan.textBlockBox!.width > whole.textBlockBox!.width + 300, "the notes are fused with the columns")

        let again = try await Self.run(reader, range: 3...3, book: book.manifest, dpi: 600)
        let plan = again.manifest.pages[0].layoutPlan
        #expect(plan.textBlockBox == whole.textBlockBox)
        #expect(plan.sourceContentBox == whole.sourceContentBox && plan.marginaliaBoxes == whole.marginaliaBoxes)
        #expect(again.manifest.columnGate == book.manifest.columnGate && again.manifest.marginaliaModel == book.manifest.marginaliaModel)
        #expect(again.manifest.marginTypeHeight == book.manifest.marginTypeHeight && book.manifest.marginTypeHeight != nil)
    }

    @Test("Whether a mark in the margin is type is judged by the type height of the book, not of the page alone")
    func typeHeightOfTheBook() throws {
        typealias R = MarginRoomTests
        // Beside type 40 px tall the word is type; beside a page's own small print of 20 px so is the speck.
        let page = ContentBoxDetector.DetectionResult(
            contentBox: R.page([R.speck]).contentBox, mainBodyBox: R.block,
            retainedClusters: [
                .init(exactBounds: R.block, foregroundPixels: 3_000_000, largestComponentPixels: 900, pieceCount: 4000, pieceHeight: 20, pieceWidth: 12),
                R.speck,
            ],
            rejectedClusters: [], textBlockBox: R.block, marginaliaBoxes: [R.speck.exactBounds], confidence: 0.95)
        let input = MarginHarmonizer.PageInput(pageIndex: 0, side: .single, pageSize: Size2I(width: 4200, height: 6000), dpi: 600, detection: page)
        let alone = MarginHarmonizer().harmonizeBook(pages: [input])
        #expect(alone.typeHeight == 20 && alone.pagePlans[0].marksWithoutRoom == nil)
        let ofBook = MarginHarmonizer().harmonizeBook(pages: [input], bookTypeHeight: 40)
        #expect(ofBook.typeHeight == 40 && ofBook.pagePlans[0].marksWithoutRoom == [R.speck.exactBounds])
    }

    // MARK: - The scale

    @Test("A scan whose page the file declares four times too large keeps the scale of its book")
    func scaleOfTheBook() async throws {
        var reader = ScanReader(scans: (0..<5).map { Marks.page(dx: Marks.shift($0)) })
        reader.oversize = [3: 4]
        let book = try await Self.run(reader)
        #expect(book.manifest.scaleBasis == .declared)
        let alone = try await Self.run(reader, range: 4...4)
        #expect(alone.manifest.fontScaleEstimate?.wasAutoRescaled == true, "judged by itself the page is too large")

        let again = try await Self.run(reader, range: 4...4, book: book.manifest)
        #expect(again.manifest.fontScaleEstimate?.wasAutoRescaled != true)
        #expect(again.output.cleanedBitmapsAtProcessingDPI[0] == book.output.cleanedBitmapsAtProcessingDPI[3])
        // The manifest of that page alone does not set the scale of the book, where the page is one of five.
        let resized = try await Self.run(reader, range: 1...3, book: again.manifest) { $0.takesBookDecisionsFromManifest = true }
        #expect(resized.manifest.scaleBasis == .declared)
    }

    // MARK: - Blank pages

    @Test("A blank page between two pages of the book is a page when it is drawn again, alone or at the end of a range", arguments: [3...3, 3...4])
    func blankPage(range: ClosedRange<Int>) async throws {
        let reader = ScanReader(scans: (0..<5).map {
            $0 == 2 ? GrayscaleBuffer(width: Marks.width, height: Marks.height, dpi: 300, initialValue: 235) : Marks.page(dx: Marks.shift($0))
        })
        let book = try await Self.run(reader)
        #expect(book.manifest.pages.count == 5)
        let alone = try await Self.run(reader, range: range)
        #expect(alone.manifest.pages.count == range.count - 1 && alone.manifest.prunedPages.first?.kind == "leadingBlank")
        let again = try await Self.run(reader, range: range, book: book.manifest)
        #expect(again.manifest.pages.count == range.count && again.manifest.prunedPages.isEmpty)
        #expect(again.output.cleanedBitmapsAtProcessingDPI == Array(book.output.cleanedBitmapsAtProcessingDPI[(range.lowerBound - 1)..<range.upperBound]))
    }

    // MARK: - Covers

    @Test("A cover drawn again is a cover: left out, or drawn whole, as in its book", arguments: [CoverHandling.auto, .keep])
    func cover(handling: CoverHandling) async throws {
        let reader = ScanReader(scans: (0..<5).map { i -> GrayscaleBuffer in
            guard i == 0 else { return Marks.page(dx: Marks.shift(i)) }
            var gray = GrayscaleBuffer(width: Marks.width, height: Marks.height, dpi: 300, initialValue: 70)
            for y in 300..<360 { for x in 400..<800 where x / 20 % 2 == 0 { gray.pixels[y * Marks.width + x] = 220 } }
            return gray
        })
        func run(_ range: ClosedRange<Int>? = nil, _ book: BookProcessingManifest? = nil) async throws -> Marks.Run {
            try await Self.run(reader, range: range, book: book) { ($0.coverHandling, $0.tint) = (handling, .halftone) }
        }
        let book = try await run()
        #expect(book.manifest.covers?.map(\.scan) == [1])
        #expect(try await run(1...1).manifest.covers?.isEmpty == true, "one scan does not show what the book's paper is like")
        let again = try await run(1...1, book.manifest)
        #expect(again.manifest.covers == book.manifest.covers)
        if handling == .keep {
            #expect(again.box(1) == book.box(1) && again.box(1) == Rect2I(x: 0, y: 0, width: Marks.width, height: Marks.height))
            #expect(again.output.cleanedBitmapsAtProcessingDPI[0] == book.output.cleanedBitmapsAtProcessingDPI[0])
        } else {
            #expect(again.manifest.pages.isEmpty && again.manifest.prunedPages == book.manifest.prunedPages)
        }
        // The other scans have none.
        #expect(try await run(2...3, book.manifest).manifest.covers?.isEmpty == true)
    }
}

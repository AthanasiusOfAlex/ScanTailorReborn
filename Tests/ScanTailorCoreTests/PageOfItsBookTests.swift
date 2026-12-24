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
}

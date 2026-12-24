import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend
@testable import ScanTailorCLI

private final class ReadLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Int] = []
    func add(_ words: Int) { lock.lock(); storage.append(words); lock.unlock() }
    var words: [Int] { lock.lock(); defer { lock.unlock() }; return storage }
}

private struct CountingWriter: PDFDocumentWriter, ~Copyable {
    let log: ReadLog
    mutating func appendPage(
        bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]
    ) throws(PDFWriteError) { log.add(ocrLayer.count) }
    consuming func finalize() throws(PDFWriteError) {}
}

/// "Reads" a word wherever a solid black square of 14 px stands: in these pages only the letters of the mark hold one.
private struct MarkReader: OCREngine {
    func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] {
        for y in stride(from: 0, to: bitmap.height - 14, by: 2) {
            for x in stride(from: 0, to: bitmap.width - 14, by: 2) where bitmap[x, y] {
                if bitmap.cropped(to: Rect2I(x: x, y: y, width: 14, height: 14)).countBlackPixels() == 196 {
                    return [RecognizedTextObservation(text: "GOOGLE", confidence: 0.9, boundingBox: Rect2D(x: 0, y: 0, width: 0.1, height: 0.1))]
                }
            }
        }
        return []
    }
}

/// A light mark that recurs at one place of the scans leaves the book; print never does. Pages are 4.0 x 5.0 in at
/// 300 dpi, paper 235, print 30.
@Suite("Light marks that recur at the foot of the scans")
struct RecurringLightMarksTests {
    static let width = 1200, height = 1500
    /// The mark: ten letters, 230 x 30 px, wholly in the lowest tenth of the page.
    static let mark = Rect2I(x: 800, y: 1420, width: 230, height: 30)
    static let letters = (0..<10).map { Rect2I(x: 800 + $0 * 23, y: 1420, width: 23 - ($0 == 9 ? 0 : 6), height: 30) }
    /// A pen stroke that runs through the mark and past it.
    static let stroke = Rect2I(x: 850, y: 1404, width: 8, height: 60)

    /// A page with 40 lines of type, and the ink given, each piece with its grey.
    static func page(_ extra: [(Rect2I, UInt8)] = [], print: UInt8 = 30, dy: Int = 0) -> GrayscaleBuffer {
        var gray = GrayscaleBuffer(width: width, height: height, dpi: 300, initialValue: 235)
        var ink: [(Rect2I, UInt8)] = extra
        for i in 0..<40 {
            ink += RunningHeaderDetectionTests.lineRects(baseline: 180 + dy + i * 28, x0: 200, x1: 1000, core: 14).map { ($0, print) }
        }
        for (r, value) in ink {
            for y in r.minY..<r.maxY { for x in r.minX..<r.maxX { gray.pixels[y * width + x] = min(gray.pixels[y * width + x], value) } }
        }
        return gray
    }

    static func marked(_ grey: UInt8 = 150, dx: Int = 0) -> [(Rect2I, UInt8)] {
        letters.map { ($0.offsetBy(dx: dx, dy: 0), grey) }
    }

    /// The stroke on the fifth page of a book, nothing on the others.
    static func strokeInk(on index: Int) -> [(Rect2I, UInt8)] {
        guard index == 4 else { return [] }
        return [(stroke, UInt8(10))]
    }

    struct Run {
        var output: BookPipelineCoordinator.PipelineOutput
        var words: [Int]
        var manifest: BookProcessingManifest { output.manifest }
        func ink(_ page: Int, _ rect: Rect2I) -> Int { output.cleanedBitmapsAtProcessingDPI[page - 1].cropped(to: rect).countBlackPixels() }
        func box(_ page: Int) -> Rect2I? { manifest.pages[page - 1].layoutPlan.sourceContentBox }
    }

    static func run(_ pages: [GrayscaleBuffer], json: String? = nil, cache: URL? = nil) async throws -> Run {
        let log = ReadLog()
        let output = try await BookPipelineCoordinator(configuration: .init(
            processingDPI: 300, outputDPI: 150, splitMode: .singlePage,
            enableDewarp: false, enableAutomaticFontScaleCalibration: false,
            enablePerspectiveRectification: false, enableDeskMasking: false,
            adjustments: try json.map { try AdjustmentsTests.adjustments($0) } ?? .empty,
            jobs: 4, cache: cache.map { PipelineCacheOptions(directory: $0, codeVersion: "test-1") }
        )).processGrayscalePages(
            pages, writer: CountingWriter(log: log), accelerator: PortableComputeAccelerator(), ocrEngine: MarkReader(), existingManifest: nil
        )
        return Run(output: output, words: log.words)
    }

    static let around = Rect2I(x: mark.minX - 6, y: mark.minY - 6, width: mark.width + 12, height: mark.height + 12)

    @Test("A light mark at the same place of ten scans goes, from the page, its box and its text; a dark stroke through it stays")
    func removesTheMark() async throws {
        let pages = (0..<10).map { i -> GrayscaleBuffer in
            Self.page(Self.marked() + Self.strokeInk(on: i))
        }
        let clean = try await Self.run((0..<10).map { _ in Self.page() })
        let run = try await Self.run(pages)
        for page in 1...10 where page != 5 {
            #expect(run.ink(page, Self.around) == 0, "page \(page)")
            #expect(run.box(page) == clean.box(page), "page \(page)")
        }
        // The stroke stays whole; of the letters only what touches it.
        let kept = run.ink(5, Self.stroke), all = run.ink(5, Self.around.union(Self.stroke))
        #expect(kept >= Self.stroke.width * Self.stroke.height * 95 / 100, "\(kept)")
        #expect(all <= kept + 12 * Self.mark.height, "\(all) against \(kept)")
        #expect(run.manifest.canonicalCanvasSizeAtProcessingDPI == clean.manifest.canonicalCanvasSizeAtProcessingDPI)
        #expect(run.words.enumerated().allSatisfy { $0.offset == 4 || $0.element == 0 }, "\(run.words)")
        let marks = run.manifest.leftOutMarks ?? []
        #expect(marks.count == 1, "\(marks)")
        #expect(marks.first?.edge == LeftOutMark.Edge.foot)
        #expect(marks.first?.scans == Array(1...10))
        #expect(run.manifest.pages[4].leftOutMarkBoxes?.count == 1)
        let line = "Left out: a light mark that recurs at the foot of 10 scans (a watermark?)"
        let summary: String = ScanTailorCLI.formatReviewSummary(run.manifest) ?? ""
        #expect(summary.contains(line), "\(summary)")
        #expect(ScanTailorCLI.formatPageTable(run.manifest).contains(line))
        let stored = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONEncoder().encode(run.manifest))
        #expect(stored.leftOutMarks == marks)
        #expect(stored.pages[4].leftOutMarkBoxes == run.manifest.pages[4].leftOutMarkBoxes)
    }

    @Test("A mark whose letters differ in darkness goes whole when the most of it is light")
    func removesDarkerLetters() async throws {
        // Three of the ten letters at 0.30 of the paper, darker than the gate for a mark as a whole.
        let ink: [(Rect2I, UInt8)] = Self.letters.enumerated().map { ($0.element, $0.offset < 3 ? 70 : 150) }
        let run = try await Self.run((0..<10).map { i -> GrayscaleBuffer in
            Self.page(ink + Self.strokeInk(on: i))
        })
        for page in 1...10 where page != 5 { #expect(run.ink(page, Self.around) == 0, "page \(page)") }
        #expect(run.ink(5, Self.stroke) >= Self.stroke.width * Self.stroke.height * 95 / 100)
    }

    @Test("A dark running foot at the same place stays, and so does a light mark on two scans of ten")
    func keepsPrintAndRareMarks() async throws {
        let foot = try await Self.run((0..<10).map { _ in Self.page(Self.marked(30)) })
        #expect(foot.manifest.leftOutMarks == nil)
        let rare = try await Self.run((0..<10).map { Self.page($0 < 2 ? Self.marked() : []) })
        #expect(rare.manifest.leftOutMarks == nil)
        for page in 1...10 { #expect(foot.ink(page, Self.around) > 3000, "page \(page)") }
        for page in 1...2 { #expect(rare.ink(page, Self.around) > 3000, "page \(page)") }
        #expect(ScanTailorCLI.formatLeftOutMarks(foot.manifest) == nil)
    }

    @Test("In a book printed pale a running foot as pale as the print stays")
    func keepsPalePrint() async throws {
        let run = try await Self.run((0..<10).map { _ in Self.page(Self.marked(125), print: 120) })
        #expect(run.manifest.leftOutMarks == nil)
        for page in 1...10 { #expect(run.ink(page, Self.around) > 3000, "page \(page)") }
    }

    @Test("Print that stands at the place of the mark on a scan without it stays, light or not")
    func keepsOtherInkAtThePlace() async throws {
        // Page 5 has no mark but a short light word where the mark stands on the others.
        let word: [(Rect2I, UInt8)] = [(Rect2I(x: 860, y: 1424, width: 9, height: 20), 150), (Rect2I(x: 874, y: 1424, width: 9, height: 20), 150)]
        let run = try await Self.run((0..<10).map { Self.page($0 == 4 ? word : Self.marked()) })
        #expect(run.ink(5, Self.around) >= 300)
        #expect(run.manifest.leftOutMarks?.first?.scans == [1, 2, 3, 4, 6, 7, 8, 9, 10])
    }

    @Test("A rectangle of `erase` round a mark that goes by itself is no error, and the cache keeps the marks apart")
    func worksWithEraseAndCache() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("light-marks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let pages = (0..<6).map { _ in Self.page(Self.marked()) }
        let first = try await Self.run(pages, cache: directory)
        let erase = #"{ "pages": { "s3": { "erase": [["1580px","2820px","2080px","2920px"]] } } }"#
        let second = try await Self.run(pages, json: erase, cache: directory)
        #expect(second.manifest.run?.cache?.scansReused == 6)
        #expect(first.manifest.leftOutMarks?.count == 1)
        #expect(second.manifest.leftOutMarks == first.manifest.leftOutMarks)
        #expect(second.output.cleanedBitmapsAtProcessingDPI == first.output.cleanedBitmapsAtProcessingDPI)
        let report = second.manifest.adjustments.map(ScanTailorCLI.formatAdjustmentReport) ?? ""
        #expect(!report.contains("no ink in rectangle"), "\(report)")
    }
}

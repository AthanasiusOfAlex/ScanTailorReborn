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

    /// How the paper of scan `i` lies on the glass: no two scans of twelve agree. A mark is taken for a watermark only
    /// when the page moves under it.
    static func shift(_ i: Int) -> Int { [0, 14, -10, 22, 6, -18, 30, -26, 10, -4, 18, -14][i % 12] }

    /// A page with 40 lines of type, and the ink given, each piece with its grey.
    /// The type lies `dx` pixels to the right of its place; the ink given does not move.
    static func page(_ extra: [(Rect2I, UInt8)] = [], print: UInt8 = 30, dx: Int = 0) -> GrayscaleBuffer {
        var gray = GrayscaleBuffer(width: width, height: height, dpi: 300, initialValue: 235)
        var ink: [(Rect2I, UInt8)] = extra
        for i in 0..<40 {
            ink += RunningHeaderDetectionTests.lineRects(baseline: 180 + i * 28, x0: 200, x1: 1000, core: 14).map { ($0.offsetBy(dx: dx, dy: 0), print) }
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

    static func run(_ pages: [GrayscaleBuffer], json: String? = nil, cache: URL? = nil, keeps: Bool = false, tint: TintRendering = .off) async throws -> Run {
        let log = ReadLog()
        var configuration = BookPipelineCoordinator.Configuration(
            processingDPI: 300, outputDPI: 150, splitMode: .singlePage,
            enableDewarp: false, enableAutomaticFontScaleCalibration: false,
            enablePerspectiveRectification: false, enableDeskMasking: false,
            adjustments: try json.map { try AdjustmentsTests.adjustments($0) } ?? .empty,
            jobs: 4, cache: cache.map { PipelineCacheOptions(directory: $0, codeVersion: "test-1") }
        )
        configuration.keepsLightMarks = keeps
        configuration.tint = tint
        let output = try await BookPipelineCoordinator(configuration: configuration).processGrayscalePages(
            pages, writer: CountingWriter(log: log), accelerator: PortableComputeAccelerator(), ocrEngine: MarkReader(), existingManifest: nil
        )
        return Run(output: output, words: log.words)
    }

    static let around = Rect2I(x: mark.minX - 6, y: mark.minY - 6, width: mark.width + 12, height: mark.height + 12)

    @Test("A light mark at the same place of ten scans goes, from the page, its box and its text; a dark stroke through it stays")
    func removesTheMark() async throws {
        let pages = (0..<10).map { i -> GrayscaleBuffer in
            Self.page(Self.marked() + Self.strokeInk(on: i), dx: Self.shift(i))
        }
        let clean = try await Self.run((0..<10).map { Self.page(dx: Self.shift($0)) })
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
        let line = "Left out: a light mark that recurs at the foot of 10 scans (a watermark?). To keep it, give --keep-light-marks."
        let summary: String = ScanTailorCLI.formatReviewSummary(run.manifest) ?? ""
        #expect(summary.contains(line), "\(summary)")
        #expect(ScanTailorCLI.formatPageTable(run.manifest).contains(line))
        let stored = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONEncoder().encode(run.manifest))
        #expect(stored.leftOutMarks == marks)
        #expect(stored.pages[4].leftOutMarkBoxes == run.manifest.pages[4].leftOutMarkBoxes)
    }

    @Test("Grey printed squares that recur at the foot of every page are print, no light mark, when tints are drawn")
    func keepsRecurringTints() async throws {
        let squares = (0..<6).map { Rect2I(x: 480 + $0 * 38, y: 1400, width: 31, height: 31) }
        let pages = (0..<6).map { _ in Self.page(squares.map { ($0, UInt8(180)) }) }
        let run = try await Self.run(pages, tint: .solid)
        #expect(run.manifest.leftOutMarks == nil)
        for page in 1...6 {
            #expect(run.manifest.pages[page - 1].tints?.count == 6, "page \(page)")
            for square in squares { #expect(run.ink(page, square) >= 900, "page \(page)") }
        }
    }

    @Test("A mark whose letters differ in darkness goes whole when the most of it is light")
    func removesDarkerLetters() async throws {
        // Three of the ten letters at 0.30 of the paper, darker than the gate for a mark as a whole.
        let ink: [(Rect2I, UInt8)] = Self.letters.enumerated().map { ($0.element, $0.offset < 3 ? 70 : 150) }
        let run = try await Self.run((0..<10).map { i -> GrayscaleBuffer in
            Self.page(ink + Self.strokeInk(on: i), dx: Self.shift(i))
        })
        for page in 1...10 where page != 5 { #expect(run.ink(page, Self.around) == 0, "page \(page)") }
        #expect(run.ink(5, Self.stroke) >= Self.stroke.width * Self.stroke.height * 95 / 100)
    }

    @Test("A dark running foot at the same place stays, and so does a light mark on two scans of ten")
    func keepsPrintAndRareMarks() async throws {
        let foot = try await Self.run((0..<10).map { Self.page(Self.marked(30), dx: Self.shift($0)) })
        #expect(foot.manifest.leftOutMarks == nil)
        let rare = try await Self.run((0..<10).map { Self.page($0 < 2 ? Self.marked() : [], dx: Self.shift($0)) })
        #expect(rare.manifest.leftOutMarks == nil)
        for page in 1...10 { #expect(foot.ink(page, Self.around) > 3000, "page \(page)") }
        for page in 1...2 { #expect(rare.ink(page, Self.around) > 3000, "page \(page)") }
        #expect(ScanTailorCLI.formatLeftOutMarks(foot.manifest) == nil)
    }

    @Test("A book of 1-bit scans is untouched: a mark in it is as black as the print")
    func keepsEverythingInOneBitScans() async throws {
        let pages = (0..<10).map { i -> GrayscaleBuffer in
            var page = Self.page(Self.marked(), dx: Self.shift(i))
            for i in page.pixels.indices { page.pixels[i] = page.pixels[i] > 200 ? 255 : 0 }
            return page
        }
        let run = try await Self.run(pages)
        #expect(run.manifest.leftOutMarks == nil)
        for page in 1...10 { #expect(run.ink(page, Self.around) > 3000, "page \(page)") }
    }

    @Test("In a book printed pale a running foot as pale as the print stays")
    func keepsPalePrint() async throws {
        let run = try await Self.run((0..<10).map { Self.page(Self.marked(125), print: 120, dx: Self.shift($0)) })
        #expect(run.manifest.leftOutMarks == nil)
        for page in 1...10 { #expect(run.ink(page, Self.around) > 3000, "page \(page)") }
    }

    @Test("Print that stands at the place of the mark on a scan without it stays, light or not")
    func keepsOtherInkAtThePlace() async throws {
        // Page 5 has no mark but a short light word where the mark stands on the others.
        let word: [(Rect2I, UInt8)] = [(Rect2I(x: 860, y: 1424, width: 9, height: 20), 150), (Rect2I(x: 874, y: 1424, width: 9, height: 20), 150)]
        let run = try await Self.run((0..<10).map { Self.page($0 == 4 ? word : Self.marked(), dx: Self.shift($0)) })
        #expect(run.ink(5, Self.around) >= 300)
        #expect(run.manifest.leftOutMarks?.first?.scans == [1, 2, 3, 4, 6, 7, 8, 9, 10])
    }

    @Test("A light speck close to the mark stays whole, and the mark goes")
    func speckBesideTheMark() async throws {
        let speck = Rect2I(x: 900, y: 1455, width: 12, height: 14)
        let run = try await Self.run((0..<10).map { Self.page(Self.marked() + ($0 == 6 ? [(speck, UInt8(150))] : []), dx: Self.shift($0)) })
        #expect(run.manifest.leftOutMarks?.map(\.scans) == [Array(1...10)])
        #expect(run.ink(7, speck) == speck.width * speck.height)
        #expect(run.ink(7, Self.mark) == 0)
        #expect(run.manifest.keptLightMarks == nil)
    }

    /// A slanting pen stroke, 44 x 30 px, just above the end of the mark; with it, one page of ten.
    static let slant = (0..<11).map { Rect2I(x: 990 + $0 * 4, y: 1412 - $0 * 5 / 2, width: 5, height: 5) }
    static let slantBox = Rect2I(x: 990, y: 1387, width: 45, height: 30)

    @Test("A pen stroke at the place of the mark sets no box and no page size, and its page is listed; a figure there does")
    func strokeAtThePlace() async throws {
        let plain = try await Self.run((0..<10).map { Self.page(Self.marked(), dx: Self.shift($0)) })
        let stroke: [(Rect2I, UInt8)] = Self.slant.map { ($0, 20) }
        let run = try await Self.run((0..<10).map { Self.page(Self.marked() + ($0 == 6 ? stroke : []), dx: Self.shift($0)) })
        #expect(run.box(7) == plain.box(7))
        #expect(run.manifest.canonicalCanvasSizeAtProcessingDPI == plain.manifest.canonicalCanvasSizeAtProcessingDPI)
        #expect(run.manifest.pages[6].layoutPlan.destinationOrigin == plain.manifest.pages[6].layoutPlan.destinationOrigin)
        #expect(run.ink(7, Self.slantBox) > 100, "the stroke stays on the page")
        #expect(run.manifest.pages[6].strokesAtMarkBoxes?.count == 1)
        #expect(plain.manifest.pages.allSatisfy { $0.strokesAtMarkBoxes == nil })
        let findings = ScanTailorCLI.reviewFindings(run.manifest)
        let reasons: String = findings.first { $0.page == 7 }?.reasons.joined(separator: "; ") ?? ""
        #expect(reasons.contains("1 dark mark (0.1"), "\(reasons)")
        #expect(reasons.contains("at the place of the light mark left out: it does not count for the layout"), "\(reasons)")
        #expect(!reasons.contains("at a line end"), "\(reasons)")

        // A box set by hand on that page is the operator's: nothing outside it is drawn or listed.
        let byHand = try await Self.run(
            (0..<10).map { Self.page(Self.marked() + ($0 == 6 ? stroke : []), dx: Self.shift($0)) },
            json: #"{ "pages": { "s7": { "contentBox": { "rect": ["380px","300px","2040px","2600px"] } } } }"#)
        #expect(byHand.manifest.pages[6].strokesAtMarkBoxes == nil)
        #expect(byHand.manifest.pages[6].layoutPlan.hangingMarkBoxes == nil)

        // Two figures of the size of the type at the same place are print: the box holds them, as it did.
        var figures: [(Rect2I, UInt8)] = []
        for x in [980, 1004] {
            figures.append((Rect2I(x: x, y: 1385, width: 4, height: 28), 20))
            figures.append((Rect2I(x: x + 14, y: 1385, width: 4, height: 28), 20))
            figures.append((Rect2I(x: x, y: 1385, width: 18, height: 4), 20))
            figures.append((Rect2I(x: x, y: 1409, width: 18, height: 4), 20))
        }
        let number = try await Self.run((0..<10).map { Self.page(Self.marked() + ($0 == 6 ? figures : []), dx: Self.shift($0)) })
        let foot: Int = number.box(7)?.maxY ?? 0
        #expect(foot >= 1412)
        #expect(number.manifest.pages[6].strokesAtMarkBoxes == nil)
    }

    @Test("With --keep-light-marks the marks are drawn, set the box and are read, and nothing is said")
    func keepsTheMarksWhenTold() async throws {
        let stroke: [(Rect2I, UInt8)] = Self.slant.map { ($0, 20) }
        let pages = (0..<10).map { Self.page(Self.marked() + ($0 == 6 ? stroke : []), dx: Self.shift($0)) }
        let run = try await Self.run(pages, keeps: true)
        for page in 1...10 {
            #expect(run.ink(page, Self.around) > 3000, "page \(page)")
            let foot: Int = run.box(page)?.maxY ?? 0
            #expect(foot >= Self.mark.maxY - 1, "page \(page)")
        }
        #expect(run.words.allSatisfy { $0 > 0 }, "\(run.words)")
        #expect(run.manifest.leftOutMarks == nil)
        #expect(run.manifest.keepsLightMarks == true)
        #expect(run.manifest.pages.allSatisfy { $0.leftOutMarkBoxes == nil && $0.strokesAtMarkBoxes == nil })
        #expect(ScanTailorCLI.formatLeftOutMarks(run.manifest) == nil)
    }

    @Test("--keep-light-marks is a flag, a book option and a setting of the manifest")
    func keepLightMarksOption() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("keep-marks-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let plain = ["book.pdf", "-o", "out.pdf"], args = plain + ["--apply-manifest", url.path]
        #expect(try !ScanTailorCLI.parseProcessOptions(plain).keepsLightMarks)
        let given = try ScanTailorCLI.parseProcessOptions(["--keep-light-marks"] + plain)
        #expect(given.keepsLightMarks && given.outputPDFPath == "out.pdf")
        #expect(ScanTailorCLI.usageText.contains("--keep-light-marks"))
        func loaded(_ args: [String]) throws -> Bool {
            try ScanTailorCLI.loadAdjustments(into: ScanTailorCLI.parseProcessOptions(args), arguments: args).keepsLightMarks
        }
        try Data(#"{"version":1,"book":{"keep-light-marks":true}}"#.utf8).write(to: url)
        #expect(try loaded(args))
        try Data(#"{"version":1,"book":{}}"#.utf8).write(to: url)
        #expect(try !loaded(args))
        #expect(try loaded(args + ["--keep-light-marks"]))

        var manifest = BookProcessingManifest(
            processingDPI: 600, outputDPI: 300, canonicalCanvasSizeAtProcessingDPI: Size2I(width: 10, height: 10),
            versoCanonicalFrame: Rect2I(x: 0, y: 0, width: 1, height: 1), rectoCanonicalFrame: Rect2I(x: 0, y: 0, width: 1, height: 1),
            sourcePageSplits: [], pages: []
        )
        for (setting, expected) in [(true, true), (false, false), (nil, true)] as [(Bool?, Bool)] {
            // Without the setting the manifest is from before the rule: the pages of its book were drawn with the mark.
            manifest.keepsLightMarks = setting
            let data = try JSONEncoder().encode(manifest)
            #expect(try JSONDecoder().decode(BookProcessingManifest.self, from: data).keepsLightMarks == setting)
            try data.write(to: url)
            #expect(try loaded(args) == expected)
            #expect(try loaded(args + ["--keep-light-marks"]))
        }
    }

    @Test("The line on the marks left out names the switch, for one mark and for several")
    func theLineNamesTheSwitch() {
        var manifest = BookProcessingManifest(
            processingDPI: 600, outputDPI: 300, canonicalCanvasSizeAtProcessingDPI: Size2I(width: 10, height: 10),
            versoCanonicalFrame: Rect2I(x: 0, y: 0, width: 1, height: 1), rectoCanonicalFrame: Rect2I(x: 0, y: 0, width: 1, height: 1),
            sourcePageSplits: [], pages: []
        )
        let mark = LeftOutMark(edge: .foot, size: Size2I(width: 700, height: 150), darkness: 0.6, scans: Array(1...8))
        manifest.leftOutMarks = [mark]
        #expect(ScanTailorCLI.formatLeftOutMarks(manifest)
            == "Left out: a light mark that recurs at the foot of 8 scans (a watermark?). To keep it, give --keep-light-marks.")
        manifest.leftOutMarks = [mark, mark]
        #expect(ScanTailorCLI.formatLeftOutMarks(manifest)
            == "Left out: 2 light marks that recur at the foot of 8 scans (a watermark?). To keep them, give --keep-light-marks.")
    }

    @Test("What is one stroke of a pen, and what is not")
    func penStroke() {
        func bitmap(_ rects: [Rect2I]) -> BinaryBitmap {
            var page = BinaryBitmap(width: 400, height: 200, initialBlack: false)
            for r in rects { for y in r.minY..<r.maxY { for x in r.minX..<r.maxX { page.setPixel(x: x, y: y, isBlack: true) } } }
            return page
        }
        func stroke(_ rects: [Rect2I]) -> Bool {
            RecurringLightMarks.isPenStroke(rects.dropFirst().reduce(rects[0]) { $0.union($1) }, in: bitmap(rects), dpi: 600)
        }
        var slant: [Rect2I] = [], upright: [Rect2I] = [], a: [Rect2I] = []
        var m: [Rect2I] = [Rect2I(x: 20, y: 40, width: 8, height: 50), Rect2I(x: 76, y: 40, width: 8, height: 50)]
        for k in 0..<20 {
            slant.append(Rect2I(x: 20 + k * 4, y: 100 - k * 2, width: 8, height: 12))
            upright.append(Rect2I(x: 100 - k * 2, y: 20 + k * 4, width: 12, height: 8))
        }
        for k in 0..<14 {
            m.append(Rect2I(x: 28 + k * 2, y: 40 + k * 3, width: 6, height: 5))
            m.append(Rect2I(x: 74 - k * 2, y: 40 + k * 3, width: 6, height: 5))
        }
        for k in 0..<25 {
            a.append(Rect2I(x: 62 - k * 3 / 2, y: 40 + k * 2, width: 6, height: 2))
            a.append(Rect2I(x: 64 + k * 3 / 2, y: 40 + k * 2, width: 6, height: 2))
        }
        let dash = [Rect2I(x: 20, y: 60, width: 60, height: 26)], rule = [Rect2I(x: 20, y: 60, width: 300, height: 6)]
        let isSlant = stroke(slant), isUpright = stroke(upright), isDash = stroke(dash), isRule = stroke(rule)
        let isM = stroke(m), isA = stroke(a)
        #expect(isSlant)
        #expect(!isUpright, "upright, like a 1 or an l")
        #expect(!isDash)
        #expect(!isRule)
        #expect(!isM)
        #expect(!isA)
    }

    @Test("A rectangle of `erase` round a mark that goes by itself is no error, and the cache keeps the marks apart")
    func worksWithEraseAndCache() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("light-marks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let pages = (0..<6).map { Self.page(Self.marked(), dx: Self.shift($0)) }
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

import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend
@testable import ScanTailorCLI

private final class InkLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [[RecognizedTextObservation]] = []
    func add(_ text: [RecognizedTextObservation]) { lock.lock(); storage.append(text); lock.unlock() }
    var texts: [[RecognizedTextObservation]] { lock.lock(); defer { lock.unlock() }; return storage }
}

private struct TextWriter: PDFDocumentWriter, ~Copyable {
    let log: InkLog
    mutating func appendPage(
        bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]
    ) throws(PDFWriteError) { log.add(ocrLayer) }
    consuming func finalize() throws(PDFWriteError) {}
}

/// "Reads" the word STAMP wherever a solid black square of 16 px stands (no letter of the test pages holds one).
private struct StampReader: OCREngine {
    func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] {
        for y in stride(from: 0, to: bitmap.height - 16, by: 8) {
            for x in stride(from: 0, to: bitmap.width - 16, by: 8) where bitmap[x, y] {
                if bitmap.cropped(to: Rect2I(x: x, y: y, width: 16, height: 16)).countBlackPixels() == 256 {
                    return [RecognizedTextObservation(
                        text: "STAMP", confidence: 0.9, boundingBox: Rect2D(x: 0, y: 0, width: 0.1, height: 0.1))]
                }
            }
        }
        return []
    }
}

/// The `erase` key of the adjustments file. All pages are 2.0 x 2.5 in at 300 DPI; `px` in the file is 1/600 in, so
/// the rectangles below are twice the pixel coordinates.
@Suite("Adjustments: erase stamps and handwriting")
struct EraseAdjustmentTests {
    /// A stamp between two paragraphs of the text, one in the margin beside it, and one below its foot.
    static let between = Rect2I(x: 250, y: 296, width: 90, height: 40)
    static let beside = Rect2I(x: 530, y: 300, width: 40, height: 70)
    static let below = Rect2I(x: 300, y: 655, width: 170, height: 60)
    /// The three, each with 6 px of room, as the file writes them.
    static let entry = #""erase": [["488px","580px","692px","684px"], ["1048px","588px","1152px","752px"], ["588px","1298px","952px","1442px"]]"#
    static let rects = [
        Rect2I(x: 244, y: 290, width: 102, height: 52), Rect2I(x: 524, y: 294, width: 52, height: 82),
        Rect2I(x: 294, y: 649, width: 182, height: 72),
    ]

    /// 26 lines of type from y = 100 to 610, without the four at y = 280 to 350.
    static func page(stamps: [Rect2I] = [], text: Bool = true) -> GrayscaleBuffer {
        var gray = GrayscaleBuffer(width: 600, height: 750, dpi: 300, initialValue: 235)
        var ink = stamps
        if text {
            for i in 0..<26 where !(9...12).contains(i) {
                ink += RunningHeaderDetectionTests.lineRects(baseline: 110 + i * 20, x0: 100, x1: 500, core: 10)
            }
        }
        for r in ink {
            for y in r.minY..<r.maxY { for x in r.minX..<r.maxX { gray.pixels[y * gray.width + x] = 30 } }
        }
        return gray
    }

    /// Eight pages; the third carries the three stamps.
    static func book(third: GrayscaleBuffer = page(stamps: [between, beside, below])) -> [GrayscaleBuffer] {
        (0..<8).map { $0 == 2 ? third : page() }
    }

    static func pipeline(_ json: String? = nil, cache: URL? = nil) throws -> BookPipelineCoordinator {
        BookPipelineCoordinator(configuration: .init(
            processingDPI: 300, outputDPI: 150, splitMode: .automatic,
            enableDewarp: false, enableAutomaticFontScaleCalibration: false,
            enablePerspectiveRectification: false, enableDeskMasking: false,
            adjustments: try json.map { try AdjustmentsTests.adjustments($0) } ?? .empty,
            jobs: 4,
            cache: cache.map { PipelineCacheOptions(directory: $0, codeVersion: "test-1") }
        ))
    }

    struct Run {
        var output: BookPipelineCoordinator.PipelineOutput
        var texts: [[RecognizedTextObservation]]
        var manifest: BookProcessingManifest { output.manifest }
        func cleaned(_ page: Int) -> BinaryBitmap { output.cleanedBitmapsAtProcessingDPI[page - 1] }
        func box(_ page: Int) -> Rect2I? { manifest.pages[page - 1].layoutPlan.sourceContentBox }
        func finding(_ page: Int) -> ScanTailorCLI.PageReviewFinding? {
            ScanTailorCLI.reviewFindings(manifest).first { $0.page == page }
        }
    }

    static func run(
        _ json: String? = nil, pages: [GrayscaleBuffer] = book(), cache: URL? = nil, existing: BookProcessingManifest? = nil
    ) async throws -> Run {
        let log = InkLog()
        let output = try await pipeline(json, cache: cache).processGrayscalePages(
            pages, writer: TextWriter(log: log), accelerator: PortableComputeAccelerator(), ocrEngine: StampReader(), existingManifest: existing
        )
        return Run(output: output, texts: log.texts)
    }

    static func ink(_ bitmap: BinaryBitmap, in rect: Rect2I) -> Int { bitmap.cropped(to: rect).countBlackPixels() }

    static func near(_ a: Rect2I?, _ b: Rect2I?, _ tolerance: Int = 2) -> Bool {
        guard let a, let b else { return false }
        return abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.maxX - b.maxX) <= tolerance && abs(a.maxY - b.maxY) <= tolerance
    }

    // MARK: - The page

    @Test("Erased stamps are not drawn and not read; the box is the text's; the ink outside the rectangles is unchanged")
    func erasesStamps() async throws {
        let clean = try await Self.run(pages: Self.book(third: Self.page()))
        let stamped = try await Self.run()
        // The stamps do harm without the key: they are drawn, read, and make the box.
        #expect(Self.ink(stamped.cleaned(3), in: Self.below) > 0)
        #expect(!Self.near(stamped.box(3), clean.box(3)), "\(String(describing: stamped.box(3)))")
        #expect(stamped.texts[2].map(\.text) == ["STAMP"])

        let erased = try await Self.run("{ \"pages\": { \"s3\": { \(Self.entry) } } }")
        for rect in Self.rects { #expect(Self.ink(erased.cleaned(3), in: rect) == 0) }
        var expected = stamped.cleaned(3)
        for rect in Self.rects {
            for y in rect.minY..<rect.maxY { for x in rect.minX..<rect.maxX { expected[x, y] = false } }
        }
        #expect(erased.cleaned(3) == expected, "only the rectangles changed")
        #expect(Self.near(erased.box(3), clean.box(3)), "\(String(describing: erased.box(3))) against \(String(describing: clean.box(3)))")
        let plan = erased.manifest.pages[2].layoutPlan, cleanPlan = clean.manifest.pages[2].layoutPlan
        #expect(plan.tier == cleanPlan.tier)
        #expect(Self.near(plan.textBlockBox, cleanPlan.textBlockBox))
        #expect(plan.canvasSize == erased.manifest.canonicalCanvasSizeAtProcessingDPI && plan.ownCanvasReason == nil)
        #expect(erased.manifest.canonicalCanvasSizeAtProcessingDPI == clean.manifest.canonicalCanvasSizeAtProcessingDPI)
        #expect(!erased.texts.contains { !$0.isEmpty }, "no word is read from the stamps")

        // The other pages keep their cleaned bitmaps and boxes.
        for page in 1...8 where page != 3 {
            #expect(erased.cleaned(page) == stamped.cleaned(page) && erased.box(page) == stamped.box(page))
        }
    }

    @Test("The loss guard does not list ink the user erased")
    func lossGuard() async throws {
        let stamped = try await Self.run()
        let before = try #require(stamped.finding(3), "without the key the page is listed")
        #expect(before.lossKinds == ["outside"] && before.reasons.contains { $0.contains(" tall ") }, "\(before)")
        let erased = try await Self.run("{ \"pages\": { \"s3\": { \(Self.entry) } } }")
        #expect(erased.finding(3) == nil, "\(String(describing: erased.finding(3)))")
        let rejected = erased.manifest.pages[2].layoutPlan.rejectedClusters ?? []
        #expect(!rejected.contains { r in Self.rects.contains { $0.intersection(r.box) != nil } })
    }

    @Test("A page that holds only a stamp is laid out blank once the stamp is erased")
    func stampOnBlankPage() async throws {
        let pages = Self.book(third: Self.page(stamps: [Self.below], text: false))
        let stamped = try await Self.run(pages: pages)
        #expect(stamped.box(3) != nil)
        let erased = try await Self.run(#"{ "pages": { "3": { "erase": [["588px","1298px","952px","1442px"]] } } }"#, pages: pages)
        #expect(erased.manifest.pages.count == 8, "the page stays in the book")
        #expect(erased.box(3) == nil)
        #expect(erased.finding(3) == nil, "\(String(describing: erased.finding(3)))")
    }

    @Test("erase works with a hand-made box and with a nudge")
    func withContentBox() async throws {
        let rect = #""rect": ["190px","150px","1160px","1450px"]"#
        let boxed = try await Self.run("{ \"pages\": { \"s3\": { \"contentBox\": { \(rect) }, \(Self.entry) } } }")
        #expect(boxed.box(3) == Rect2I(x: 95, y: 75, width: 485, height: 650))
        for stamp in Self.rects { #expect(Self.ink(boxed.cleaned(3), in: stamp) == 0) }
        #expect(boxed.texts[2].isEmpty)
        #expect(boxed.manifest.adjustments?.applied.first?.fields == ["contentBox.rect", "erase (3 rectangles)"])

        let plain = try await Self.run("{ \"pages\": { \"s3\": { \(Self.entry) } } }")
        let nudged = try await Self.run("{ \"pages\": { \"s3\": { \"contentBox\": { \"nudge\": { \"top\": \"-20px\" } }, \(Self.entry) } } }")
        let box = try #require(plain.box(3))
        #expect(nudged.box(3) == Rect2I(x: box.minX, y: box.minY - 10, width: box.width, height: box.height + 10), "the nudge moves the text's box")
    }

    @Test("On a split half the rectangle is measured from the half's own corner")
    func splitHalf() async throws {
        let output = try await Self.run(
            "{ \"scans\": { \"s3\": { \"splitX\": \"50%\" } }, \"pages\": { \"s3R\": { \(Self.belowOnRightHalf) } } }",
            pages: Self.book(third: Self.spread()))
        #expect(output.manifest.pages[3].splitSide == .rightRecto)
        #expect(Self.ink(output.cleaned(4), in: Rect2I(x: 0, y: 630, width: 594, height: 120)) == 0, "the stamp is gone")
        #expect(Self.ink(output.cleaned(4), in: Rect2I(x: 0, y: 0, width: 594, height: 630)) > 0)
    }

    /// Two pages side by side, the stamp below the foot of the right one, which begins 6 px right of the cut.
    static func spread() -> GrayscaleBuffer {
        var spread = GrayscaleBuffer(width: 1200, height: 750, dpi: 300, initialValue: 235)
        for (x0, half) in [(0, page()), (600, page(stamps: [below]))] {
            for y in 0..<750 { for x in 0..<600 { spread.pixels[y * 1200 + x0 + x] = half.pixels[y * 600 + x] } }
        }
        return spread
    }
    /// ``below`` in the frame of the right half.
    static let belowOnRightHalf = #""erase": [["576px","1298px","940px","1442px"]]"#

    @Test("Under the name of a whole scan that was split, erase is applied to neither half, and the report says to name the half (review-a 1.2)")
    func wholeScanNameOnASplitScan() async throws {
        let pages = Self.book(third: Self.spread())
        let split = #""scans": { "s3": { "splitX": "50%" } }"#
        let plain = try await Self.run("{ \(split) }", pages: pages)
        // Over the type of both halves: applied, it would take print.
        let entry = #""erase": [["100px","200px","900px","600px"]]"#
        let output = try await Self.run("{ \(split), \"pages\": { \"s3\": { \(entry) } } }", pages: pages)
        #expect(output.cleaned(3) == plain.cleaned(3) && output.cleaned(4) == plain.cleaned(4))
        #expect(output.manifest.pages.allSatisfy { $0.manualOverride?.eraseRects == nil })
        let ignored = AdjustmentReport.Ignored(
            reference: "s3 erase", reason: "scan 3 was split into two pages, each with a frame of its own: name the half, s3L or s3R")
        #expect(output.manifest.adjustments?.applied == [.init(reference: "s3", fields: ["splitX"])])
        #expect(output.manifest.adjustments?.ignored == [ignored])

        // The other fields of the entry still go to both halves, and an entry that names the half is applied.
        let mixed = try await Self.run(
            "{ \(split), \"pages\": { \"s3\": { \"offset\": { \"y\": \"10px\" }, \(entry) }, \"s3R\": { \(Self.belowOnRightHalf) } } }", pages: pages)
        #expect(mixed.manifest.adjustments?.applied == [
            .init(reference: "s3", fields: ["splitX"]), .init(reference: "s3", fields: ["offset"]), .init(reference: "s3R", fields: ["erase (1 rectangle)"]),
        ])
        #expect(mixed.manifest.adjustments?.ignored == [ignored])
        #expect(mixed.manifest.pages[2].manualOverride?.destinationOffset != nil && mixed.manifest.pages[3].manualOverride?.destinationOffset != nil)
        #expect(mixed.cleaned(3) == plain.cleaned(3))
        #expect(Self.ink(mixed.cleaned(4), in: Rect2I(x: 0, y: 630, width: 594, height: 120)) == 0)
    }

    @Test("On a camera page resampled to the book's text size the rectangle is one of the resampled page, and the scale stays")
    func resampledCameraPage() async throws {
        let pages = [FlatCopyTests.spread(lighting: FlatCopyTests.lamp).image, FlatCopyTests.spread(lighting: FlatCopyTests.lamp, bodyLines: 31).image]
        func run(_ json: String?) async throws -> BookPipelineCoordinator.PipelineOutput {
            var configuration = FlatCopyTests.pipeline().configuration
            configuration.adjustments = try json.map { try AdjustmentsTests.adjustments($0) } ?? .empty
            return try await BookPipelineCoordinator(configuration: configuration).processGrayscalePages(
                pages, writer: TextWriter(log: InkLog()), accelerator: PortableComputeAccelerator())
        }
        let plain = try await run(nil)
        let index = try #require(plain.manifest.pages.firstIndex { $0.textBlockScale != nil && $0.splitSide == .rightRecto })
        let before = plain.cleanedBitmapsAtProcessingDPI[index]
        // The last 200 px of the text block, as a box measured on the page `inspect` and the overlay show.
        let box = try #require(plain.manifest.pages[index].layoutPlan.sourceContentBox)
        let rect = Rect2I(x: box.minX - 10, y: box.maxY - 200, width: box.width + 20, height: 210)
        #expect(Self.ink(before, in: rect) > 0)
        let name = plain.manifest.scanReference(of: plain.manifest.pages[index])
        let lengths = [rect.minX, rect.minY, rect.maxX, rect.maxY].map { "\"\($0 * 2)px\"" }.joined(separator: ",")
        let erased = try await run("{ \"pages\": { \"\(name)\": { \"erase\": [[\(lengths)]] } } }")
        let after = erased.cleanedBitmapsAtProcessingDPI[index]
        #expect(erased.manifest.pages[index].textBlockScale == plain.manifest.pages[index].textBlockScale)
        #expect(Self.ink(after, in: rect) == 0)
        // Outside the rectangle, but for the pixel or two its edge takes in the resampling, nothing changes.
        var a = before, b = after
        a.clear(rect.insetBy(dx: -3, dy: -3))
        b.clear(rect.insetBy(dx: -3, dy: -3))
        #expect(a == b)
        let newBox = try #require(erased.manifest.pages[index].layoutPlan.sourceContentBox)
        #expect(newBox.maxY <= rect.minY && newBox.minY == box.minY)
    }

    // MARK: - The report, the cache, the manifest

    @Test("The report counts the rectangles and names one without ink; a rectangle partly off the page is clipped")
    func report() async throws {
        let output = try await Self.run("""
        { "pages": { "s3": { "erase": [["1048px","588px","50in","752px"], ["1in","0.05in","1.2in","0.1in"], ["-1in","-1in","-0.5in","1in"]] } } }
        """)
        let report = try #require(output.manifest.adjustments)
        #expect(report.applied == [.init(reference: "s3", fields: ["erase (3 rectangles)"])])
        #expect(report.ignored.map(\.reference) == ["page 3 erase", "page 3 erase"])
        #expect(report.ignored.first?.reason.contains("no ink in rectangle 2") == true, "\(report.ignored)")
        #expect(report.ignored.last?.reason.contains("rectangle 3 lies off the page") == true, "\(report.ignored)")
        #expect(Self.ink(output.cleaned(3), in: Self.beside) == 0)
        #expect(Self.ink(output.cleaned(3), in: Self.below) > 0)
    }

    @Test("Changing or removing the entry takes effect although every scan comes from the cache")
    func cache() async throws {
        let dir = PipelineCacheTests.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let plain = try await Self.run(cache: dir)
        let first = try await Self.run(#"{ "pages": { "s3": { "erase": [["588px","1298px","952px","1442px"]] } } }"#, cache: dir)
        let second = try await Self.run(#"{ "pages": { "s3": { "erase": [["1048px","588px","1152px","752px"]] } } }"#, cache: dir)
        let removed = try await Self.run(cache: dir)
        for run in [first, second, removed] { #expect(run.manifest.run?.cache?.scansReused == 8) }
        #expect(Self.ink(first.cleaned(3), in: Self.below) == 0 && Self.ink(first.cleaned(3), in: Self.beside) > 0)
        #expect(Self.ink(second.cleaned(3), in: Self.below) > 0 && Self.ink(second.cleaned(3), in: Self.beside) == 0)
        #expect(removed.cleaned(3) == plain.cleaned(3) && removed.manifest.pages == plain.manifest.pages)
    }

    @Test("The more specific name wins; the manifest keeps the rectangles, and a run from it gives the same page")
    func precedenceAndManifest() async throws {
        let output = try await Self.run("""
        { "pages": { "3": { "erase": [["588px","1298px","952px","1442px"]] }, "s3": { "erase": [["1048px","588px","1152px","752px"]] } } }
        """)
        #expect(Self.ink(output.cleaned(3), in: Self.below) > 0 && Self.ink(output.cleaned(3), in: Self.beside) == 0)
        #expect(output.manifest.adjustments?.applied == [.init(reference: "s3", fields: ["erase (1 rectangle)"])])
        #expect(output.manifest.adjustments?.ignored == [.init(reference: "3 erase", reason: "replaced by the entry for s3")])
        let data = try JSONEncoder().encode(output.manifest)
        let decoded = try JSONDecoder().decode(BookProcessingManifest.self, from: data)
        #expect(decoded == output.manifest)
        #expect(ScanTailorCLI.pageRows(decoded)[2].overrides == ["erase"])
        let again = try await Self.run(existing: decoded)
        #expect(again.cleaned(3) == output.cleaned(3) && again.box(3) == output.box(3))
    }

    @Test("An erase replaced by a more specific entry is reported as not used; the entry's other fields, and one used on another page, as applied (review-a 1.7)")
    func replacedErase() async throws {
        func report(_ pages: String) async throws -> AdjustmentReport {
            try #require(try await Self.run("{ \"pages\": { \(pages) } }").manifest.adjustments)
        }
        let erase = #""erase": [["588px","1298px","952px","1442px"]]"#
        let mixed = try await report("\"3\": { \"offset\": { \"y\": \"1px\" }, \(erase) }, \"s3\": { \(Self.entry) }")
        #expect(mixed.applied == [.init(reference: "3", fields: ["offset"]), .init(reference: "s3", fields: ["erase (3 rectangles)"])])
        #expect(mixed.ignored == [.init(reference: "3 erase", reason: "replaced by the entry for s3")])
        // Scan 2 is dropped, so page 2 is scan 3: the entry for page 2 is used there.
        let moved = try await report("\"2\": { \(erase) }, \"s2\": { \"drop\": true, \"erase\": [[\"1in\",\"1in\",\"2in\",\"2in\"]] }")
        #expect(moved.applied.first == .init(reference: "2", fields: ["erase (1 rectangle)"]) && moved.ignored.isEmpty, "\(moved)")
        // Scan 2 is dropped, and scan 3 has rectangles of its own: the entry for page 2 is used nowhere.
        let nowhere = try await report("\"2\": { \(erase) }, \"s2\": { \"drop\": true }, \"s3\": { \(Self.entry) }")
        #expect(nowhere.applied.map(\.reference) == ["s2", "s3"], "\(nowhere)")
        #expect(nowhere.ignored == [.init(reference: "2 erase", reason: "replaced by the entry for s3")])
    }

    // MARK: - Rectangles stored in an earlier manifest

    /// A rectangle over the type of every page: applied to another page, it takes print.
    private static let overType = #""erase": [["100px","200px","900px","600px"]]"#
    private static func stored(by reason: String) -> String { "the rectangles stored in the manifest are those of \(reason)" }

    @Test("Stored rectangles are applied only to the scan they were stored for; when its page number went to another scan the report says so (review-a 1.1)")
    func storedForAnotherScan() async throws {
        let plain = try await Self.run()
        let first = try await Self.run("{ \"pages\": { \"s3\": { \(Self.overType) } } }")
        // The same file with scan 2 dropped, on the manifest of the first run: page 3 is now scan 4.
        let second = try await Self.run("{ \"pages\": { \"s2\": { \"drop\": true }, \"s3\": { \(Self.overType) } } }", existing: first.manifest)
        #expect(second.manifest.pages.map(\.sourcePageIndex) == [0, 2, 3, 4, 5, 6, 7])
        #expect(second.cleaned(2) == first.cleaned(3) && first.cleaned(3) != plain.cleaned(3))
        #expect(second.cleaned(3) == plain.cleaned(4), "the type of scan 4 stays")
        #expect(second.manifest.pages[2].manualOverride == nil)
        let report = try #require(second.manifest.adjustments)
        #expect(report.applied.map(\.reference) == ["s2", "s3"])
        #expect(report.ignored == [.init(reference: "page 3 erase", reason: Self.stored(by: "s3, and page 3 is now s4"))])
    }

    @Test("Without an adjustments file the stored rectangles stay with their page, and those of another scan are reported all the same")
    func storedWithoutFile() async throws {
        let first = try await Self.run("{ \"pages\": { \"s2\": { \"drop\": true }, \"s3\": { \(Self.overType) }, \"s8\": { \(Self.overType) } } }")
        let plain = try await Self.run()
        // The drop is not stored: scan 2 is back, and has the number of scan 3. Scan 8 was page 7, which is scan 7 now.
        let again = try await Self.run(existing: first.manifest)
        #expect(again.manifest.pages.count == 8)
        for page in 1...8 { #expect(again.cleaned(page) == plain.cleaned(page), "page \(page)") }
        let report = try #require(again.manifest.adjustments)
        #expect(report.applied.isEmpty)
        #expect(report.ignored == [
            .init(reference: "page 2 erase", reason: Self.stored(by: "s3, and page 2 is now s2")),
            .init(reference: "page 7 erase", reason: Self.stored(by: "s8, and page 7 is now s7")),
        ])
        #expect(ScanTailorCLI.formatAdjustmentReport(report).hasPrefix("Adjustments: 0 applied, 2 ignored\n  IGNORED  page 2 erase: the rectangles stored"))
    }

    @Test("Stored rectangles of one half are not applied to the other half, nor to the whole scan, nor to a page that is gone")
    func storedForAnotherHalf() async throws {
        let pages = Self.book(third: Self.spread())
        let split = #""scans": { "s3": { "splitX": "50%" } }"#
        let first = try await Self.run("{ \(split), \"pages\": { \"s3R\": { \(Self.overType) }, \"s8\": { \(Self.overType) } } }", pages: pages)
        #expect(first.manifest.pages.count == 9)
        let plain = try await Self.run("{ \(split) }", pages: pages)
        // Scan 1 dropped: page 4 was s3R and is s4; the ninth page is gone.
        let dropped = try await Self.run("{ \(split), \"pages\": { \"s1\": { \"drop\": true } } }", pages: pages, existing: first.manifest)
        #expect(dropped.cleaned(3) == plain.cleaned(4))
        #expect(dropped.manifest.adjustments?.ignored == [
            .init(reference: "page 4 erase", reason: Self.stored(by: "s3R, and page 4 is now s4")),
            .init(reference: "page 9 erase", reason: Self.stored(by: "s8, and there is no output page 9 (the book has 8 pages)")),
        ])
        // The same scan and the other half, and a scan that is no longer split.
        var swapped = first.manifest
        swapped.pages[2].manualOverride = swapped.pages[3].manualOverride
        swapped.pages[2].splitSide = .rightRecto
        swapped.pages[3].manualOverride = nil
        swapped.pages[8].manualOverride = nil
        let other = try await Self.run("{ \(split) }", pages: pages, existing: swapped)
        #expect(other.cleaned(3) == plain.cleaned(3) && other.cleaned(4) == plain.cleaned(4))
        #expect(other.manifest.adjustments?.ignored == [.init(reference: "page 3 erase", reason: Self.stored(by: "s3R, and page 3 is now s3L"))])
    }

    @Test("A page left out as blank or a cover is not kept by the rectangles of another scan; the other stored edits stay as they were")
    func storedEraseAlone() async throws {
        let pages = Array(Self.book().prefix(7)) + [Self.page(text: false)]
        let first = try await Self.run("{ \"pages\": { \"s7\": { \(Self.entry) }, \"s6\": { \"offset\": { \"y\": \"10px\" }, \(Self.entry) } } }", pages: pages)
        #expect(first.manifest.pages.count == 7, "the blank last scan is left out")
        // Scan 1 dropped: page 7, which has the rectangles of scan 7, would be the blank scan 8.
        let again = try await Self.run(#"{ "pages": { "s1": { "drop": true } } }"#, pages: pages, existing: first.manifest)
        #expect(again.manifest.pages.count == 6)
        #expect(again.manifest.prunedPages.map(\.sourcePageIndex) == [0, 7])
        #expect(again.manifest.pages[5].manualOverride == PageManualOverride(destinationOffset: Point2I(x: 0, y: 5)))
        #expect(again.manifest.adjustments?.ignored.map(\.reference) == ["page 6 erase", "page 7 erase"])
    }

    // MARK: - The pieces

    @Test("Clearing a rectangle whitens exactly its pixels, also across the 64-pixel words and past the edges", arguments: [
        Rect2I(x: 0, y: 0, width: 64, height: 2), Rect2I(x: 63, y: 1, width: 2, height: 1), Rect2I(x: 10, y: 3, width: 7, height: 4),
        Rect2I(x: 60, y: 2, width: 80, height: 3), Rect2I(x: 128, y: 0, width: 22, height: 9), Rect2I(x: -5, y: -5, width: 400, height: 6),
        Rect2I(x: 149, y: 8, width: 50, height: 50), Rect2I(x: 150, y: 0, width: 5, height: 5), Rect2I(x: -20, y: 2, width: 10, height: 3),
    ])
    func clearsRectangle(rect: Rect2I) {
        var bitmap = BinaryBitmap(width: 150, height: 9, initialBlack: true)
        bitmap.clear(rect)
        for y in 0..<9 { for x in 0..<150 { #expect(bitmap[x, y] == !rect.contains(x: x, y: y)) } }
    }

    @Test("On a resampled camera page the rectangle is mapped back so that it covers the ink seen on the resampled page")
    func resampledPage() {
        let scale = Size2D(width: 0.83, height: 1.17)
        var bitmap = BinaryBitmap(width: 400, height: 300, initialBlack: true)
        let seen = Rect2I(x: 101, y: 57, width: 64, height: 33)
        let source = TextBlockScaleNormalizer.unscaled(seen, by: scale)
        let back = TextBlockScaleNormalizer.scaled(source, by: scale, within: Size2I(width: 332, height: 351))
        #expect(back.minX <= seen.minX && back.minY <= seen.minY && back.maxX >= seen.maxX && back.maxY >= seen.maxY)
        #expect(Self.near(back, seen, 3), "\(back)")
        bitmap.clear(source)
        #expect(Self.ink(TextBlockScaleNormalizer.resample(bitmap, by: scale), in: seen.insetBy(dx: 1, dy: 1)) == 0)
    }

    // MARK: - Parsing

    @Test("erase parses beside the other keys; a file without it is unchanged")
    func parses() throws {
        let parsed = try AdjustmentsTests.adjustments(
            #"{ "pages": { "s12L": { "erase": [["1in","2cm","30mm","144pt"], ["-0.1in","0in","600px","1in"]] }, "45": { "skew": 1 } } }"#)
        #expect(parsed.pages[.scan(12, .left)]?.fieldNames == ["erase (2 rectangles)"])
        #expect(parsed.pages[.outputPage(45)]?.fieldNames == ["skew"])
    }

    @Test("Mistakes in erase are reported with their place", arguments: [
        (#"["1in","1in","2in","2in"]"#, "pages.s1.erase: must be a list of one or more rectangles"),
        ("[]", "pages.s1.erase: must be a list of one or more rectangles"),
        (#""1in""#, "pages.s1.erase: must be a list of one or more rectangles"),
        (#"[["1in","1in","2in","2in"], ["1in","1in","2in"]]"#, "pages.s1.erase[1]: must be four lengths"),
        (#"[["1in","1in",2,"2in"]]"#, "pages.s1.erase[0][2]: needs a unit"),
        (#"[["1in","1in","2","2in"]]"#, "pages.s1.erase[0][2]: \"2\" is not a length"),
        (#"[["2in","1in","2in","2in"]]"#, "pages.s1.erase[0]: right must be greater than left"),
        (#"[["1in","3in","2in","2in"]]"#, "pages.s1.erase[0]: right must be greater than left and bottom greater than top"),
    ])
    func mistakes(value: String, message: String) throws {
        let error = try #require(throws: AdjustmentsError.self) {
            try AdjustmentsTests.adjustments("{ \"pages\": { \"s1\": { \"erase\": \(value) } } }")
        }
        #expect(error.problems.count == 1 && error.problems[0].contains(message), "\(error.problems)")
    }

    @Test("An override stored before the key existed still decodes")
    func oldManifest() throws {
        let old = Data(#"{ "overrideContentBox": { "x": 1, "y": 2, "width": 3, "height": 4 }, "keep": true }"#.utf8)
        let decoded = try JSONDecoder().decode(PageManualOverride.self, from: old)
        #expect(decoded.overrideContentBox == Rect2I(x: 1, y: 2, width: 3, height: 4) && decoded.keep == true)
    }
}

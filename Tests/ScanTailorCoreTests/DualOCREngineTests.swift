import Foundation
import ScanTailorAppleBackend
import ScanTailorCLI
import ScanTailorContracts
import ScanTailorCore
import ScanTailorPipeline
import ScanTailorTesseractBackend
import Testing

@Suite("DualOCREngine & Multi-Engine CLI Dispatch Tests")
struct DualOCREngineTests {

    // MARK: - Mock Engine for Unit Testing

    struct MockOCREngine: OCREngine, Sendable {
        let resultsToReturn: [RecognizedTextObservation]
        let errorToThrow: OCRError?

        init(results: [RecognizedTextObservation] = [], error: OCRError? = nil) {
            self.resultsToReturn = results
            self.errorToThrow = error
        }

        func recognizeText(
            in bitmap: borrowing BinaryBitmap,
            dpi: Int,
            languages: [String]
        ) async throws(OCRError) -> [RecognizedTextObservation] {
            if let errorToThrow {
                throw errorToThrow
            }
            return resultsToReturn
        }
    }

    // MARK: - Synthesis & Merging Tests

    @Test("DualOCREngine prioritizes classical Greek script over Latin misrecognition")
    func testDualOCREngineGreekScriptPriority() async throws {
        // Line 1: Primary misreads Greek as ASCII "‘avdpwv" with 0.88 confidence
        // Secondary correctly outputs Greek "ἄνδρα μοι ἔννεπε" with 0.82 confidence
        let primaryObs = [
            RecognizedTextObservation(
                text: "‘avdpwv",
                confidence: 0.88,
                boundingBox: Rect2D(x: 0.10, y: 0.20, width: 0.50, height: 0.04)
            )
        ]
        let secondaryObs = [
            RecognizedTextObservation(
                text: "ἄνδρα μοι ἔννεπε",
                confidence: 0.82,
                boundingBox: Rect2D(x: 0.10, y: 0.20, width: 0.52, height: 0.04)
            )
        ]

        let engine = DualOCREngine(
            primary: MockOCREngine(results: primaryObs),
            secondary: MockOCREngine(results: secondaryObs),
            strategy: .mergeAndDeduplicate
        )

        let dummyBitmap = BinaryBitmap(width: 100, height: 100, initialBlack: true)
        let merged = try await engine.recognizeText(in: dummyBitmap, dpi: 300, languages: ["grc", "en-US"])

        #expect(merged.count == 1)
        #expect(merged[0].text == "ἄνδρα μοι ἔννεπε")
    }

    @Test("DualOCREngine selects candidate with significantly higher confidence when neither has classical script")
    func testDualOCREngineConfidencePriority() async throws {
        // Line 1: Primary has 0.95 confidence, secondary has 0.65 confidence
        let primaryObs = [
            RecognizedTextObservation(
                text: "Introduction and Historical Context",
                confidence: 0.95,
                boundingBox: Rect2D(x: 0.15, y: 0.10, width: 0.70, height: 0.03)
            )
        ]
        let secondaryObs = [
            RecognizedTextObservation(
                text: "Introdvction and Hlstorlcal Context",
                confidence: 0.65,
                boundingBox: Rect2D(x: 0.15, y: 0.10, width: 0.71, height: 0.03)
            )
        ]

        let engine = DualOCREngine(
            primary: MockOCREngine(results: primaryObs),
            secondary: MockOCREngine(results: secondaryObs)
        )

        let dummyBitmap = BinaryBitmap(width: 100, height: 100, initialBlack: true)
        let merged = try await engine.recognizeText(in: dummyBitmap, dpi: 300, languages: ["en-US"])

        #expect(merged.count == 1)
        #expect(merged[0].text == "Introduction and Historical Context")
        #expect(merged[0].confidence == 0.95)
    }

    @Test("DualOCREngine retains non-overlapping text lines detected by either engine")
    func testDualOCREngineNonOverlappingRetention() async throws {
        // Primary detects header at top (y=0.05)
        let primaryObs = [
            RecognizedTextObservation(
                text: "CHAPTER III: THE ONTOLOGICAL PROOF",
                confidence: 0.96,
                boundingBox: Rect2D(x: 0.20, y: 0.05, width: 0.60, height: 0.03)
            )
        ]
        // Secondary detects marginal gloss at bottom right (y=0.85)
        let secondaryObs = [
            RecognizedTextObservation(
                text: "cf. Thomas Aquinas, ST I, q. 2, a. 3",
                confidence: 0.89,
                boundingBox: Rect2D(x: 0.15, y: 0.85, width: 0.50, height: 0.03)
            )
        ]

        let engine = DualOCREngine(
            primary: MockOCREngine(results: primaryObs),
            secondary: MockOCREngine(results: secondaryObs)
        )

        let dummyBitmap = BinaryBitmap(width: 100, height: 100, initialBlack: true)
        let merged = try await engine.recognizeText(in: dummyBitmap, dpi: 300, languages: ["lat", "en-US"])

        #expect(merged.count == 2)
        // Verified sorted in reading order: header first, marginal gloss second
        #expect(merged[0].text == "CHAPTER III: THE ONTOLOGICAL PROOF")
        #expect(merged[1].text == "cf. Thomas Aquinas, ST I, q. 2, a. 3")
    }

    @Test("DualOCREngine correctly sorts multi-column observations in standard reading order")
    func testDualOCREngineReadingOrderSorting() {
        let obs = [
            RecognizedTextObservation(text: "Bottom line", confidence: 0.9, boundingBox: Rect2D(x: 0.1, y: 0.80, width: 0.8, height: 0.04)),
            RecognizedTextObservation(text: "Line 1 Right", confidence: 0.9, boundingBox: Rect2D(x: 0.55, y: 0.10, width: 0.35, height: 0.04)),
            RecognizedTextObservation(text: "Line 1 Left", confidence: 0.9, boundingBox: Rect2D(x: 0.10, y: 0.10, width: 0.35, height: 0.04)),
            RecognizedTextObservation(text: "Middle line", confidence: 0.9, boundingBox: Rect2D(x: 0.10, y: 0.40, width: 0.8, height: 0.04)),
        ]

        let sorted = DualOCREngine.sortReadingOrder(obs)
        #expect(sorted.map(\.text) == [
            "Line 1 Left",
            "Line 1 Right",
            "Middle line",
            "Bottom line"
        ])
    }

    // MARK: - No line is written twice

    private func line(_ text: String, _ x: Double, _ y: Double, _ width: Double, confidence: Float = 0.9) -> RecognizedTextObservation {
        RecognizedTextObservation(text: text, confidence: confidence, boundingBox: Rect2D(x: x, y: y, width: width, height: 0.02))
    }

    @Test("A line that one engine read whole and the other in pieces is kept once", arguments: [2, 3])
    func wholeLineAgainstPieces(pieces: Int) {
        // The first engine cut a line of the apparatus into pieces; the second read it whole, and its longer text wins.
        let words = ["6 studiosis RT", "a studiosis AL 7 vel", "illis Rp 7-8 virtuti enim"]
        let width = 0.8 / Double(pieces)
        let primary = (0 ..< pieces).map { line(words[$0], 0.1 + Double($0) * width, 0.7, width - 0.01) }
        let whole = "6 studiosis RT (lin. 21, 24-25) : a studiosis AL 7 vel ALRt : illis Rp 7-8 virtuti enim"
        let merged = DualOCREngine.mergeObservations(primary: primary, secondary: [line(whole, 0.1, 0.7, 0.8)])
        #expect(merged.map(\.text) == [whole])
    }

    @Test("A line read across the gutter by one engine and as two lines by the other is kept once")
    func lineAcrossTheGutter() {
        let across = line("dicenda sunt de anima probat praemissam divisionem", 0.1, 0.3, 0.8, confidence: 0.95)
        let left = line("dicenda sunt de anirna", 0.1, 0.3, 0.38, confidence: 0.7)
        let right = line("probat praernissam divisionem", 0.52, 0.3, 0.38, confidence: 0.7)
        let merged = DualOCREngine.mergeObservations(primary: [across], secondary: [left, right])
        #expect(merged.map(\.text) == [across.text])

        // When the two lines win, both are kept and the line across is not.
        let greekLeft = line("ἄνδρα μοι ἔννεπε", 0.1, 0.3, 0.38)
        let greekRight = line("μοῦσα πολύτροπον", 0.52, 0.3, 0.38)
        let latin = line("avdpa pou evvene uovoa nodvtponov", 0.1, 0.3, 0.8)
        let second = DualOCREngine.mergeObservations(primary: [latin], secondary: [greekLeft, greekRight])
        #expect(second.map(\.text) == [greekLeft.text, greekRight.text])
    }

    @Test("A number in the margin does not turn into a second copy of the line beside it")
    func marginNumberBesideALine() {
        // Only the first engine read the number; on the same row, to its right, both read the line.
        let number = line("105", 0.05, 0.4, 0.04)
        let text = line("nem habens eodem modo quo supra", 0.15, 0.4, 0.6)
        let longer = line("nem habens eodem modo quo supra divisimus partes", 0.15, 0.4, 0.75)
        let merged = DualOCREngine.mergeObservations(primary: [number, text], secondary: [longer])
        #expect(merged.map(\.text) == ["105", longer.text])
    }

    @Test("A piece that the winning line does not cover is kept")
    func pieceBeyondTheWinningLine() {
        // The reference in the margin touches the line's box by a little; the second engine's line does not hold it.
        let reference = line("1124 a 4 Maxime", 0.05, 0.2, 0.25)
        let text = line("quidem igitur circa", 0.31, 0.2, 0.3)
        let longer = line("quidem igitur circa honores et inhonorationes magnanimus", 0.26, 0.2, 0.65)
        let merged = DualOCREngine.mergeObservations(primary: [reference, text], secondary: [longer])
        #expect(merged.map(\.text) == [reference.text, longer.text])
    }

    @Test("The two ends of an index line, with dots between, stand for the whole line the other engine read")
    func endsOfALineWithLeaders() {
        // The first engine read the reference and the place; the second read the whole line, the dots as letters.
        let reference = line("1094 b 27", 0.10, 0.5, 0.12, confidence: 0.95)
        let place = line("201*", 0.78, 0.5, 0.06, confidence: 0.95)
        let whole = line("1094 b 27 . we n n n n n 201*", 0.10, 0.5, 0.74, confidence: 0.55)
        let merged = DualOCREngine.mergeObservations(primary: [reference, place], secondary: [whole])
        #expect(merged.map(\.text) == ["1094 b 27", "201*"])
    }

    @Test("Where one engine read the left end of a line and the other the whole line, the whole line stands alone")
    func leftEndAgainstTheWholeLine() {
        let leftEnd = line("1094 b 23-25", 0.10, 0.5, 0.14, confidence: 0.95)
        let whole = line("1094 b 23-25 . . ew tw th 5*", 0.10, 0.5, 0.74, confidence: 0.55)
        let merged = DualOCREngine.mergeObservations(primary: [leftEnd], secondary: [whole])
        #expect(merged.map(\.text) == [whole.text])
    }

    @Test("Lines of different rows are not taken for one line")
    func rowsStayApart() {
        let primary = [line("prima linea textus", 0.1, 0.10, 0.6), line("secunda linea textus", 0.1, 0.13, 0.6)]
        let secondary = [line("prima linea textus hic", 0.1, 0.10, 0.62, confidence: 0.6), line("secunda linea textus hic et nunc", 0.1, 0.13, 0.7)]
        let merged = DualOCREngine.mergeObservations(primary: primary, secondary: secondary)
        #expect(merged.map(\.text) == ["prima linea textus", "secunda linea textus hic et nunc"])
    }

    @Test("DualOCREngine gracefully falls back when one engine fails")
    func testDualOCREngineErrorResilience() async throws {
        let goodObs = [
            RecognizedTextObservation(text: "Surviving text", confidence: 0.90, boundingBox: Rect2D(x: 0.1, y: 0.1, width: 0.5, height: 0.05))
        ]

        // 1. Primary throws, secondary succeeds
        let primaryFailsEngine = DualOCREngine(
            primary: MockOCREngine(error: .recognitionFailed(reason: "Vision unsupported language")),
            secondary: MockOCREngine(results: goodObs)
        )
        let dummy = BinaryBitmap(width: 50, height: 50, initialBlack: true)
        let res1 = try await primaryFailsEngine.recognizeText(in: dummy, dpi: 300, languages: ["grc"])
        #expect(res1.count == 1)
        #expect(res1[0].text == "Surviving text")

        // 2. Secondary throws, primary succeeds
        let secondaryFailsEngine = DualOCREngine(
            primary: MockOCREngine(results: goodObs),
            secondary: MockOCREngine(error: .engineUnavailable(reason: "Language nonexistent not found"))
        )
        let res2 = try await secondaryFailsEngine.recognizeText(in: dummy, dpi: 300, languages: ["en-US"])
        #expect(res2.count == 1)
        #expect(res2[0].text == "Surviving text")

        // 3. Both throw -> rethrows
        let bothFailEngine = DualOCREngine(
            primary: MockOCREngine(error: .cancelled),
            secondary: MockOCREngine(error: .cancelled)
        )
        await #expect(throws: OCRError.self) {
            _ = try await bothFailEngine.recognizeText(in: dummy, dpi: 300, languages: ["en-US"])
        }
    }

    @Test("Language filtering and classical script detection logic")
    func testLanguageFilteringAndScriptDetection() {
        // filterAppleVisionLanguages: strips classical codes, retains standard BCP-47
        let inputLangs = ["en-US", "grc", "deu_frak", "fr-FR", "lat", "frk"]
        let filtered = DualOCREngine.filterAppleVisionLanguages(inputLangs)
        #expect(filtered == ["en-US", "fr-FR"])

        // All classical codes -> empty array (which lets Vision run default system language)
        #expect(DualOCREngine.filterAppleVisionLanguages(["grc", "lat"]).isEmpty)

        // containsClassicalScript:
        // Polytonic Greek
        #expect(DualOCREngine.containsClassicalScript("Ἀριστοτέλης"))
        #expect(DualOCREngine.containsClassicalScript("λόγος"))
        // Fraktur long s
        #expect(DualOCREngine.containsClassicalScript("Waſſer"))
        // Plain Latin English
        #expect(!DualOCREngine.containsClassicalScript("ScanTailor Reborn Pure Swift 6"))
    }

    // MARK: - CLI Options & Engine Dispatch Tests

    @Test("CLI option parser handles OCR engine selection, languages, and tessdata directory")
    func testCLIParsingOCROptions() throws {
        // 1. Explicit Tesseract with grc+lat
        let args1 = [
            "process", "in.pdf", "-o", "out.pdf",
            "--ocr-engine", "tesseract",
            "--ocr-languages", "grc+lat",
            "--tessdata-dir", "/opt/homebrew/share/tessdata"
        ]
        let opts1 = try ScanTailorCLI.parseProcessOptions(Array(args1.dropFirst()))
        #expect(opts1.ocrEngineType == .tesseract)
        #expect(opts1.ocrLanguages == ["grc", "lat"])
        #expect(opts1.tessdataDir == "/opt/homebrew/share/tessdata")

        // 2. Dual engine with comma-separated languages
        let args2 = [
            "process", "in.pdf", "-o", "out.pdf",
            "--engine", "dual",
            "--languages", "en-US,de-DE"
        ]
        let opts2 = try ScanTailorCLI.parseProcessOptions(Array(args2.dropFirst()))
        #expect(opts2.ocrEngineType == .dual)
        #expect(opts2.ocrLanguages == ["en-US", "de-DE"])

        // 3. Apple engine alias
        let args3 = [
            "process", "in.pdf", "-o", "out.pdf",
            "--ocr-engine", "apple"
        ]
        let opts3 = try ScanTailorCLI.parseProcessOptions(Array(args3.dropFirst()))
        #expect(opts3.ocrEngineType == .apple)

        // 4. Invalid OCR engine throws error
        #expect(throws: ScanTailorCLI.CLIError.self) {
            _ = try ScanTailorCLI.parseProcessOptions(["in.pdf", "-o", "out.pdf", "--ocr-engine", "unknownEngine"])
        }
    }

    @Test("Automatic OCR engine resolution selects Dual for classical languages and Tesseract for portable backend")
    func testAutoOCREngineResolution() {
        var opts = ScanTailorCLI.ProcessOptions(inputPDFPath: "in.pdf", outputPDFPath: "out.pdf")

        // 1. Default (en-US, no explicit engine) -> .apple
        opts.ocrLanguages = ["en-US"]
        #expect(ScanTailorCLI.resolveOCREngineType(options: opts) == .apple)

        // 2. Classical Greek -> auto-resolves to .dual
        opts.ocrLanguages = ["grc", "en-US"]
        #expect(ScanTailorCLI.resolveOCREngineType(options: opts) == .dual)

        // 3. German Fraktur -> auto-resolves to .dual
        opts.ocrLanguages = ["deu_frak"]
        #expect(ScanTailorCLI.resolveOCREngineType(options: opts) == .dual)

        // 4. Portable backend requested -> auto-resolves to .tesseract
        opts.usePortableBackend = true
        opts.ocrLanguages = ["en-US"]
        #expect(ScanTailorCLI.resolveOCREngineType(options: opts) == .tesseract)

        // 5. Explicit override takes precedence over heuristics
        opts.ocrEngineType = .apple
        #expect(ScanTailorCLI.resolveOCREngineType(options: opts) == .apple)
    }

    @Test("makeOCREngine factory respects --no-ocr and returns correct engine instance")
    func testMakeOCREngineFactory() {
        var opts = ScanTailorCLI.ProcessOptions(inputPDFPath: "in.pdf", outputPDFPath: "out.pdf")

        // Disabled OCR returns nil
        opts.enableOCR = false
        #expect(ScanTailorCLI.makeOCREngine(options: opts) == nil)

        // Enabled OCR returns an engine
        opts.enableOCR = true
        opts.ocrEngineType = .tesseract
        let engine = ScanTailorCLI.makeOCREngine(options: opts)
        #expect(engine != nil)
    }

    /// Folders of language data: `data` has English (the installed file), `broken` an English file that is empty.
    private static func withDataFolders(_ body: (_ data: String, _ broken: String, _ empty: String) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ocr-fill-\(UUID().uuidString)")
        let paths = ["data", "broken", "empty"].map { folder.appendingPathComponent($0).path }
        for path in paths { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: folder) }
        let installed = try #require(TesseractOCREngine.resolveTessdataPath())
        try FileManager.default.createSymbolicLink(atPath: paths[0] + "/eng.traineddata", withDestinationPath: installed + "/eng.traineddata")
        try Data().write(to: URL(fileURLWithPath: paths[1] + "/eng.traineddata"))
        try body(paths[0], paths[1], paths[2])
    }

    private static func ocr(_ flags: [String]) throws -> (engine: (any OCREngine)?, note: String?) {
        ScanTailorCLI.makeOCR(options: try ScanTailorCLI.parseProcessOptions(["in.pdf", "-o", "out.pdf"] + flags))
    }

    private static let hasEnglish = TesseractOCREngine().usableLanguages(["en-US"]).missing.isEmpty

    @Test("The apple engine is filled by Tesseract by default; --no-ocr-fill, another engine or missing data leaves it out", .enabled(if: hasEnglish))
    func testOCRFillFlag() throws {
        try Self.withDataFolders { (data, _, empty) throws in
            func engine(_ flags: [String]) throws -> String? { try Self.ocr(flags).engine.map { String(describing: type(of: $0)) } }
            #expect(try engine(["--tessdata-dir", data]) == "GapFillingOCREngine")
            #expect(try engine(["--tessdata-dir", data, "--ocr-engine", "apple"]) == "GapFillingOCREngine")
            #expect(try engine(["--tessdata-dir", empty]) == "AppleVisionOCREngine")
            #expect(try engine(["--tessdata-dir", data, "--no-ocr-fill"]) == "AppleVisionOCREngine")
            #expect(try engine(["--tessdata-dir", data, "--no-ocr-fill", "--no-ocr"]) == nil)
            #expect(try engine(["--tessdata-dir", data, "--ocr-engine", "tesseract"]) == "TesseractOCREngine")
            #expect(try engine(["--tessdata-dir", data, "--ocr-engine", "dual"]) == "DualOCREngine")
        }
    }

    @Test("The fill reads with the languages that load; the note names the others, and nothing else brings a note", .enabled(if: hasEnglish))
    func testOCRFillLanguages() throws {
        try Self.withDataFolders { (data, broken, empty) throws in
            #expect(try Self.ocr(["--tessdata-dir", data]).note == nil)
            #expect(try Self.ocr(["--tessdata-dir", empty, "--no-ocr-fill"]).note == nil)
            #expect(try Self.ocr(["--tessdata-dir", empty, "--ocr-engine", "tesseract"]).note == nil)
            #expect(try Self.ocr(["--tessdata-dir", empty, "--no-ocr"]).note == nil)

            let one = try Self.ocr(["--tessdata-dir", data, "--ocr-languages", "pt-BR,en-US"])
            #expect((one.engine as? GapFillingOCREngine)?.fillerLanguages == ["eng"])
            #expect(one.note?.contains("por.traineddata") == true)
            #expect(one.note?.contains("eng.traineddata") == false)

            // A file that is there but does not load is no data.
            let unloadable = try Self.ocr(["--tessdata-dir", broken])
            #expect(unloadable.engine is AppleVisionOCREngine)
            #expect(unloadable.note?.contains("eng.traineddata") == true)
        }
    }
}

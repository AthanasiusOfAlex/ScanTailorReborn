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

    private func line(
        _ text: String, _ x: Double, _ y: Double, _ width: Double, height: Double = 0.02, confidence: Float = 0.9
    ) -> RecognizedTextObservation {
        RecognizedTextObservation(text: text, confidence: confidence, boundingBox: Rect2D(x: x, y: y, width: width, height: height))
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

    @Test("Where one engine read the left end of a line and the other the whole line as surely, the whole line stands alone")
    func leftEndAgainstTheWholeLine() {
        let leftEnd = line("1094 b 23-25", 0.10, 0.5, 0.14, confidence: 0.9)
        let whole = line("1094 b 23-25 . . ew tw th 5*", 0.10, 0.5, 0.74, confidence: 0.8)
        let merged = DualOCREngine.mergeObservations(primary: [leftEnd], secondary: [whole])
        #expect(merged.map(\.text) == [whole.text])
    }

    // MARK: - No sure line gives way to an unsure one, and none is lost (the cases of the third review)

    @Test("A sure line does not give way to a longer line that is much less sure")
    func sureLineAgainstALongUnsureOne() {
        // vasquez.1614 p2: Tesseract ran on across the gutter into dirt, at a confidence of 0.28.
        let sure = line("imputabitur: frustra igitur distinguitur voluntarium", 0.10, 0.2, 0.38, confidence: 1.0)
        let dirt = line("imputebitur:frattraigitusdifiuguiturvolunsarium Z2 o6 lot]08590 m5 06 0 ves 0 $4", 0.10, 0.2, 0.85, confidence: 0.28)
        #expect(DualOCREngine.mergeObservations(primary: [sure], secondary: [dirt]).map(\.text) == [sure.text])

        // Less sure, but print: both stay, so that the words the longer line adds are not lost.
        let longer = line("quidem igitur circa honores et inhonorationes magnanimus est", 0.1, 0.3, 0.8, confidence: 0.8)
        let left = line("quidem igitur circa honores et", 0.1, 0.3, 0.45, confidence: 1.0)
        #expect(Set(DualOCREngine.mergeObservations(primary: [left], secondary: [longer]).map(\.text)) == [left.text, longer.text])
        #expect(Set(DualOCREngine.mergeObservations(primary: [longer], secondary: [left]).map(\.text)) == [left.text, longer.text])
    }

    @Test("Two lines that overlap by part of their width both stay")
    func staggeredLines() {
        let first = line("alpha beta gamma delta", 0.10, 0.3, 0.50, confidence: 1.0)
        let second = line("gamma delta epsilon zeta eta", 0.35, 0.3, 0.55, confidence: 0.8)
        #expect(DualOCREngine.mergeObservations(primary: [first], secondary: [second]).map(\.text) == [first.text, second.text])
    }

    @Test("The two ends of a line do not stand for the words between them")
    func endsDoNotCoverWords() {
        let whole = line("Abraham genuit Isaac autem genuit Jacob filium suum", 0.1, 0.3, 0.8, confidence: 0.5)
        let ends = [line("Abraham", 0.1, 0.3, 0.1, confidence: 0.95), line("suum", 0.82, 0.3, 0.08, confidence: 0.95)]
        let merged = DualOCREngine.mergeObservations(primary: [whole], secondary: ends)
        #expect(merged.contains(whole))

        // A cell of a table that one engine alone read, between two cells of the other.
        let cells = [line("cell A", 0.1, 0.3, 0.2, confidence: 0.5), line("MIDDLE 4711", 0.35, 0.3, 0.15, confidence: 0.5),
                     line("cell C", 0.7, 0.3, 0.2, confidence: 0.5)]
        let others = [line("cell A ...", 0.1, 0.3, 0.27, confidence: 0.95), line("... cell C", 0.48, 0.3, 0.42, confidence: 0.95)]
        #expect(DualOCREngine.mergeObservations(primary: cells, secondary: others).map(\.text) == ["cell A ...", "MIDDLE 4711", "... cell C"])
    }

    @Test("A line that one engine alone read is kept under a tall box of the other", arguments: [Float(0.95), 0.84])
    func lineUnderATallBox(confidence: Float) {
        // The first engine's box of line 1 is tall by its drop cap, and it left out line 2.
        let primary = [line("Quidem igitur prima linea capituli", 0.1, 0.30, 0.8, height: 0.035, confidence: 1),
                       line("tertia linea textus et cetera", 0.1, 0.34, 0.8, height: 0.015, confidence: 1)]
        let secondary = [line("uidem igitur prima linea capituli", 0.15, 0.30, 0.75, height: 0.015, confidence: confidence),
                         line("secunda linea quam solus alter legit", 0.15, 0.32, 0.75, height: 0.015, confidence: confidence),
                         line("tertia linea textus et cetera", 0.1, 0.34, 0.8, height: 0.015, confidence: confidence)]
        let merged = DualOCREngine.mergeObservations(primary: primary, secondary: secondary).map(\.text)
        #expect(merged.contains("secunda linea quam solus alter legit"))
        #expect(merged.filter { $0.hasSuffix("prima linea capituli") }.count == 1)
        #expect(merged.filter { $0 == "tertia linea textus et cetera" }.count == 1)
    }

    @Test("On slanted rows whose boxes overlap, the line between two lines is kept")
    func lineBetweenOverlappingRows() {
        let primary = [line("one", 0.1, 0.300, 0.8, height: 0.03, confidence: 1), line("three", 0.1, 0.334, 0.8, height: 0.03, confidence: 1)]
        let secondary = [line("one", 0.1, 0.300, 0.8, height: 0.03, confidence: 0.8), line("two only here", 0.1, 0.317, 0.8, height: 0.03, confidence: 0.8),
                         line("three", 0.1, 0.334, 0.8, height: 0.03, confidence: 0.8)]
        #expect(DualOCREngine.mergeObservations(primary: primary, secondary: secondary).map(\.text) == ["one", "two only here", "three"])
    }

    @Test("A rule read as a stroke, or a line read without any confidence, decides nothing")
    func junkDecidesNothing() {
        let rows = (0 ..< 8).map { 0.1 + 0.03 * Double($0) }
        let primary = rows.enumerated().map { line("vision row \($0.offset) fine text here", 0.1, $0.element, 0.8, height: 0.015, confidence: 1) }
        var secondary = rows.enumerated().filter { $0.offset != 5 }
            .map { line("tess row \($0.offset) f1ne tcxt hcre", 0.1, $0.element, 0.8, height: 0.015, confidence: 0.7) }
        secondary[2] = line("ἄνδρα μοι", 0.1, rows[2], 0.8, height: 0.015, confidence: 0.4)
        // A rule at each edge of the page, read as a stroke over all the rows.
        secondary.append(line("|", 0.095, 0.08, 0.02, height: 0.3, confidence: 0.3))
        secondary.append(line("|", 0.89, 0.08, 0.02, height: 0.3, confidence: 0.3))
        var expected = primary.map(\.text)
        expected[2] = "ἄνδρα μοι"
        #expect(DualOCREngine.mergeObservations(primary: primary, secondary: secondary).map(\.text) == expected)

        // A line of the second engine without any confidence is not print.
        let sure = line("do non est peccatum, est autem gratia", 0.5, 0.53, 0.4, height: 0.016, confidence: 0.5)
        let nothing = line("fao nonril pesca ciL aurem puiaria malitiatm tuens", 0.5, 0.50, 0.45, height: 0.041, confidence: 0.0)
        #expect(DualOCREngine.mergeObservations(primary: [sure], secondary: [nothing]).map(\.text) == [sure.text])
    }

    @Test("A page on which one of the two engines failed is not called complete, and a cancelled run stops")
    func failedHalfIsIncomplete() async throws {
        let read = [line("Surviving text", 0.1, 0.1, 0.5)]
        let page = BinaryBitmap(width: 50, height: 50, initialBlack: true)
        let broken = DualOCREngine(primary: MockOCREngine(results: read), secondary: MockOCREngine(error: .engineUnavailable(reason: "no data")))
        let half = try await broken.recognizePage(in: page, dpi: 300, languages: ["lat"])
        #expect(half.observations == read)
        #expect(!half.isComplete)

        let whole = DualOCREngine(primary: MockOCREngine(results: read), secondary: MockOCREngine(results: read))
        #expect(try await whole.recognizePage(in: page, dpi: 300, languages: ["lat"]).isComplete)

        let stopped = DualOCREngine(primary: MockOCREngine(results: read), secondary: MockOCREngine(error: .cancelled))
        await #expect(throws: OCRError.cancelled) {
            _ = try await stopped.recognizePage(in: page, dpi: 300, languages: ["lat"])
        }
    }

    @Test("The second engine reads with the languages it was given")
    func secondEngineLanguages() async throws {
        struct Asked: OCREngine, Sendable {
            func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] {
                [RecognizedTextObservation(text: languages.joined(separator: "+"), confidence: 1, boundingBox: Rect2D(x: 0.1, y: 0.5, width: 0.3, height: 0.02))]
            }
        }
        let engine = DualOCREngine(primary: MockOCREngine(), secondary: Asked(), secondaryLanguages: ["lat"])
        let page = BinaryBitmap(width: 50, height: 50, initialBlack: true)
        #expect(try await engine.recognizeText(in: page, dpi: 300, languages: ["lat", "grc"]).map(\.text) == ["lat"])
        #expect(engine.cacheIdentity != DualOCREngine(primary: MockOCREngine(), secondary: Asked()).cacheIdentity)
    }

    /// Applies the merge to stored readings of the two engines and writes the result, for a comparison by script.
    ///
    /// `SCANTAILOR_DUAL_READINGS` names a file of lines `%%<tab>page<tab>VISION or TESS<tab>confidence<tab>x<tab>y<tab>width<tab>
    /// height<tab>text`; `SCANTAILOR_DUAL_MERGED` names the file to write: the same lines, and one line `NEW` for every
    /// line the merge keeps. Other lines of the input are copied but for its own `NEW` lines.
    @Test("The merge on stored readings of real pages", .enabled(if: ProcessInfo.processInfo.environment["SCANTAILOR_DUAL_READINGS"] != nil))
    func mergeOnStoredReadings() throws {
        let environment = ProcessInfo.processInfo.environment
        let input = try String(contentsOfFile: try #require(environment["SCANTAILOR_DUAL_READINGS"]), encoding: .utf8)
        let output = try #require(environment["SCANTAILOR_DUAL_MERGED"])
        var pages: [String] = []
        var readings: [String: [String: [(RecognizedTextObservation, [Substring])]]] = [:]
        var copied: [Substring] = []
        for row in input.split(separator: "\n", omittingEmptySubsequences: false) {
            let fields = row.split(separator: "\t", maxSplits: 8, omittingEmptySubsequences: false)
            guard fields.count == 9, fields[0] == "%%" else { continue }
            if fields[2] == "NEW" { continue }
            copied.append(row)
            guard fields[2] == "VISION" || fields[2] == "TESS", let confidence = Float(fields[3]), let x = Double(fields[4]),
                  let y = Double(fields[5]), let width = Double(fields[6]), let height = Double(fields[7]) else { continue }
            let page = String(fields[1])
            if readings[page] == nil { pages.append(page) }
            let line = RecognizedTextObservation(
                text: String(fields[8]), confidence: confidence, boundingBox: Rect2D(x: x, y: y, width: width, height: height))
            readings[page, default: [:]][String(fields[2]), default: []].append((line, fields))
        }
        var written = copied.map(String.init)
        for page in pages {
            let vision = readings[page]?["VISION"] ?? [], tesseract = readings[page]?["TESS"] ?? []
            for line in DualOCREngine.mergeObservations(primary: vision.map(\.0), secondary: tesseract.map(\.0)) {
                let fields = try #require((vision + tesseract).first { $0.0 == line }?.1)
                written.append((fields[0 ..< 2] + ["NEW"] + fields[3...]).joined(separator: "\t"))
            }
        }
        try (written.joined(separator: "\n") + "\n").write(toFile: output, atomically: true, encoding: .utf8)
        #expect(!pages.isEmpty)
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

            // Two engines: the same. Without data Tesseract would fail on every page and nothing would say so.
            #expect(try Self.ocr(["--tessdata-dir", data, "--ocr-engine", "dual"]).note == nil)
            let two = try Self.ocr(["--tessdata-dir", data, "--ocr-engine", "dual", "--ocr-languages", "pt-BR,en-US"])
            #expect((two.engine as? DualOCREngine)?.secondaryLanguages == ["eng"])
            #expect(two.note?.contains("por.traineddata") == true)
            for folder in [broken, empty] {
                let none = try Self.ocr(["--tessdata-dir", folder, "--ocr-engine", "dual"])
                #expect(none.engine is AppleVisionOCREngine)
                #expect(none.note?.contains("eng.traineddata") == true)
            }
        }
    }
}

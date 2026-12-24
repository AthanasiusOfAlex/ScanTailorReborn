import Foundation
import ScanTailorContracts
import ScanTailorCore
@testable import ScanTailorPipeline
import Testing

@Suite("Second read of the print the first OCR engine leaves out")
struct GapFillingOCREngineTests {

    // MARK: - Fake engines

    struct Primary: OCREngine {
        var lines: [RecognizedTextObservation] = []
        var error: OCRError? = nil
        var cacheIdentity: String { "Primary" }

        func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] {
            if let error { throw error }
            return lines
        }
    }

    /// Records the size and the ink of every crop, and answers with one line over the ink (or what `answer` gives).
    final class Filler: OCREngine, @unchecked Sendable {
        struct Crop { var width: Int, height: Int, ink: Rect2I?, black: Int }
        let name: String
        let error: OCRError?
        let answer: (@Sendable (Rect2D) -> [RecognizedTextObservation])?
        private let lock = NSLock()
        private var stored: [Crop] = []
        var crops: [Crop] { lock.withLock { stored } }
        var cacheIdentity: String { name }

        init(_ name: String, error: OCRError? = nil, answer: (@Sendable (Rect2D) -> [RecognizedTextObservation])? = nil) {
            self.name = name
            self.error = error
            self.answer = answer
        }

        func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] {
            let ink = bitmap.contentBoundingBox()
            let crop = Crop(width: bitmap.width, height: bitmap.height, ink: ink, black: bitmap.countBlackPixels())
            lock.withLock { stored.append(crop) }
            if let error { throw error }
            guard let ink else { return [] }
            let w = Double(bitmap.width), h = Double(bitmap.height)
            let box = Rect2D(x: Double(ink.minX) / w, y: Double(ink.minY) / h, width: Double(ink.width) / w, height: Double(ink.height) / h)
            return answer?(box) ?? [RecognizedTextObservation(text: name == "figure" ? "7" : name, confidence: 0.95, boundingBox: box)]
        }
    }

    struct Rig {
        var block = Filler("block"), line = Filler("line"), figure = Filler("figure")
        var asked: Int { block.crops.count + line.crops.count + figure.crops.count }
        func engine(_ primary: Primary) -> GapFillingOCREngine {
            GapFillingOCREngine(primary: primary, blockFiller: block, lineFiller: line, figureFiller: figure)
        }
    }

    // MARK: - A synthetic page (600 DPI): a "letter" is a hollow box 30 x 50 px, a line 40 of them

    static let width = 3000, height = 4000

    static func fill(_ r: Rect2I, in page: inout BinaryBitmap, black: Bool = true) {
        for y in r.minY..<r.maxY { for x in r.minX..<r.maxX { page.setPixel(x: x, y: y, isBlack: black) } }
    }

    static func letter(at x: Int, _ y: Int, in page: inout BinaryBitmap) {
        fill(Rect2I(minX: x, minY: y, maxX: x + 30, maxY: y + 50), in: &page)
        fill(Rect2I(minX: x + 8, minY: y + 8, maxX: x + 22, maxY: y + 42), in: &page, black: false)
    }

    /// Draws a line of `count` letters and returns its box.
    @discardableResult
    static func line(at x: Int, _ y: Int, count: Int = 40, in page: inout BinaryBitmap) -> Rect2I {
        for i in 0..<count { letter(at: x + i * 40, y, in: &page) }
        return Rect2I(minX: x, minY: y, maxX: x + (count - 1) * 40 + 30, maxY: y + 50)
    }

    static func read(_ r: Rect2I, _ text: String) -> RecognizedTextObservation {
        RecognizedTextObservation(text: text, confidence: 1, boundingBox: Rect2D(
            x: Double(r.minX) / Double(width), y: Double(r.minY) / Double(height),
            width: Double(r.width) / Double(width), height: Double(r.height) / Double(height)))
    }

    static func matches(_ box: Rect2D, _ r: Rect2I, within pixels: Double = 2) -> Bool {
        abs(box.minX * Double(width) - Double(r.minX)) <= pixels && abs(box.maxX * Double(width) - Double(r.maxX)) <= pixels
            && abs(box.minY * Double(height) - Double(r.minY)) <= pixels && abs(box.maxY * Double(height) - Double(r.maxY)) <= pixels
    }

    // MARK: - Tests

    @Test("A page that is covered asks the filler for nothing and comes back as it was")
    func coveredPage() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        let lines = (0..<5).map { Self.read(Self.line(at: 300, 400 + $0 * 100, in: &page), "line \($0)") }
        let rig = Rig()
        let result = try await rig.engine(Primary(lines: lines)).recognizeText(in: page, dpi: 600, languages: ["en-US"])
        #expect(rig.asked == 0)
        #expect(result == lines)
    }

    @Test("One line left out is read as a line, alone, and comes back in its place in page coordinates")
    func missingLine() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        let boxes = (0..<5).map { Self.line(at: 300, 400 + $0 * 100, in: &page) }
        let lines = [0, 1, 3, 4].map { Self.read(boxes[$0], "line \($0)") }
        let rig = Rig()
        let result = try await rig.engine(Primary(lines: lines)).recognizeText(in: page, dpi: 600, languages: ["en-US"])
        #expect(rig.line.crops.count == 1)
        #expect(rig.asked == 1)
        #expect(result.map(\.text) == ["line 0", "line 1", "line", "line 3", "line 4"])
        #expect(result.count == 5 && Self.matches(result[2].boundingBox, boxes[2]))
        // The crop holds the ink of the line and no other.
        let ink = page.cropped(to: boxes[2]).countBlackPixels()
        #expect(rig.line.crops.first?.black == ink)
        #expect((rig.line.crops.first?.height ?? .max) < 250)
    }

    @Test("Most of a column left out is read as one block, without the column beside it")
    func missingColumn() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        let left = (0..<6).map { Self.line(at: 200, 400 + $0 * 90, count: 28, in: &page) }
        let right = (0..<6).map { Self.line(at: 1600, 400 + $0 * 90, count: 28, in: &page) }
        let rig = Rig()
        let result = try await rig.engine(Primary(lines: left.map { Self.read($0, "left") }))
            .recognizeText(in: page, dpi: 600, languages: ["en-US"])
        #expect(rig.block.crops.count == 1)
        #expect(rig.asked == 1)
        #expect(result.count == 7)
        let filled = result.first { $0.text == "block" }
        #expect(filled.map { Self.matches($0.boundingBox, right[0].union(right[5])) } == true)
    }

    @Test("A lone figure on an empty page is read")
    func loneFigure() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        let figure = Rect2I(minX: 1500, minY: 300, maxX: 1530, maxY: 350)
        Self.letter(at: 1500, 300, in: &page)
        let rig = Rig()
        let result = try await rig.engine(Primary()).recognizeText(in: page, dpi: 600, languages: ["en-US"])
        #expect(rig.figure.crops.count == 1)
        #expect(rig.asked == 1)
        #expect(result.map(\.text) == ["7"])
        #expect(result.first.map { Self.matches($0.boundingBox, figure) } == true)
    }

    @Test("A speck, a long rule, a solid blot and a large picture are not read")
    func junk() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        Self.fill(Rect2I(minX: 500, minY: 500, maxX: 512, maxY: 512), in: &page)          // a speck, 0.02 in
        Self.fill(Rect2I(minX: 400, minY: 1000, maxX: 2400, maxY: 1006), in: &page)       // a rule
        Self.fill(Rect2I(minX: 200, minY: 1500, maxX: 206, maxY: 2500), in: &page)        // an upright one
        Self.fill(Rect2I(minX: 1000, minY: 1500, maxX: 1060, maxY: 1560), in: &page)      // a blot
        Self.fill(Rect2I(minX: 1000, minY: 2000, maxX: 1800, maxY: 2700), in: &page)      // a picture
        let rig = Rig()
        let result = try await rig.engine(Primary()).recognizeText(in: page, dpi: 600, languages: ["en-US"])
        #expect(rig.asked == 0)
        #expect(result.isEmpty)
    }

    @Test("Print that shows through, in pieces much smaller than the page's type, is not read; a page of dots has no figures")
    func showThroughAndDots() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        let lines = (0..<3).map { Self.read(Self.line(at: 300, 400 + $0 * 100, in: &page), "line \($0)") }
        for i in 0..<30 { Self.fill(Rect2I(x: 300 + i * 30, y: 1500, width: 8, height: 26), in: &page) }   // a row
        Self.fill(Rect2I(x: 2000, y: 2500, width: 9, height: 30), in: &page)                                 // a lone piece
        var rig = Rig()
        _ = try await rig.engine(Primary(lines: lines)).recognizeText(in: page, dpi: 600, languages: ["en-US"])
        #expect(rig.asked == 0)

        var dots = BinaryBitmap(width: Self.width, height: Self.height)
        for y in 0..<12 { for x in 0..<12 { Self.letter(at: 100 + x * 240, 100 + y * 300, in: &dots) } }
        rig = Rig()
        _ = try await rig.engine(Primary()).recognizeText(in: dots, dpi: 600, languages: ["en-US"])
        #expect(rig.asked == 0)
    }

    @Test("Of a block, a line read from print that shows through, or from no print at all, is not kept")
    func showThroughInBlock() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        let lines = (0..<3).map { Self.read(Self.line(at: 300, 400 + $0 * 100, in: &page), "line \($0)") }
        let first = Self.line(at: 300, 1500, in: &page), last = Self.line(at: 300, 1596, in: &page)
        for i in 0..<50 { Self.fill(Rect2I(x: 300 + i * 30, y: 1560, width: 8, height: 26), in: &page) }   // between them
        let rig = Rig(block: Filler("block") { b in
            // The ink is 146 px high: the lines at 0, 60 and 96, and a line at the right end, beyond the print.
            func at(_ y: Double, _ h: Double, x: Double = 0, w: Double = 1) -> Rect2D {
                Rect2D(x: b.minX + x * b.width, y: b.minY + y / 146 * b.height, width: w * b.width, height: h / 146 * b.height)
            }
            return [("first", at(0, 50)), ("mirrored", at(58, 30)), ("last", at(96, 50)), ("nothing", at(0, 50, x: 1.002, w: 0.01))]
                .map { RecognizedTextObservation(text: $0.0, confidence: 0.95, boundingBox: $0.1) }
        })
        let result = try await rig.engine(Primary(lines: lines)).recognizeText(in: page, dpi: 600, languages: ["en-US"])
        #expect(rig.block.crops.count == 1 && rig.asked == 1)
        #expect(result.map(\.text) == ["line 0", "line 1", "line 2", "first", "last"])
        #expect(result.suffix(2).map(\.boundingBox).elementsEqual([first, last]) { Self.matches($0, $1) })
    }

    @Test("Two columns with a rule between them, closer than words can be, are read apart")
    func ruleBetweenColumns() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        let left = (0..<6).map { Self.line(at: 300, 400 + $0 * 90, count: 28, in: &page) }
        let right = (0..<6).map { Self.line(at: left[0].maxX + 100, 400 + $0 * 90, count: 28, in: &page) }
        Self.fill(Rect2I(x: left[0].maxX + 45, y: 350, width: 8, height: 700), in: &page)
        let rig = Rig()
        let result = try await rig.engine(Primary()).recognizeText(in: page, dpi: 600, languages: ["en-US"])
        #expect(rig.block.crops.count == 2 && rig.asked == 2)
        #expect(result.count == 2)
        #expect(result.first.map { Self.matches($0.boundingBox, left[0].union(left[5])) } == true)
        #expect(result.last.map { Self.matches($0.boundingBox, right[0].union(right[5])) } == true)
    }

    @Test("The end of a word just outside the box of its line is not read again")
    func clippedWord() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        let whole = Self.line(at: 300, 400, in: &page)
        var narrow = whole
        narrow = Rect2I(minX: whole.minX, minY: whole.minY, maxX: whole.maxX - 80, maxY: whole.maxY)
        let rig = Rig()
        _ = try await rig.engine(Primary(lines: [Self.read(narrow, "line")])).recognizeText(in: page, dpi: 600, languages: ["en-US"])
        #expect(rig.asked == 0)
    }

    @Test("A filled line over an observation, without a letter or a figure, or of low confidence is dropped")
    func droppedFills() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        let boxes = (0..<3).map { Self.line(at: 300, 400 + $0 * 100, in: &page) }
        let lines = [0, 2].map { Self.read(boxes[$0], "line \($0)") }
        let answers: [@Sendable (Rect2D) -> [RecognizedTextObservation]] = [
            // Over the line above.
            { b in [RecognizedTextObservation(text: "again", confidence: 0.95, boundingBox: Rect2D(x: b.x, y: b.y - 2 * b.height, width: b.width, height: b.height))] },
            { b in [RecognizedTextObservation(text: "— · —", confidence: 0.95, boundingBox: b)] },
            { b in [RecognizedTextObservation(text: "garble", confidence: 0.1, boundingBox: b)] },
            { b in [RecognizedTextObservation(text: "| a", confidence: 0.5, boundingBox: b)] },
        ]
        for answer in answers {
            var rig = Rig()
            rig.line = Filler("line", answer: answer)
            let result = try await rig.engine(Primary(lines: lines)).recognizeText(in: page, dpi: 600, languages: ["en-US"])
            #expect(rig.line.crops.count == 1)
            #expect(result == lines)
        }
    }

    @Test("A line is kept from a confidence of 0.8, whatever its length")
    func confidenceBar() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        let boxes = (0..<3).map { Self.line(at: 300, 400 + $0 * 100, in: &page) }
        let lines = [0, 2].map { Self.read(boxes[$0], "line \($0)") }
        for text in ["a long line of the page's print", "tis"] { for confidence: Float in [0.79, 0.81] {
            var rig = Rig()
            rig.line = Filler("line") { [RecognizedTextObservation(text: text, confidence: confidence, boundingBox: $0)] }
            let result = try await rig.engine(Primary(lines: lines)).recognizeText(in: page, dpi: 600, languages: ["en-US"])
            #expect(result.map(\.text).contains(text) == (confidence > 0.8), "\(text) at \(confidence)")
        } }
    }

    @Test("A lone figure read as one small letter that is no numeral, or with an odd sign, is dropped")
    func figureText() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        Self.letter(at: 1500, 300, in: &page)
        let kept = ["7", "[12]", "– 12 –", "E", "x", "145 Lin."]
        for text in kept + ["a", "é.", "$2", "7?", "3°", "| 4"] {
            let rig = Rig(figure: Filler("figure") { [RecognizedTextObservation(text: text, confidence: 0.95, boundingBox: $0)] })
            let result = try await rig.engine(Primary()).recognizeText(in: page, dpi: 600, languages: ["en-US"])
            #expect(rig.figure.crops.count == 1)
            #expect(result.map(\.text) == (kept.contains(text) ? [text] : []))
        }
    }

    @Test("A mark in a chain or a cloud of specks is a stain; a few specks round a figure change nothing", arguments: [600, 300])
    func stains(dpi: Int) async throws {
        for (specks, read) in [(8, true), (16, false)] {
            var page = BinaryBitmap(width: Self.width, height: Self.height)
            Self.letter(at: 1500, 1000, in: &page)
            // A chain over and under the mark, 0.25 in each way: specks of 0.013 x 0.02 in.
            for i in 0..<specks {
                let y: Int = i % 2 == 0 ? 980 - i / 2 * 18 : 1060 + i / 2 * 18
                Self.fill(Rect2I(x: 1505, y: y, width: 8, height: 12), in: &page)
            }
            let rig = Rig()
            if dpi == 300 { page = BinaryDownsampler.downsample2xPreservingWeight(page) }
            _ = try await rig.engine(Primary()).recognizeText(in: page, dpi: dpi, languages: ["en-US"])
            #expect((rig.figure.crops.count == 1) == read, "\(specks) specks")
        }
    }

    @Test("A rule close to a figure is not cut into its crop")
    func ruleNearFigure() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        Self.letter(at: 1500, 1000, in: &page)
        let ink = page.countBlackPixels()
        Self.fill(Rect2I(x: 1200, y: 1062, width: 630, height: 5), in: &page)   // 0.02 in under it, 1.05 in long
        Self.fill(Rect2I(x: 1550, y: 700, width: 5, height: 340), in: &page)    // beside it: an upright one, 0.57 in long
        let rig = Rig()
        _ = try await rig.engine(Primary()).recognizeText(in: page, dpi: 600, languages: ["en-US"])
        #expect(rig.figure.crops.map(\.black) == [ink])
    }

    @Test("Of a block, a line more than half over an observation is not kept: the first engine has read it")
    func filledOverRead() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        let block = (0..<3).map { Self.line(at: 300, 400 + $0 * 90, in: &page) }
        // Read on the line of the block's second row, over its last third.
        let end = Rect2I(minX: block[1].minX + 1080, minY: block[1].minY, maxX: block[1].maxX, maxY: block[1].maxY)
        let whole = block.map { Self.read($0, "") }
        let over = Self.read(end, "").boundingBox
        let rig = Rig(block: Filler("block") { b in
            // The crop is in pixels of the page about the block; give its three rows and the end of the second again.
            let u = whole[0].boundingBox.union(whole[2].boundingBox)
            func inCrop(_ r: Rect2D) -> Rect2D {
                Rect2D(x: b.minX + (r.minX - u.minX) / u.width * b.width, y: b.minY + (r.minY - u.minY) / u.height * b.height,
                       width: r.width / u.width * b.width, height: r.height / u.height * b.height)
            }
            let wider = Rect2D(x: over.minX - 0.4 * over.width, y: over.minY, width: 1.4 * over.width, height: over.height)
            return [("first", whole[0].boundingBox), ("again", wider), ("last", whole[2].boundingBox)]
                .map { RecognizedTextObservation(text: $0.0, confidence: 0.95, boundingBox: inCrop($0.1)) }
        })
        let result = try await rig.engine(Primary(lines: [Self.read(end, "end")])).recognizeText(in: page, dpi: 600, languages: ["en-US"])
        #expect(rig.block.crops.count == 1)
        #expect(result.map(\.text) == ["first", "end", "last"])
    }

    @Test("A figure lighter than the page's type is not read, one of the same weight is")
    func lightFigure() async throws {
        // A letter of the page has 1,024 px of ink; the marks have the size of a figure and 0.38 and 0.75 of that.
        for (stroke, read) in [(4, false), (6, true)] {
            var page = BinaryBitmap(width: Self.width, height: Self.height)
            let lines = (0..<3).map { Self.read(Self.line(at: 300, 400 + $0 * 100, in: &page), "line \($0)") }
            let outer = Rect2I(x: 1500, y: 3000, width: 20, height: 44)
            Self.fill(outer, in: &page)
            Self.fill(outer.insetBy(dx: stroke, dy: stroke), in: &page, black: false)
            let mark = Double(page.cropped(to: outer).countBlackPixels())
            let letter = Double(page.cropped(to: Rect2I(x: 300, y: 400, width: 30, height: 50)).countBlackPixels())
            #expect(mark > UncoveredPrint.rowInk * letter)   // heavy enough for a row
            #expect((mark > UncoveredPrint.figureInk * letter) == read)
            let rig = Rig()
            _ = try await rig.engine(Primary(lines: lines)).recognizeText(in: page, dpi: 600, languages: ["en-US"])
            #expect((rig.figure.crops.count == 1) == read)
        }
    }

    @Test("Print at the edge of the page: the crop reaches over it, the box does not")
    func edgeOfPage() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        Self.letter(at: 4, 4, in: &page)
        let rig = Rig(figure: Filler("figure") { b in
            // Tesseract's boxes can reach into the white round the crop.
            [RecognizedTextObservation(text: "7", confidence: 0.95, boundingBox: Rect2D(x: 0, y: 0, width: b.maxX, height: b.maxY))]
        })
        let result = try await rig.engine(Primary()).recognizeText(in: page, dpi: 600, languages: ["en-US"])
        #expect(result.count == 1)
        let box = try #require(result.first?.boundingBox)
        #expect(box.minX == 0)
        #expect(box.minY == 0)
        #expect(box.maxX > 0 && box.maxX < 0.1)
    }

    @Test("A crop leaves out the ink the first engine has read, rules and tall pieces")
    func cropFilters() async throws {
        // Two rows of a block; between or beside them, wholly inside the crop: a line already read, a rule, a tall stroke.
        let width = 28 * 40 - 10
        for foreign in ["read", "rule", "tall"] {
            var page = BinaryBitmap(width: Self.width, height: Self.height)
            var rows: [Rect2I] = []
            for y in stride(from: 1000, to: 1800, by: foreign == "read" ? 98 : 90) { rows.append(Self.line(at: 300, y, count: 28, in: &page)) }
            let ink = page.countBlackPixels()
            var read: [RecognizedTextObservation] = []
            switch foreign {
            case "read":
                // A short line in the space between two rows, with a box of its own.
                for i in 0..<8 { Self.fill(Rect2I(x: 600 + i * 40, y: 1061, width: 24, height: 26), in: &page) }
                read = [Self.read(Rect2I(x: 600, y: 1061, width: 304, height: 26), "read")]
            case "rule":
                Self.fill(Rect2I(x: 320, y: 1066, width: width - 60, height: 6), in: &page)
            default:
                Self.fill(Rect2I(x: 300 + width + 12, y: 1010, width: 6, height: 600), in: &page)
            }
            let rig = Rig()
            _ = try await rig.engine(Primary(lines: read)).recognizeText(in: page, dpi: 600, languages: ["en-US"])
            #expect(rig.block.crops.map(\.black) == [ink], "\(foreign)")
        }
    }

    @Test("A filler that fails leaves the primary's result; a failing primary fails; a cancelled filler cancels")
    func failures() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        let boxes = (0..<3).map { Self.line(at: 300, 400 + $0 * 100, in: &page) }
        let lines = [0, 2].map { Self.read(boxes[$0], "line \($0)") }
        var rig = Rig()
        rig.line = Filler("line", error: .engineUnavailable(reason: "no data"))
        let result = try await rig.engine(Primary(lines: lines)).recognizeText(in: page, dpi: 600, languages: ["en-US"])
        #expect(rig.line.crops.count == 1)
        #expect(result == lines)
        await #expect(throws: OCRError.self) {
            _ = try await Rig().engine(Primary(error: .recognitionFailed(reason: "x"))).recognizeText(in: page, dpi: 600, languages: ["en-US"])
        }
        rig.line = Filler("line", error: .cancelled)
        await #expect(throws: OCRError.self) {
            _ = try await rig.engine(Primary(lines: lines)).recognizeText(in: page, dpi: 600, languages: ["en-US"])
        }
    }

    @Test("The thresholds are physical: the page at 300 DPI gives the same reads")
    func halfResolution() async throws {
        var page = BinaryBitmap(width: Self.width, height: Self.height)
        let boxes = (0..<3).map { Self.line(at: 300, 400 + $0 * 100, in: &page) }
        Self.letter(at: 1500, 3000, in: &page)
        let half = BinaryDownsampler.downsample2xPreservingWeight(page)
        let rig = Rig()
        let result = try await rig.engine(Primary(lines: [0, 2].map { Self.read(boxes[$0], "line \($0)") }))
            .recognizeText(in: half, dpi: 300, languages: ["en-US"])
        #expect(result.map(\.text) == ["line 0", "line", "line 2", "7"])
        #expect(result.count == 4 && Self.matches(result[1].boundingBox, boxes[1], within: 6))
    }

    @Test("The cache identity names the engines and the version of the rule")
    func identity() {
        let identity = Rig().engine(Primary()).cacheIdentity
        for part in ["Primary", "block", "line", "figure", "rule \(GapFillingOCREngine.ruleVersion)"] {
            #expect(identity.contains(part))
        }
    }
}

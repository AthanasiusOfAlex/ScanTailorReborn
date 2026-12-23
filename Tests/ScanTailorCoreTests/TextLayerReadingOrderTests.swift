import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend

/// The order of the hidden text layer (FINDINGS 2.2): the Apple engine lists the lines of a page from top to bottom, then
/// from left to right, so two columns came out mixed line by line. Every page here is 600 x 800 pt with lines 10 pt high, 12 pt
/// apart, written down in the order in which it should be read and handed over in that engine's order.
@Suite("Text layer: the columns of a page are read one after the other")
struct TextLayerReadingOrderTests {

    @Test("Pages that the engine's order gets wrong", arguments: SyntheticPage.wrongInEngineOrder)
    func columnsAndNotes(page: SyntheticPage) {
        #expect(page.engineOrder != page.lines, "the engine's order must be wrong here, or the page proves nothing")
        #expect(page.reordered(relative: true) == page.lines)
    }

    @Test("Pages that must stay in the engine's order", arguments: SyntheticPage.rightInEngineOrder)
    func unchanged(page: SyntheticPage) {
        #expect(page.engineOrder == page.lines)
        #expect(page.reordered(relative: true) == page.lines)
    }

    @Test("Boxes in page units give the same order as boxes relative to the page", arguments: SyntheticPage.wrongInEngineOrder)
    func pageUnits(page: SyntheticPage) {
        #expect(page.reordered(relative: false) == page.lines)
    }

    @Test("The pipeline hands the writer the text in reading order")
    func pipelineWritesReadingOrder() async throws {
        let page = try #require(SyntheticPage.wrongInEngineOrder.first)
        let writer = TextLayerRecorder()
        _ = try await SmoothingAndDescreenTests.pipeline().processGrayscalePages(
            [DimensionConsensusTests.page(width: 600, height: 750)],
            writer: TextLayerRecorder.Writer(owner: writer),
            accelerator: PortableComputeAccelerator(),
            ocrEngine: SyntheticPageOCR(page: page)
        )
        #expect(writer.pages == [page.lines.map(\.text)])
    }

    @Test("Empty, flat and unmeasurable boxes: every line once, no crash")
    func degenerateBoxes() {
        #expect(TextLayerReadingOrder.ordered([], pageWidth: 600, pageHeight: 800).isEmpty)
        for box in [Rect2D.zero, Rect2D(x: 0.1, y: 0.1, width: 0.5, height: 0), Rect2D(x: .nan, y: 0.1, width: 0.5, height: 0.1)] {
            let observations = (0..<30).map { RecognizedTextObservation(text: "line \($0)", confidence: 1, boundingBox: box) }
            let order = TextLayerReadingOrder.permutation(of: observations, pageWidth: 600, pageHeight: 800)
            #expect(order.sorted() == Array(0..<30))
        }
    }

    /// Found by review: a box of seven lines or more across the gutter (an ornament, a picture, a garbled read) took every
    /// line beside it along, so a part of the page was the whole part again and the search never ended.
    @Test("A tall box across two columns: every line once, the columns still read one after the other", arguments: [3, 6, 7, 10, 20, 40])
    func tallBoxAcrossTheGutter(lines: Int) {
        func column(_ x0: Double, _ x1: Double, _ tag: String) -> [RecognizedTextObservation] {
            (0..<40).map { observation(x0, 60 + 12 * Double($0), x1, 70 + 12 * Double($0), "\(tag) line of text") }
        }
        let half = 6 * Double(lines)
        let page = column(60, 290, "left") + column(305, 535, "right") + [observation(200, 300 - half, 400, 300 + half, "Death")]
        let order = TextLayerReadingOrder.permutation(of: page, pageWidth: 600, pageHeight: 800)
        #expect(order.sorted() == Array(page.indices))
        let columns = order.filter { $0 < 80 }.map { $0 < 40 }
        let changes = zip(columns, columns.dropFirst()).count { $0 != $1 }
        #expect(changes <= 3, "above and below the box, left and right: the columns change \(changes) times")
    }

    @Test("Boxes nested in one another, and bands without end: every line once")
    func partsThatDoNotGetSmaller() {
        // Boxes taller than they stand apart: all share a row with all.
        let nested = (0..<60).map { row -> RecognizedTextObservation in
            let x = [60.0, 305, 200][row % 3], reach = 40 + 4 * Double(row)
            return observation(x, 400 - reach, x + 230, 400 + reach, "words of a nested box")
        }
        // A heading after every four rows: one gutter below the other, more of them than parts may lie within parts.
        var bands: [RecognizedTextObservation] = []
        for band in 0..<108 {
            let top = 60 * Double(band) + (band > 0 ? 48 : 0)
            for row in 0..<(band > 0 ? 4 : 8) {
                let y = top + 12 * Double(row)
                bands.append(observation(60, y, 290, y + 10, "left words"))
                bands.append(observation(305, y, 535, y + 10, "right words"))
            }
            let foot = top + (band > 0 ? 48 : 96)
            bands.append(observation(190, foot, 410, foot + 9, "a heading over both columns"))
        }
        for page in [nested, bands] {
            let order = TextLayerReadingOrder.permutation(of: page, pageWidth: 600, pageHeight: 15_000)
            #expect(order.sorted() == Array(page.indices))
        }
    }

    /// Found by review: 1,000 scattered boxes took 8 s, in the loop that writes the book. Now 0.6 s; more than that many
    /// boxes keep the engine's order (the fullest page of the samples holds 242).
    @Test("A page full of scattered boxes does not hold up the book", arguments: [1000, 2000])
    func scatteredBoxes(count: Int) {
        var state: UInt64 = 7
        func random(_ range: ClosedRange<Double>) -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + (range.upperBound - range.lowerBound) * Double(state >> 33) / Double(1 << 31)
        }
        let page = (0..<count).map { _ -> RecognizedTextObservation in
            let x = random(20...500), y = random(20...780)
            return observation(x, y, x + random(10...80), y + 8, "word word")
        }
        #if DEBUG
        let limit = Duration.seconds(120)
        #else
        let limit = Duration.seconds(5)
        #endif
        var order: [Int] = []
        let time = ContinuousClock().measure {
            order = TextLayerReadingOrder.permutation(of: page, pageWidth: 600, pageHeight: 800)
        }
        #expect(order.sorted() == Array(page.indices))
        #expect(time < limit, "\(count) boxes took \(time)")
    }

    private func observation(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ text: String) -> RecognizedTextObservation {
        // 5 pt off the corner, so that no box is taken for one relative to the page.
        RecognizedTextObservation(text: text, confidence: 1, boundingBox: Rect2D(x: x0 + 5, y: y0 + 5, width: x1 - x0, height: y1 - y0))
    }

    @Test("Roman numerals and figures are labels, words are not")
    func figureShare() {
        #expect(["xiv", "mcmlxxxiv", "ix", "iii", "c"].allSatisfy(TextLayerReadingOrder.isRomanNumeral))
        #expect(!["", "iiii", "vx", "civil", "ic"].contains(where: TextLayerReadingOrder.isRomanNumeral))
        #expect(TextLayerReadingOrder.figureShare("1138 b 18") == 1)
        #expect(TextLayerReadingOrder.figureShare("—") == 1)
        #expect(TextLayerReadingOrder.figureShare("Deinde cum dicit") == 0)
    }

    /// Parity with the prototype on the stored OCR of the samples. The books' text is not in the repository: the folder
    /// holds `pages.json` (the boxes) and `orders.json` (the prototype's order).
    @Test("Every stored page comes out in the prototype's order", .enabled(if: Fixture.directory != nil))
    func parityWithThePrototype() throws {
        let directory = URL(fileURLWithPath: try #require(Fixture.directory))
        let pages = try JSONDecoder().decode([String: Fixture.Page].self, from: Data(contentsOf: directory.appendingPathComponent("pages.json")))
        let orders = try JSONDecoder().decode([String: Fixture.Order].self, from: Data(contentsOf: directory.appendingPathComponent("orders.json")))
        #expect(pages.count == 738)
        #expect(Set(pages.keys) == Set(orders.keys))
        var different: [String] = []
        var total = Duration.zero
        var slowest = (time: Duration.zero, page: "")
        for (key, page) in pages.sorted(by: { $0.key < $1.key }) {
            let observations = page.obs.map {
                RecognizedTextObservation(text: $0.t, confidence: 1, boundingBox: Rect2D(x: $0.b[0], y: $0.b[1], width: $0.b[2], height: $0.b[3]))
            }
            let start = ContinuousClock.now
            let order = TextLayerReadingOrder.permutation(of: observations, pageWidth: page.size[0], pageHeight: page.size[1])
            let time = ContinuousClock.now - start
            total += time
            if time > slowest.time { slowest = (time, key) }
            if order != orders[key]?.new { different.append(key) }
        }
        print("reading order: \(pages.count) pages, \(different.count) different, \(total) in all, slowest \(slowest.time) (\(slowest.page))")
        #expect(different.isEmpty, "\(different.prefix(20))")
    }

    private enum Fixture {
        static let directory = ProcessInfo.processInfo.environment["SCANTAILOR_ORDER_FIXTURE_DIR"]

        struct Page: Decodable {
            struct Line: Decodable { let t: String; let b: [Double] }
            let size: [Double]
            let obs: [Line]
        }

        struct Order: Decodable { let new: [Int] }
    }
}

/// Reads every page as the given one, in the order of its engine.
private struct SyntheticPageOCR: OCREngine {
    let page: SyntheticPage

    func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] {
        page.observations(relative: true)
    }

    var cacheIdentity: String { "SyntheticPageOCR \(page.name)" }
}

/// Keeps the text of each page as the writer gets it.
private final class TextLayerRecorder: @unchecked Sendable {
    var pages: [[String]] = []

    struct Writer: PDFDocumentWriter, ~Copyable {
        let owner: TextLayerRecorder

        mutating func appendPage(
            bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]
        ) throws(PDFWriteError) {
            owner.pages.append(ocrLayer.map(\.text))
        }

        consuming func finalize() throws(PDFWriteError) {}
    }
}

// MARK: - Synthetic pages

struct SyntheticPage: Sendable, CustomTestStringConvertible {
    struct Line: Sendable, Equatable {
        var x0, y0, x1, y1: Double
        var text: String

        init(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ text: String) {
            (self.x0, self.y0, self.x1, self.y1, self.text) = (x0, y0, x1, y1, text)
        }
    }

    static let width = 600.0, height = 800.0

    let name: String
    /// In the order in which the page should be read.
    let lines: [Line]
    let engineOrder: [Line]

    var testDescription: String { name }

    /// `engineOrder` as Vision's engine lists a page (from top to bottom, what is level from left to right), or as given.
    init(_ name: String, _ lines: [Line], engineOrder: [Line]? = nil) {
        self.name = name
        self.lines = lines
        self.engineOrder = engineOrder ?? Self.topToBottom(lines)
    }

    private static func topToBottom(_ lines: [Line]) -> [Line] {
        var levels: [[Line]] = []
        for line in lines.sorted(by: { ($0.y0, $0.x0) < ($1.y0, $1.x0) }) {
            if let first = levels.last?.first, line.y0 - first.y0 <= 0.008 * height {
                levels[levels.count - 1].append(line)
            } else {
                levels.append([line])
            }
        }
        return levels.flatMap { $0.sorted { $0.x0 < $1.x0 } }
    }

    func reordered(relative: Bool) -> [Line] {
        TextLayerReadingOrder.permutation(of: observations(relative: relative), pageWidth: Self.width, pageHeight: Self.height)
            .map { engineOrder[$0] }
    }

    /// The boxes as an engine gives them, as shares of the page or in points.
    func observations(relative: Bool) -> [RecognizedTextObservation] {
        let scaleX = relative ? Self.width : 1, scaleY = relative ? Self.height : 1
        return engineOrder.map {
            RecognizedTextObservation(text: $0.text, confidence: 1, boundingBox: Rect2D(
                x: $0.x0 / scaleX, y: $0.y0 / scaleY, width: ($0.x1 - $0.x0) / scaleX, height: ($0.y1 - $0.y0) / scaleY
            ))
        }
    }

    // MARK: Building blocks

    /// `count` lines from `x0` to `x1`, the first at `y`; `slant` moves them sideways as they go down.
    private static func column(_ x0: Double, _ x1: Double, _ y: Double, _ count: Int, _ tag: String, last: Double? = nil, slant: Double = 0) -> [Line] {
        let letters = "abcdefghijklmnopqrstuvwxyz".map(String.init)
        return (0..<count).map { row in
            let top = y + Double(row) * 12, shift = slant * (top - 400)
            let end = row == count - 1 ? last ?? x1 : x1
            return Line(x0 + shift, top, end + shift, top + 10, "\(tag) line \(letters[row / 26])\(letters[row % 26]) of text")
        }
    }

    /// The lines with a label (x0, x1, text) before, or `after`, some of them, by row.
    private static func labelled(_ lines: [Line], after: Bool = false, _ labels: [Int: (Double, Double, String)]) -> [Line] {
        lines.enumerated().flatMap { row, line -> [Line] in
            guard let (x0, x1, text) = labels[row] else { return [line] }
            let label = Line(x0, line.y0 + 1, x1, line.y1 - 1, text)
            return after ? [line, label] : [label, line]
        }
    }

    private static func labels(_ rows: some Sequence<Int>, _ make: (Int) -> (Double, Double, String)) -> [Int: (Double, Double, String)] {
        Dictionary(uniqueKeysWithValues: rows.map { ($0, make($0)) })
    }

    private static let header = [Line(60, 30, 80, 40, "332"), Line(200, 30, 400, 40, "SENTENTIAE SEXTI LIBRI")]
    private static let leftNotes = [Line(20, 120, 52, 127, "Duplex"), Line(20, 128, 52, 135, "regula"), Line(20, 136, 50, 143, "moralis")]
    private static let rightNotes = [Line(545, 300, 585, 307, "Corollaria"), Line(545, 308, 585, 315, "prima")]
    private static let left = column(60, 290, 60, 40, "left"), right = column(305, 535, 60, 40, "right")

    private static let numbered = header
        + labelled(column(70, 290, 60, 40, "left"), [0: (20, 58, "1138 b 18"), 4: (62, 68, "5"), 9: (60, 68, "10")])
        + labelled(right, after: true, [0: (542, 580, "1138 b 25"), 4: (537, 545, "45"), 9: (537, 545, "50")])

    // MARK: Pages

    static let wrongInEngineOrder: [SyntheticPage] = [
        SyntheticPage("two columns", header + column(60, 290, 60, 40, "left", last: 150) + right),
        SyntheticPage("two columns half a line apart", header + left + column(305, 535, 66, 39, "right")),
        SyntheticPage("three columns", header + column(60, 205, 60, 40, "one") + column(220, 365, 60, 40, "two") + column(380, 525, 60, 40, "three")),
        SyntheticPage(
            "a heading between two bands of columns",
            header + column(60, 290, 60, 20, "upper left") + column(305, 535, 60, 20, "upper right")
                + [Line(190, 320, 410, 332, "Commentaria Cardinalis")]
                + column(60, 290, 350, 20, "lower left") + column(305, 535, 350, 20, "lower right")
        ),
        SyntheticPage(
            "columns inside text over the full width",
            column(60, 535, 60, 12, "above") + column(60, 290, 214, 9, "left") + column(305, 535, 214, 9, "right") + column(60, 535, 332, 14, "below")
        ),
        SyntheticPage(
            "a short list in two columns under full text",
            column(60, 535, 60, 20, "above") + column(80, 220, 302, 9, "left list") + column(320, 400, 302, 9, "right list")
        ),
        SyntheticPage("side notes beside one column", header + column(70, 535, 60, 40, "main") + leftNotes),
        SyntheticPage("side notes outside two columns", header + column(70, 290, 60, 40, "left") + right + leftNotes + rightNotes),
        SyntheticPage("Bekker and line numbers in two columns", numbered),
        SyntheticPage(
            "a line read across the gutter",
            header + left[..<15] + [Line(60, left[15].y0, 535, left[15].y1, "left line and right line read as one")] + left[16...] + right[..<15] + right[16...]
        ),
        SyntheticPage("slanted columns", header + column(80, 290, 60, 50, "left", slant: -0.07) + column(305, 515, 60, 50, "right", slant: -0.07)),
        SyntheticPage("an index with ragged lines", header + index(60, "Aquinas") + index(305, "Bentham")),
        SyntheticPage(
            "fragmented notes below the columns",
            header + column(60, 290, 60, 36, "left") + column(305, 535, 60, 36, "right") + fragments
        ),
        SyntheticPage(
            "a folio under the gutter",
            [Line(60, 30, 130, 40, "imprimis"), Line(450, 30, 535, 40, "impunitus")]
                + column(60, 290, 60, 50, "left") + column(305, 535, 60, 50, "right") + [Line(285, 664, 310, 674, "[292]")]
        ),
        SyntheticPage("an index of passages, all figures", header + passages(60) + passages(330)),
        SyntheticPage("an upright stamp in the margin", header + column(60, 500, 60, 40, "text") + [Line(560, 250, 570, 330, "25:16:32 GMT")]),
        SyntheticPage(
            "an engine that lists blocks, not lines", numbered,
            engineOrder: numbered.filter { $0.text.count < 10 } + numbered.filter { $0.text.count >= 10 }.reversed()
        ),
    ]

    static let rightInEngineOrder: [SyntheticPage] = [
        SyntheticPage(
            "contents with page numbers",
            [Line(250, 100, 350, 115, "CONTENTS")] + labelled(
                (0..<18).map { Line(80, 160 + 20 * Double($0), 300 + 10 * Double($0 % 5), 170 + 20 * Double($0), "A chapter with a title") },
                after: true, labels(0..<18) { (500, 515, "\(3 + 14 * $0)") }
            )
        ),
        SyntheticPage(
            "line numbers beside one column",
            header + labelled(column(80, 500, 60, 40, "verse"), after: true, labels(stride(from: 4, to: 40, by: 5)) { (520, 532, "\($0 + 1)") })
        ),
        SyntheticPage(
            "dates beside entries",
            [Line(220, 30, 400, 40, "CHRONOLOGIE SOMMAIRE")] + labelled(
                (0..<36).map { Line(180, 80 + 14 * Double($0), 400 + 12 * Double($0 % 7), 90 + 14 * Double($0), "Thomas enseigne à Paris") },
                labels(stride(from: 0, to: 36, by: 2)) { (70, 130, "\(1230 + $0)-\(1231 + $0)") }
            )
        ),
        SyntheticPage(
            "chapter labels in the contents",
            labelled(
                (0..<9).flatMap { entry -> [Line] in
                    let y = 200 + 38 * Double(entry)
                    return [Line(170, y, 360, y + 10, "The Principle of Double"), Line(170, y + 13, 300, y + 23, "Effect and its cases")]
                },
                labels(stride(from: 0, to: 18, by: 2)) { (60, 140, "CHAPTER \($0 / 2 + 1)") }
            )
        ),
        SyntheticPage(
            "one column with a line read as two",
            header + column(60, 535, 60, 10, "a")
                + [Line(60, 180, 250, 190, "non temperantia laborum"), Line(280, 180, 535, 190, "pariatur eiusmod et")]
                + column(60, 535, 192, 25, "b")
        ),
        SyntheticPage(
            "folio and signature",
            [Line(200, 30, 400, 40, "PRAEFATIO EDITORIS"), Line(515, 30, 535, 40, "109")] + column(60, 535, 60, 40, "text")
                + [Line(60, 560, 200, 570, "Rome, 3 May"), Line(400, 560, 535, 570, "The Editor"), Line(290, 600, 310, 610, "B 2")]
        ),
        SyntheticPage("three boxes", [Line(60, 60, 200, 70, "one"), Line(300, 60, 400, 70, "two"), Line(60, 80, 200, 90, "three")]),
    ]

    private static func index(_ x: Double, _ name: String) -> [Line] {
        (0..<40).map { row in
            let y = 60 + 12 * Double(row)
            let end = row % 3 == 0 ? 210 : 90 + 25 * Double(row % 4)
            return Line(x + (row % 3 == 0 ? 0 : 12), y, x + end, y + 10, "\(name) entry, quoted, \(row + 20), \(row + 90)")
        }
    }

    private static func passages(_ x: Double) -> [Line] {
        (0..<45).flatMap { row -> [Line] in
            let y = 60 + 12 * Double(row)
            return [
                Line(x, y, x + 60, y + 10, "\(1094 + row) a \(row + 1)-\(row + 9)"),
                Line(x + 150, y, x + 220, y + 10, "I \(row + 2), \(row + 7); \(row + 20)"),
            ]
        }
    }

    /// Ten rows of an apparatus; two of three are broken in two at changing places.
    private static let fragments: [Line] = (0..<10).flatMap { row -> [Line] in
        let y = 520 + 9 * Double(row)
        let cuts = row % 3 == 2 ? [60, 535] : [60, 150 + 37 * Double(row * 5 % 7), 535]
        return zip(cuts, cuts.dropFirst()).map { Line($0, y, $1 - 4, y + 8, "om. codex Bg et ceteri") }
    }
}

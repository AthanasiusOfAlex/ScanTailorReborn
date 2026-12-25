import CoreGraphics
import CoreText
import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
@testable import ScanTailorCLI

/// Pages of real type (CoreText), 6 x 9 in at 300 dpi, paper 235.
private enum Sheet {
    static let width = 1800, height = 2700, paper = 235.0
    struct Line {
        var text: String; var x: Double; var top: Double; var pt: Double; var ink: Double
        var to: Double? = nil; var font = "Times New Roman"
        /// Whether it moves with the paper.
        var onPage = true
        /// 0: `x` is its left end, 0.5 its middle, 1 its right end.
        var anchor = 0.0
    }

    /// Words of random length, the same on every run.
    struct Words {
        private var state: UInt64
        init(_ seed: Int) { state = UInt64(truncatingIfNeeded: seed &* 6364136223846793005 &+ 1442695040888963407) }
        mutating func number(_ n: Int) -> Int { state = state &* 6364136223846793005 &+ 1442695040888963407; return Int((state >> 33) % UInt64(n)) }
        mutating func words(_ n: Int) -> String {
            (0..<n).map { _ in String((0..<(2 + number(9))).map { _ in Array("aeioutnrsldcmpvbgh")[number(18)] }) }.joined(separator: " ")
        }
    }

    /// How far the paper of scan `i` lies to the right of where it should: no two of twelve agree.
    static func shift(_ i: Int) -> Double { [0, 14, -10, 22, 6, -18, 30, -26, 10, -4, 18, -14][i % 12] }

    static func render(_ lines: [Line], shift: Double = 0) -> GrayscaleBuffer {
        var px = [UInt8](repeating: 0, count: width * height)
        px.withUnsafeMutableBytes { raw in
            let c = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            c.setFillColor(gray: paper / 255, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
            c.setBlendMode(.darken)
            for l in lines {
                let f = CTFontCreateWithName(l.font as CFString, l.pt * 300 / 72, nil)
                let a = NSAttributedString(string: l.text, attributes: [.init(kCTFontAttributeName as String): f, .init(kCTForegroundColorAttributeName as String): CGColor(gray: l.ink * paper / 255, alpha: 1)])
                var line = CTLineCreateWithAttributedString(a)
                if let to = l.to { line = CTLineCreateJustifiedLine(line, 1, to - l.x) ?? line }
                let wide = CTLineGetTypographicBounds(line, nil, nil, nil)
                c.textPosition = CGPoint(x: l.x - l.anchor * wide + (l.onPage ? shift : 0), y: Double(height) - l.top - l.pt * 300 / 72 * 0.8)
                CTLineDraw(line, c)
            }
        }
        var g = GrayscaleBuffer(width: width, height: height, dpi: 300, initialValue: 235)
        for i in px.indices { g.pixels[i] = px[i] }
        return g
    }

    static func body(_ page: Int, ink: Double = 0.1) -> [Line] {
        var random = Words(page)
        return (0..<35).map { Line(text: random.words(9), x: 250, top: 330 + Double($0) * 58, pt: 11, ink: ink, to: 1550) }
    }
    static func mark(_ ink: Double = 0.5) -> Line { Line(text: "Digitized by Google", x: 1050, top: 2470, pt: 12, ink: ink, font: "Helvetica", onPage: false) }
}

/// Light marks and print that the rule must tell apart (review H of session 9). Darkness as the rule measures it: an ink of
/// 0.35 is 0.43, 0.40 is 0.48, 0.45 is 0.53, 0.5 is 0.58.
@Suite("A light mark at the foot, and print on it or in its stead")
struct LightMarkAndPrintTests {
    private typealias T = RecurringLightMarksTests

    @Test("Light print that lies on the mark stays whole: red ink, a pale page number, a footnote as pale as the mark", arguments: [
        (0.32, 0.1, 0.5), (0.35, 0.1, 0.5), (0.45, 0.1, 0.5), (0.5, 0.1, 0.5), (0.35, 0.35, 0.6),
    ])
    func printOnTheMark(ink: Double, body: Double, mark: Double) async throws {
        var random = Sheet.Words(77)
        let number = Sheet.Line(text: "117", x: 1200, top: 2470, pt: 12, ink: ink)
        let note = Sheet.Line(text: random.words(13), x: 250, top: 2474, pt: 8, ink: ink, to: 1550)
        let above = Sheet.Line(text: "quippe propter gypsum physicum quaeque pagina reperitur", x: 250, top: 2440, pt: 9, ink: ink, to: 1550)
        func page(_ i: Int, marked: Bool) -> GrayscaleBuffer {
            Sheet.render(Sheet.body(i, ink: body) + (marked ? [Sheet.mark(mark)] : []) + ([2: [above], 4: [number], 7: [note]][i] ?? []), shift: Sheet.shift(i))
        }
        let pages = (0..<10).map { page($0, marked: true) }
        let run = try await T.run(pages), bare = try await T.run((0..<10).map { page($0, marked: false) }, keeps: true), all = try await T.run(pages, keeps: true)
        let foot = Rect2I(x: 0, y: 2420, width: Sheet.width, height: 280)
        for n in 1...10 {
            let left = run.output.cleanedBitmapsAtProcessingDPI[n - 1].cropped(to: foot), print = bare.output.cleanedBitmapsAtProcessingDPI[n - 1].cropped(to: foot)
            if [3, 5, 8].contains(n) {
                let was = all.output.cleanedBitmapsAtProcessingDPI[n - 1].cropped(to: foot)
                let kept = print.bitwiseAnd(left).countBlackPixels(), there = print.bitwiseAnd(was).countBlackPixels()
                #expect(there > 400)
                #expect(kept == there, "page \(n): \(kept) of \(there) pixels of print left")
            } else {
                #expect(left.countBlackPixels() == 0, "page \(n): the mark is gone")
            }
        }
        // The scans that kept the mark for the sake of the print are named.
        #expect(run.manifest.leftOutMarks?.map(\.scans) == [[1, 2, 4, 6, 7, 9, 10]])
        #expect(run.manifest.keptLightMarks?.map(\.scans) == [[3, 5, 8]])
        let line: String = ScanTailorCLI.formatKeptLightMarks(run.manifest) ?? ""
        #expect(line.hasPrefix("Kept: the light mark at the foot of scans 3, 5, 8. Other ink runs into it there"), "\(line)")
        #expect(ScanTailorCLI.formatReviewSummary(run.manifest)?.contains(line) == true)
    }

    @Test("A small light figure or letter that lies between the letters of the mark, or on them, stays whole", arguments: [0.4, 0.45, 0.5])
    func smallPrintInTheMark(ink: Double) async throws {
        // Page number and signature as they stand on the page, before it lies where it does on the glass.
        let print: [Int: Sheet.Line] = [
            2: .init(text: "1", x: 1295, top: 2478, pt: 9, ink: ink), 3: .init(text: "73", x: 1320, top: 2478, pt: 7.5, ink: ink),
            5: .init(text: "B", x: 1380, top: 2478, pt: 9, ink: ink), 6: .init(text: "B", x: 1300, top: 2478, pt: 7.5, ink: ink),
        ]
        func pages(_ marked: Bool) -> [GrayscaleBuffer] {
            (0..<10).map { Sheet.render(Sheet.body($0) + (marked ? [Sheet.mark()] : []) + (print[$0].map { [$0] } ?? []), shift: Sheet.shift($0)) }
        }
        let run = try await T.run(pages(true)), bare = try await T.run(pages(false), keeps: true)
        let foot = Rect2I(x: 0, y: 2420, width: Sheet.width, height: 280)
        for i in print.keys.sorted() {
            let there = bare.output.cleanedBitmapsAtProcessingDPI[i].cropped(to: foot)
            let kept = there.bitwiseAnd(run.output.cleanedBitmapsAtProcessingDPI[i].cropped(to: foot)).countBlackPixels()
            #expect(there.countBlackPixels() > 50)
            #expect(kept >= there.countBlackPixels() - 5, "page \(i + 1): \(kept) of \(there.countBlackPixels())")
        }
        #expect(run.manifest.keptLightMarks?.map(\.scans) == [[3, 4, 6, 7]])
        #expect(run.manifest.leftOutMarks?.map(\.scans) == [[1, 2, 5, 8, 9, 10]])
    }

    @Test("A dark note in a type of fine hairlines through the mark keeps them: without them a c reads r")
    func hairlinesThroughTheMark() async throws {
        let note = Sheet.Line(text: "ordo causa fidei motus culpa lex deus", x: 900, top: 2470, pt: 7, ink: 0.3, font: "Didot")
        func pages(_ marked: Bool) -> [GrayscaleBuffer] {
            (0..<10).map { Sheet.render(Sheet.body($0) + (marked ? [Sheet.mark()] : []) + ($0 == 4 ? [note] : []), shift: Sheet.shift($0)) }
        }
        let run = try await T.run(pages(true)), bare = try await T.run(pages(false), keeps: true)
        let foot = Rect2I(x: 0, y: 2420, width: Sheet.width, height: 280)
        let there = bare.output.cleanedBitmapsAtProcessingDPI[4].cropped(to: foot)
        let kept = there.bitwiseAnd(run.output.cleanedBitmapsAtProcessingDPI[4].cropped(to: foot)).countBlackPixels()
        // (Beside the mark the hairlines come out a pixel thinner here and there.)
        #expect(kept * 100 >= there.countBlackPixels() * 98, "\(kept) of \(there.countBlackPixels())")
        #expect(run.manifest.keptLightMarks?.map(\.scans) == [[5]])
        #expect(run.manifest.leftOutMarks?.map(\.scans) == [[1, 2, 3, 4, 6, 7, 8, 9, 10]])
    }

    @Test("Scans on which the mark is a little darker than on the others, and from which it is left out, are not said to keep it")
    func darkerOnSomeScans() async throws {
        let ink = [0.5, 0.41, 0.5, 0.41, 0.52, 0.41, 0.5, 0.41, 0.5, 0.52, 0.41, 0.5]
        let run = try await T.run(ink.indices.map { Sheet.render(Sheet.body($0) + [Sheet.mark(ink[$0])], shift: Sheet.shift($0)) })
        #expect(run.manifest.leftOutMarks?.map(\.scans) == [Array(1...12)])
        #expect(run.manifest.keptLightMarks == nil)
    }

    @Test("A pencil line across the mark, as light as the mark, stays whole")
    func pencilLine() async throws {
        let line = Sheet.Line(text: "\u{2014}\u{2014}\u{2014}\u{2014}\u{2014}\u{2014}", x: 1000, top: 2438, pt: 24, ink: 0.45)
        func pages(_ marked: Bool) -> [GrayscaleBuffer] {
            (0..<10).map { Sheet.render(Sheet.body($0) + (marked ? [Sheet.mark()] : []) + ($0 == 6 ? [line] : []), shift: Sheet.shift($0)) }
        }
        let run = try await T.run(pages(true)), bare = try await T.run(pages(false), keeps: true)
        let foot = Rect2I(x: 0, y: 2420, width: Sheet.width, height: 280)
        let print = bare.output.cleanedBitmapsAtProcessingDPI[6].cropped(to: foot)
        let kept = print.bitwiseAnd(run.output.cleanedBitmapsAtProcessingDPI[6].cropped(to: foot)).countBlackPixels()
        #expect(print.countBlackPixels() > 2000)
        #expect(kept >= print.countBlackPixels() - 10, "\(kept) of \(print.countBlackPixels())")
        #expect(run.ink(6, foot) == 0)
        #expect(run.manifest.keptLightMarks?.map(\.scans) == [[7]])
    }

    @Test("A constant grey foot line of a file that was never scanned stays under centred verse and text set flush right", arguments: [0.5, 1.0], [1, 3])
    func raggedPages(anchor: Double, book: Int) async throws {
        var random = Sheet.Words(book * 1000 + 12)
        let foot = Sheet.Line(text: "© 2015 Blackwell Publishing Ltd. All rights reserved.", x: 900, top: 2470, pt: 8, ink: 0.5, font: "Helvetica", anchor: 0.5)
        let pages = (0..<12).map { _ -> GrayscaleBuffer in
            Sheet.render((0..<28).map { n in
                Sheet.Line(text: random.words(4 + random.number(3)), x: anchor == 1 ? 1550 : 900, top: 330 + Double(n) * 66, pt: 11, ink: 0.1, anchor: anchor)
            } + [foot])
        }
        let run = try await T.run(pages)
        #expect(run.manifest.leftOutMarks == nil, "\(run.manifest.leftOutMarks ?? [])")
        for page in 1...12 { #expect(run.ink(page, Rect2I(x: 0, y: 2440, width: Sheet.width, height: 200)) > 2000, "page \(page)") }
    }

    @Test("A whole book with too few pages of text is not told to run the whole book")
    func wholeBookOfPlates() async throws {
        let run = try await T.run((0..<8).map { i in
            Sheet.render((i < 3 ? Sheet.body(i) : (0..<24).map { Sheet.Line(text: "TABULA \(i)", x: 900, top: 500 + Double($0) * 70, pt: 14, ink: 0.1, anchor: 0.5) }) + [Sheet.mark()], shift: Sheet.shift(i))
        })
        let line: String = ScanTailorCLI.formatKeptLightMarks(run.manifest) ?? ""
        #expect(line.contains("too few scans"), "\(line)")
        #expect(!line.contains("whole book"), "\(line)")
    }

    @Test("A mark a little too dark to go stays, and is named; the same line on pages that stand still, or moving with its page, is print")
    func markTooDarkToGo() async throws {
        let shifted = try await T.run((0..<10).map { Sheet.render(Sheet.body($0) + [Sheet.mark(0.44)], shift: Sheet.shift($0)) })
        #expect(shifted.manifest.leftOutMarks == nil)
        #expect(shifted.manifest.keptLightMarks?.map(\.scans) == [Array(1...10)])
        let line: String = ScanTailorCLI.formatKeptLightMarks(shifted.manifest) ?? ""
        #expect(line.hasPrefix("Kept: a grey mark recurs at one place of 10 scans, at the foot") && line.contains(#""s1": { "erase": [["#), "\(line)")
        let still = try await T.run((0..<10).map { Sheet.render(Sheet.body($0) + [Sheet.mark(0.44)]) })
        var printed = Sheet.mark(0.44)
        printed.onPage = true
        let moving = try await T.run((0..<10).map { Sheet.render(Sheet.body($0) + [printed], shift: Sheet.shift($0)) })
        #expect(still.manifest.keptLightMarks == nil && moving.manifest.keptLightMarks == nil)
    }

    @Test("Smaller scans of the file on which the mark stands at another place from the left keep it, and are named")
    func scansOfTwoSizes() async throws {
        // The even scans are 350 px narrower and 600 px less tall; the mark keeps its distance from the right edge and the foot.
        let pages = (0..<12).map { i -> GrayscaleBuffer in
            guard i % 2 == 1 else { return Sheet.render(Sheet.body(i) + [Sheet.mark()], shift: Sheet.shift(i)) }
            let page = Sheet.render(Sheet.body(i).dropFirst(5).map { var line = $0; line.x += 350; line.to = 1550; return line } + [Sheet.mark()], shift: Sheet.shift(i))
            var small = GrayscaleBuffer(width: Sheet.width - 350, height: Sheet.height - 600, dpi: 300, initialValue: 235)
            for y in 0..<small.height { for x in 0..<small.width { small.pixels[y * small.width + x] = page.pixels[(y + 600) * Sheet.width + x + 350] } }
            return small
        }
        let run = try await T.run(pages)
        #expect(run.manifest.leftOutMarks?.map(\.scans) == [[1, 3, 5, 7, 9, 11]])
        #expect(run.manifest.keptLightMarks?.map(\.scans) == [[2, 4, 6, 8, 10, 12]])
        let line: String = ScanTailorCLI.formatKeptLightMarks(run.manifest) ?? ""
        #expect(line.hasPrefix("Kept: the light mark at the foot of scans 2, 4, 6, 8, 10, 12. It was left out of other scans"), "\(line)")
        // The rectangle it names takes the mark off that scan.
        let from = try #require(line.range(of: #""s2": { "erase": [["#)), end = try #require(line.range(of: "]] }", range: from.upperBound..<line.endIndex))
        let erased = try await T.run(pages, json: "{ \"pages\": { \(line[from.lowerBound..<end.upperBound]) } }")
        let foot = Rect2I(x: 0, y: 1850, width: 1450, height: 250)
        #expect(erased.ink(2, foot) == 0 && erased.ink(4, foot) > 2000)
    }
}

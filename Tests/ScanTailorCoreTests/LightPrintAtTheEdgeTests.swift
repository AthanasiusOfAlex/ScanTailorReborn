import CoreGraphics
import CoreText
import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend
@testable import ScanTailorCLI

/// Pages of real type (Times, set with CoreText), 6 x 9 in at 300 dpi, paper 235.
private enum TypePage {
    static let width = 1800, height = 2700, paper = 235.0
    struct Line { var text: String; var x: Double; var top: Double; var pt: Double; var ink: Double; var justifyTo: Double? = nil; var font = "Times New Roman"; var onPage = true }

    static let words = "ecclesia fidei sacramentum gratia homo deus veritas iustitia caritas natura persona actus potentia finis bonum malum lex ratio voluntas intellectus anima corpus substantia accidens forma materia causa effectus motus tempus locus ordo virtus peccatum poena culpa".split(separator: " ").map(String.init)
    static func words(_ seed: Int, _ n: Int) -> String { (0..<n).map { words[(seed * 7919 + $0 * 31 + $0 * $0 * (seed + 3)) % words.count] }.joined(separator: " ") }

    /// How far the paper of scan `i` lies to the right of where it should, in pixels: no two scans of twelve agree.
    static func shift(_ i: Int) -> Double { [0, 14, -10, 22, 6, -18, 30, -26, 10, -4, 18, -14][i % 12] }

    /// `dpi`: the resolution the page was scanned at (it is then enlarged to 300 dpi, as the tool does). `shift` and `tilt`
    /// (degrees, about the middle): how the paper lies on the glass; lines that are not `onPage` stay in the frame.
    static func render(_ lines: [Line], boxes: [(Rect2I, UInt8)] = [], scannedAt dpi: Int = 300, shift: Double = 0, tilt: Double = 0) -> GrayscaleBuffer {
        func draw(_ w: Int, _ h: Int, _ body: (CGContext) -> Void) -> [UInt8] {
            var px = [UInt8](repeating: 0, count: w * h)
            px.withUnsafeMutableBytes { raw in
                let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
                body(c)
            }
            return px
        }
        let k = Double(dpi) / 300, w = Int(Double(width) * k), h = Int(Double(height) * k)
        var px = draw(w, h) { c in
            c.setFillColor(gray: paper / 255, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.scaleBy(x: k, y: k)
            for (r, v) in boxes { c.setFillColor(gray: Double(v) / 255, alpha: 1); c.fill(CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height)) }
            for l in lines {
                let f = CTFontCreateWithName(l.font as CFString, l.pt * 300 / 72, nil)
                let a = NSAttributedString(string: l.text, attributes: [.init(kCTFontAttributeName as String): f, .init(kCTForegroundColorAttributeName as String): CGColor(gray: l.ink * paper / 255, alpha: 1)])
                var line = CTLineCreateWithAttributedString(a)
                if let to = l.justifyTo { line = CTLineCreateJustifiedLine(line, 1, to - l.x) ?? line }
                c.saveGState()
                if l.onPage {
                    c.translateBy(x: Double(width) / 2 + shift, y: Double(height) / 2)
                    c.rotate(by: tilt * .pi / 180)
                    c.translateBy(x: -Double(width) / 2, y: -Double(height) / 2)
                }
                c.textPosition = CGPoint(x: l.x, y: Double(height) - l.top - l.pt * 300 / 72 * 0.8)
                CTLineDraw(line, c)
                c.restoreGState()
            }
        }
        if dpi != 300 {
            let small = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0), provider: CGDataProvider(data: Data(px) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
            px = draw(width, height) { c in c.interpolationQuality = .high; c.draw(small, in: CGRect(x: 0, y: 0, width: width, height: height)) }
        }
        var g = GrayscaleBuffer(width: width, height: height, dpi: 300, initialValue: 235)
        for i in px.indices { g.pixels[i] = px[i] }
        return g
    }

    /// The body: 11 pt, from `top` to `bottom`.
    static func body(_ page: Int, from top: Double = 330, to bottom: Double = 2350, ink: Double = 0.1) -> [Line] {
        stride(from: top, to: bottom, by: 58).enumerated().map { n, y in
            Line(text: words(page * 50 + n, 9), x: 250, top: y, pt: 11, ink: ink, justifyTo: 1550)
        }
    }
}

/// Print that is light, stands at the head or the foot and recurs there is not a watermark (review C of session 9).
/// Darkness as the rule measures it: an `ink` of 0.32 is 0.40, 0.38 is 0.46, 0.42 is 0.50, 0.45 is 0.53, 0.5 is 0.58 (the
/// marks of lugo.1893 and vasquez.1614 are at 0.58 to 0.65).
@Suite("Light print at the head or the foot of the scans is kept")
struct LightPrintAtTheEdgeTests {
    private typealias L = TypePage.Line
    static let head = Rect2I(x: 200, y: 130, width: 1400, height: 110), foot = Rect2I(x: 200, y: 2440, width: 1400, height: 110)

    /// Runs the book, and each of its pages alone (nothing is learned from one scan): no ink of `zone` may be missing.
    /// With `paperMoves` the text lies elsewhere on every scan while the light line keeps its place, as a watermark does.
    private func expectKept(_ scans: Int, boxes: [(Rect2I, UInt8)] = [], dpi: Int = 300, zone: Rect2I, paperMoves: Bool = true, _ lines: (Int) -> [L]) async throws {
        let pages = (0..<scans).map { i in
            TypePage.render(lines(i).map { var l = $0; l.onPage = l.pt == 11; return l }, boxes: boxes, scannedAt: dpi, shift: paperMoves ? TypePage.shift(i) : 0)
        }
        let run = try await RecurringLightMarksTests.run(pages)
        #expect(run.manifest.leftOutMarks == nil, "\(run.manifest.leftOutMarks ?? [])")
        for i in [0, scans - 1] {
            let alone = try await RecurringLightMarksTests.run([pages[i]])
            let kept = run.ink(i + 1, zone), all = alone.ink(1, zone)
            #expect(all > 2000)
            #expect(kept == all, "scan \(i + 1): \(kept) of \(all) pixels of ink left")
        }
    }

    @Test("Ten different lines of small light type, each set to the full measure at the foot of its page", arguments: [false, true])
    func fullMeasureLines(paperMoves: Bool) async throws {
        try await expectKept(10, zone: Self.foot, paperMoves: paperMoves) {
            TypePage.body($0) + [L(text: TypePage.words($0 + 900, 14), x: 250, top: 2470, pt: 8, ink: 0.42, justifyTo: 1550)]
        }
    }

    @Test("A light head over a light rule: the chapter and the page number change, the width does not")
    func headOverRule() async throws {
        try await expectKept(12, boxes: [(Rect2I(x: 250, y: 212, width: 1300, height: 4), 110)], zone: Self.head) {
            TypePage.body($0) + [
                L(text: TypePage.words($0 / 2 + 5, 3), x: 600, top: 168, pt: 10, ink: 0.45),
                L(text: "\(110 + $0 * 7)", x: 1470, top: 168, pt: 10, ink: 0.45),
            ]
        }
    }

    @Test("A light running foot that ends in the page number", arguments: [false, true])
    func footWithPageNumber(paperMoves: Bool) async throws {
        try await expectKept(10, zone: Self.foot, paperMoves: paperMoves) {
            TypePage.body($0) + [L(text: "Journal of Theology 45 (2003) p. \(110 + $0 * 7)", x: 500, top: 2470, pt: 8, ink: 0.5, font: "Helvetica")]
        }
    }

    @Test("A running head in red ink (0.41 to 0.53 of the paper in the grey page), the same words on every page", arguments: [0.32, 0.38, 0.45])
    func redHead(ink: Double) async throws {
        try await expectKept(10, zone: Self.head) { TypePage.body($0) + [L(text: "PROPRIUM DE TEMPORE", x: 600, top: 160, pt: 10, ink: ink)] }
    }

    @Test("A light line at the head is never learned, not even one as light as a watermark", arguments: [0.5, 0.58])
    func headMark(ink: Double) async throws {
        try await expectKept(10, zone: Self.head) { TypePage.body($0) + [L(text: "Digitized by Google", x: 1050, top: 160, pt: 12, ink: ink, font: "Helvetica")] }
    }

    @Test("A running foot in red ink, the same words on every page", arguments: [0.32, 0.38, 0.45])
    func redFoot(ink: Double) async throws {
        try await expectKept(10, zone: Self.foot) { TypePage.body($0) + [L(text: "PROPRIUM DE TEMPORE", x: 600, top: 2470, pt: 10, ink: ink)] }
    }

    /// A constant copyright line, as light as a watermark.
    private static let copyright = L(text: "© 2003 Blackwell Publishing Ltd. All rights reserved.", x: 560, top: 2470, pt: 8, ink: 0.5, font: "Helvetica")

    @Test("A grey line at the foot that moves with the text is print", arguments: [0.12, 0.2, 1])
    func greyFootMovesWithTheText(share: Double) async throws {
        let pages = (0..<10).map { TypePage.render(TypePage.body($0) + [Self.copyright], shift: TypePage.shift($0) * share) }
        let run = try await RecurringLightMarksTests.run(pages)
        #expect(run.manifest.leftOutMarks == nil)
        for i in 0..<10 {
            let alone = try await RecurringLightMarksTests.run([pages[i]])
            #expect(run.ink(i + 1, Self.foot) == alone.ink(1, Self.foot), "scan \(i + 1)")
        }
    }

    @Test("A grey line at the foot that tilts with the page is print; one that stands upright under tilted pages goes")
    func greyFootTiltsWithThePage() async throws {
        for onPage in [true, false] {
            let pages = (0..<10).map { i in
                var line = Self.copyright
                line.onPage = onPage
                return TypePage.render(TypePage.body(i) + [line], shift: onPage ? 0 : TypePage.shift(i), tilt: [0.5, -0.5, 0.3, -0.3, 0.7, -0.7, 0.4, -0.4, 0.6, -0.6][i])
            }
            let run = try await RecurringLightMarksTests.run(pages)
            if onPage {
                #expect(run.manifest.leftOutMarks == nil)
                for page in 1...10 { #expect(run.ink(page, Self.foot) > 2000, "page \(page)") }
            } else {
                #expect(run.manifest.leftOutMarks?.first?.scans == Array(1...10))
                for page in 1...10 { #expect(run.ink(page, Self.foot) < 100, "page \(page): \(run.ink(page, Self.foot))") }
            }
        }
    }

    @Test("Where the page stands still under a constant grey line, the line stays, and the run says how to erase it")
    func greyFootOnStillPages() async throws {
        let pages = (0..<10).map { TypePage.render(TypePage.body($0) + [Self.copyright]) }
        let run = try await RecurringLightMarksTests.run(pages)
        #expect(run.manifest.leftOutMarks == nil)
        for page in 1...10 { #expect(run.ink(page, Self.foot) > 2000, "page \(page)") }
        let kept = run.manifest.keptLightMarks ?? []
        #expect(kept.count == 1 && kept.first?.scans == Array(1...10) && kept.first?.reason == .pageStandsStill, "\(kept)")
        let line: String = ScanTailorCLI.formatKeptLightMarks(run.manifest) ?? ""
        #expect(line.hasPrefix("Kept: a light line recurs at the foot of 10 scans"), "\(line)")
        #expect(line.contains(#""s1": { "erase": [["#), "\(line)")
        #expect(ScanTailorCLI.formatReviewSummary(run.manifest)?.contains(line) == true)
        #expect(ScanTailorCLI.formatPageTable(run.manifest).contains(line))
        let stored = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONEncoder().encode(run.manifest))
        #expect(stored.keptLightMarks == run.manifest.keptLightMarks)

        // The rectangle it names takes the line off that scan.
        let from = try #require(line.range(of: #""s1": { "erase": [["#)), end = try #require(line.range(of: "]] }", range: from.upperBound..<line.endIndex))
        let erased = try await RecurringLightMarksTests.run(pages, json: "{ \"pages\": { \(line[from.lowerBound..<end.upperBound]) } }")
        #expect(erased.ink(1, Self.foot) == 0)
        #expect(erased.ink(2, Self.foot) > 2000)
    }

    @Test("In a run of a part of the book a light line on two scans of eight is reported; in the whole book it is not")
    func partOfTheBook() throws {
        typealias T = RecurringLightMarksTests
        let pages = (0..<8).map { i -> RecurringLightMarks.Page in
            let gray = T.page(i < 2 ? T.marked() : [], dx: T.shift(i))
            var cleaned = BinaryBitmap(width: T.width, height: T.height, initialBlack: false)
            for y in 0..<T.height { for x in 0..<T.width where gray.pixels[y * T.width + x] < 190 { cleaned.setPixel(x: x, y: y, isBlack: true) } }
            return RecurringLightMarks.Page(
                side: .single, size: Size2I(width: T.width, height: T.height), skewDegrees: 0, clusters: i < 2 ? [T.mark] : [], cleaned: cleaned,
                grey: EdgeInkGrey.measure(cleaned, gray: gray, dpi: 300)!, foot: ScanFoot.measure(gray, dpi: 300)!,
                textBlock: Rect2I(x: 200 + T.shift(i), y: 160, width: 800, height: 1120), content: [])
        }
        let part = RecurringLightMarks.learn(from: pages, dpi: 300, isPart: true)
        #expect(part.marks.isEmpty)
        #expect(part.kept.map(\.reason) == [.tooFewScans])
        #expect(part.kept.first?.places.map(\.page) == [0, 1])
        let whole = RecurringLightMarks.learn(from: pages, dpi: 300, isPart: false)
        #expect(whole.marks.isEmpty && whole.kept.isEmpty)
    }

    @Test("Of too few scans nothing is learned, and the run says so; the switch says nothing", arguments: [1, 2, 4])
    func tooFewScans(scans: Int) async throws {
        var mark = L(text: "Digitized by Google", x: 1050, top: 2470, pt: 12, ink: 0.5, font: "Helvetica")
        mark.onPage = false
        let pages = (0..<scans).map { TypePage.render(TypePage.body($0) + [mark], shift: TypePage.shift($0)) }
        let run = try await RecurringLightMarksTests.run(pages)
        #expect(run.manifest.leftOutMarks == nil)
        for page in 1...scans { #expect(run.ink(page, Self.foot) > 2000) }
        #expect(run.manifest.keptLightMarks?.first?.reason == .tooFewScans)
        let line: String = ScanTailorCLI.formatKeptLightMarks(run.manifest) ?? ""
        #expect(line.contains("too few scans"), "\(line)")
        let told = try await RecurringLightMarksTests.run(pages, keeps: true)
        #expect(told.manifest.keptLightMarks == nil)
        let plain = try await RecurringLightMarksTests.run((0..<scans).map { TypePage.render(TypePage.body($0)) })
        #expect(plain.manifest.keptLightMarks == nil)
    }

    @Test("A pale book with a dark engraving on every page: the head is as pale as the text")
    func paleBookWithEngravings() async throws {
        let lines = (0..<160).map { (Rect2I(x: 300 + $0 * 7, y: 400, width: 3, height: 1300), UInt8(20)) }
        try await expectKept(8, boxes: lines, zone: Self.head) {
            TypePage.body($0, from: 1800, ink: 0.35) + [L(text: "PROPRIUM DE TEMPORE", x: 600, top: 160, pt: 10, ink: 0.35)]
        }
    }

    @Test("Black print in small type, scanned at 100 dpi")
    func smallTypeAtLowResolution() async throws {
        try await expectKept(10, dpi: 100, zone: Self.foot) {
            TypePage.body($0) + [L(text: "Pontificia Universitas - Romae MCMXX", x: 600, top: 2470, pt: 5.5, ink: 0.1)]
        }
    }

    @Test("A page with nothing but the mark, a pen stroke at its place and a hairline or a blot is listed for the stroke", arguments: [
        Rect2I(x: 500, y: 700, width: 120, height: 2), Rect2I(x: 500, y: 700, width: 14, height: 12),
    ])
    func strokeOnAnEmptyPage(speck: Rect2I) async throws {
        typealias T = RecurringLightMarksTests
        let run = try await T.run((0..<10).map { i -> GrayscaleBuffer in
            guard i == 4 else { return T.page(T.marked(), dx: T.shift(i)) }
            var gray = GrayscaleBuffer(width: T.width, height: T.height, dpi: 300, initialValue: 235)
            for (r, value) in T.marked() + T.slant.map({ ($0, UInt8(20)) }) + [(speck, UInt8(40))] {
                for y in r.minY..<r.maxY { for x in r.minX..<r.maxX { gray.pixels[y * T.width + x] = value } }
            }
            return gray
        })
        #expect(run.manifest.pages[4].leftOutMarkBoxes?.count == 1)
        #expect(ScanTailorCLI.reviewFindings(run.manifest).contains { $0.page == 5 }, "the stroke is not drawn, and nothing says so")
    }

    @Test("A light line of print that stands on some scans where the others have the watermark", arguments: [0.5, 0.42])
    func otherLineAtThePlace(ink: Double) async throws {
        // A notice of the full measure on the even scans; on the odd ones a line of small type of their own.
        let pages = (0..<12).map { i in
            TypePage.render(TypePage.body(i) + [L(text: i % 2 == 0 ? TypePage.words(3, 14) : TypePage.words(i + 910, 14), x: 250, top: 2470, pt: 8, ink: i % 2 == 0 ? 0.5 : ink, justifyTo: 1550, onPage: false)], shift: TypePage.shift(i))
        }
        let run = try await RecurringLightMarksTests.run(pages)
        for i in [1, 3, 5, 7, 9, 11] {
            let alone = try await RecurringLightMarksTests.run([pages[i]])
            let kept = run.ink(i + 1, Self.foot), all = alone.ink(1, Self.foot)
            #expect(kept == all, "scan \(i + 1): \(kept) of \(all) pixels of ink left; learned \(run.manifest.leftOutMarks ?? [])")
        }
    }

    @Test("A watermark of real type still goes")
    func watermarkGoes() async throws {
        let run = try await RecurringLightMarksTests.run((0..<10).map {
            TypePage.render(
                TypePage.body($0) + [L(text: "Digitized by Google", x: 1050, top: 2470, pt: 12, ink: 0.5, font: "Helvetica", onPage: false)],
                shift: TypePage.shift($0))
        })
        #expect(run.manifest.leftOutMarks?.first?.scans == Array(1...10))
        #expect(run.manifest.keptLightMarks == nil)
        for page in 1...10 { #expect(run.ink(page, Self.foot) == 0) }
    }
}

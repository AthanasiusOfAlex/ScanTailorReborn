import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend
@testable import ScanTailorCLI

/// What an independent review of the tints found: print that `--tint halftone` must not take away, and paper that is no tint.
@Suite("Printed tints: what must stay")
struct TintReviewTests {
    typealias T = TintTests

    /// A shaded box (212) on paper 245, with type of `value` in its upper left corner.
    static func box(type value: UInt8, strokes: Bool = true) -> GrayscaleBuffer {
        var page = T.page(width: 3000, height: 2600, paper: 245)
        T.fill(&page, Rect2I(x: 400, y: 600, width: 2100, height: 900), 212, grain: 6)
        if strokes { T.type(&page, in: Rect2I(x: 520, y: 700, width: 330, height: 130), value: value) }
        T.type(&page, in: Rect2I(x: 400, y: 1800, width: 2100, height: 500))
        return page
    }

    @Test("Grey type on a shaded box stays", arguments: [UInt8(30), 90, 110, 125, 140])
    func keepsGreyTypeOnATint(value: UInt8) throws {
        let page = Self.box(type: value)
        let ink = T.threshold(page)
        let place = Rect2I(x: 500, y: 690, width: 370, height: 160)
        let before = ink.cropped(to: place).countBlackPixels()
        #expect(before > 1000, "the threshold draws it")
        let (layer, print) = try #require(TintDetector().detect(in: page, ink: ink))
        #expect(print.cropped(to: place).countBlackPixels() == before)
        #expect(layer.regions.count == 1 && layer.regions[0].holdsPrint)
        #expect(layer.mask.bitwiseAnd(print).countBlackPixels() == 0)
    }

    @Test("Hairlines, points and a grey figure on a shaded box stay")
    func keepsSmallPrintOnATint() throws {
        var page = Self.box(type: 0, strokes: false)
        let marks = [Rect2I(x: 700, y: 800, width: 300, height: 3), Rect2I(x: 700, y: 900, width: 8, height: 8),
                     Rect2I(x: 1200, y: 800, width: 10, height: 200), Rect2I(x: 1500, y: 800, width: 40, height: 40)]
        for mark in marks { T.fill(&page, mark, 115) }
        let ink = T.threshold(page)
        let (_, print) = try #require(TintDetector().detect(in: page, ink: ink))
        for mark in marks {
            #expect(ink.cropped(to: mark).countBlackPixels() > 0, "the threshold draws it")
            let same = print.cropped(to: mark) == ink.cropped(to: mark)
            #expect(same, "\(mark)")
        }
    }

    @Test("A pale or coloured heading that the threshold draws solid stays solid type", arguments: [UInt8(150), 165])
    func keepsAPaleHeading(value: UInt8) async throws {
        var page = T.page(width: 3000, height: 2600, paper: 245)
        // Letters of about 28 pt bold: stems 40 px, 170 px high.
        var letters: [Rect2I] = []
        for i in 0..<8 {
            let x = 400 + 190 * i
            letters += [Rect2I(x: x, y: 400, width: 40, height: 170), Rect2I(x: x + 90, y: 400, width: 40, height: 170), Rect2I(x: x, y: 465, width: 130, height: 38)]
        }
        for r in letters { T.fill(&page, r, value) }
        T.type(&page, in: Rect2I(x: 400, y: 800, width: 2100, height: 1500))
        let ink = T.threshold(page)
        for r in letters { #expect(T.share(ink, r) > 0.9, "the threshold draws it") }
        if let found = TintDetector().detect(in: page, ink: ink) {
            #expect(found.layer.mask.countBlackPixels() == 0)
            let same = found.print == ink   // a failed comparison in #expect would print both bitmaps
            #expect(same)
        }
        let off = try await T.run(page, tint: .off), half = try await T.run(page, tint: .halftone)
        #expect(T.samePages(off, half))
    }

    @Test("A flat grey strip near the edge of the scan is no print and moves nothing", arguments: [
        Rect2I(x: 30, y: 300, width: 60, height: 2000), Rect2I(x: 200, y: 2480, width: 2600, height: 70), Rect2I(x: 2850, y: 200, width: 90, height: 2200),
    ])
    func ignoresStripsAtTheEdge(strip: Rect2I) async throws {
        var page = T.page(width: 3000, height: 2600, paper: 245)
        T.fill(&page, strip, 205)
        T.type(&page, in: Rect2I(x: 400, y: 400, width: 2100, height: 1800))
        let off = try await T.run(page, tint: .off), half = try await T.run(page, tint: .halftone)
        #expect(off.manifest.pages[0].layoutPlan.canvasSize == half.manifest.pages[0].layoutPlan.canvasSize)
        #expect(T.samePages(off, half))
    }

    @Test("A small sheet of toned paper on a white bed is the paper, no tint")
    func takesASheetForPaper() async throws {
        var page = T.page(width: 3000, height: 4200, paper: 255)
        T.fill(&page, Rect2I(x: 600, y: 700, width: 1800, height: 2700), 220, grain: 6)
        T.type(&page, in: Rect2I(x: 1000, y: 1200, width: 1000, height: 130))   // a title page
        T.type(&page, in: Rect2I(x: 1200, y: 3000, width: 500, height: 130))
        let off = try await T.run(page, tint: .off), half = try await T.run(page, tint: .halftone)
        #expect(off.manifest.pages[0].layoutPlan.canvasSize == half.manifest.pages[0].layoutPlan.canvasSize)
        #expect(T.samePages(off, half))
    }

    @Test("A shaded box full of ordinary thin type is found")
    func findsABoxWithThinType() throws {
        var page = Self.box(type: 0, strokes: false)
        for y in 0..<6 { for x in 0..<34 {   // stems of 5 px, thin strokes of 3
            T.fill(&page, Rect2I(x: 480 + 56 * x, y: 680 + 125 * y, width: 5, height: 50), 60)
            T.fill(&page, Rect2I(x: 480 + 56 * x, y: 700 + 125 * y, width: 30, height: 3), 90)
        } }
        let ink = T.threshold(page)
        let (layer, print) = try #require(TintDetector().detect(in: page, ink: ink))
        #expect(layer.regions.count == 1 && layer.regions[0].holdsPrint)
        let inside = Rect2I(x: 430, y: 630, width: 2040, height: 840)
        let same = print.cropped(to: inside) == ink.cropped(to: inside)
        #expect(same)
    }

    @Test("The rules between shaded rows of a table stay")
    func keepsRulesBetweenShadedRows() throws {
        var page = T.page(width: 3000, height: 2600, paper: 245)
        for row in 0..<6 {
            if row % 2 == 0 { T.fill(&page, Rect2I(x: 400, y: 600 + 130 * row, width: 2100, height: 130), 215) }
            T.fill(&page, Rect2I(x: 400, y: 600 + 130 * row, width: 2100, height: 4), 70)
        }
        T.type(&page, in: Rect2I(x: 400, y: 1700, width: 2100, height: 600))
        let ink = T.threshold(page)
        let (_, print) = try #require(TintDetector().detect(in: page, ink: ink))
        for row in 0..<6 {
            let rule = Rect2I(x: 450, y: 598 + 130 * row, width: 2000, height: 8)
            #expect(print.cropped(to: rule).countBlackPixels() * 10 >= ink.cropped(to: rule).countBlackPixels() * 9, "row \(row)")
        }
    }

    // MARK: - What is found and not drawn is named

    /// A page of type with one flat grey area.
    static func page(with area: Rect2I, _ value: UInt8, typeOnIt: UInt8? = nil) -> GrayscaleBuffer {
        var page = T.page(width: 3000, height: 4200, paper: 245)
        T.type(&page, in: Rect2I(x: 400, y: 1700, width: 2100, height: 1900))
        T.fill(&page, area, value, grain: 4)
        if let typeOnIt { T.type(&page, in: Rect2I(x: area.minX + 80, y: area.minY + 80, width: area.width - 160, height: area.height - 120), value: typeOnIt) }
        return page
    }

    /// A page with an area that is darker at its left end than at its right one.
    static func shaded(_ area: Rect2I, from: Int, to: Int) -> GrayscaleBuffer {
        var page = page(with: area, 205)
        for y in area.minY..<area.maxY {
            for x in area.minX..<area.maxX { page.pixels[y * page.width + x] = UInt8(from + (to - from) * (x - area.minX) / area.width) }
        }
        return page
    }

    @Test("A flat grey area that may be no tint, or too dark for its print, is not drawn, changes nothing, and is named")
    func namesWhatItDoubts() async throws {
        let cases: [(String, GrayscaleBuffer)] = [
            ("a strip at the edge", Self.page(with: Rect2I(x: 40, y: 500, width: 90, height: 3000), 205)),
            ("a wide band along the foot", Self.page(with: Rect2I(x: 300, y: 3900, width: 2300, height: 200), 205)),
            ("an uneven area", Self.shaded(Rect2I(x: 600, y: 500, width: 1400, height: 800), from: 198, to: 216)),
            ("black type on a dark tint", Self.page(with: Rect2I(x: 500, y: 500, width: 1800, height: 700), 110, typeOnIt: 10)),
        ]
        for (name, page) in cases {
            let off = try await T.run(page, tint: .off), half = try await T.run(page, tint: .halftone)
            #expect(T.samePages(off, half), "\(name)")
            let record = half.manifest.pages[0]
            #expect(record.tints == nil && record.undrawnTintBoxes == nil && record.doubtfulTintBoxes?.count == 1, "\(name)")
            let line = "Grey areas left white (a tint of several greys, a picture, paper or a shadow, or too dark for the print on them) on 1 page: [1]. The print on them is kept. Compare these pages with the scans."
            #expect(ScanTailorCLI.formatUndrawnTints(half.manifest) == line, "\(name)")
            #expect(ScanTailorCLI.formatUndrawnTints(off.manifest) == line, "\(name)")
            let stored = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONEncoder().encode(half.manifest))
            #expect(stored.pages[0].doubtfulTintBoxes == record.doubtfulTintBoxes)
        }
    }

    @Test("A small sheet that is less than a quarter of the scan is not drawn either, and is named")
    func namesASmallSheet() async throws {
        var page = T.page(width: 3400, height: 4400, paper: 255)
        T.fill(&page, Rect2I(x: 900, y: 900, width: 1500, height: 1900), 220, grain: 6)
        T.type(&page, in: Rect2I(x: 1200, y: 1300, width: 900, height: 130))
        T.type(&page, in: Rect2I(x: 1300, y: 2400, width: 500, height: 130))
        let off = try await T.run(page, tint: .off), half = try await T.run(page, tint: .halftone)
        #expect(T.samePages(off, half))
        #expect(half.manifest.pages[0].tints == nil && half.manifest.pages[0].doubtfulTintBoxes?.count == 1)
    }

    @Test("A shaded box near the foot of the scan with print on it is drawn")
    func drawsABoxAtTheFoot() async throws {
        let half = try await T.run(Self.page(with: Rect2I(x: 300, y: 3700, width: 2300, height: 400), 212, typeOnIt: 30), tint: .halftone)
        #expect(half.manifest.pages[0].tints?.count == 1 && half.manifest.pages[0].doubtfulTintBoxes == nil)
    }

    // MARK: - The judgments of the page are those of its print

    @Test("A column of grey squares beside the text is no stamp turned 90 degrees: the figures in its column stay")
    func keepsFiguresBesideAColumnOfSquares() throws {
        var page = T.page(width: 3400, height: 4400, paper: 250)
        T.type(&page, in: Rect2I(x: 700, y: 500, width: 1950, height: 3300))
        for i in 0..<8 { T.fill(&page, Rect2I(x: 2900, y: 700 + 38 * i, width: 34, height: 29), 212) }
        let figures = [2300, 2600, 2900, 3300].map { Rect2I(x: 2900, y: $0, width: 40, height: 60) }
        for r in figures { for (x, y, w, h) in [(0, 0, 12, 60), (0, 0, 40, 10), (0, 28, 40, 9)] { T.fill(&page, Rect2I(x: r.minX + x, y: r.minY + y, width: w, height: h), 25) } }
        let (layer, print) = try #require(TintDetector().detect(in: page, ink: T.threshold(page)))
        #expect(layer.regions.count == 8)
        func detected(_ bitmap: BinaryBitmap) -> ContentBoxDetector.DetectionResult { ContentBoxDetector().detect(in: bitmap, dpi: 600, splitSide: .single) }
        let plain = detected(print), seen = detected(print.bitwiseOr(layer.mask))
        let squares = layer.regions.map { ContentBoxDetector.Cluster(exactBounds: $0.box, foregroundPixels: $0.box.area) }
        #expect(seen.contentBox.map { $0.maxX < 2900 } == true, "the fault: the figures go with the squares")
        let box = try #require(BookPipelineCoordinator.joined(plain, withTints: seen, tints: squares).contentBox)
        for r in figures + squares.map(\.exactBounds) { #expect(box.union(r) == box, "\(box) \(r)") }
        // Without a loss the detection that saw the squares holds.
        #expect(BookPipelineCoordinator.joined(seen, withTints: plain, tints: []).contentBox == plain.contentBox)
    }

    // MARK: - Sound today

    @Test("Several jobs draw the same dots as one")
    func jobsDrawTheSame() async throws {
        let pages = [T.ornamentPage(), Self.box(type: 30), T.ornamentPage()]
        func run(_ jobs: Int) async throws -> [BinaryBitmap] {
            var configuration = BookPipelineCoordinator.Configuration(
                processingDPI: 600, outputDPI: 300, splitMode: .singlePage, enablePerspectiveRectification: false, enableDeskMasking: false, jobs: jobs)
            configuration.tint = .halftone
            struct Writer: PDFDocumentWriter, ~Copyable {
                mutating func appendPage(bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]) throws(PDFWriteError) {}
                consuming func finalize() throws(PDFWriteError) {}
            }
            return try await BookPipelineCoordinator(configuration: configuration)
                .processGrayscalePages(pages, writer: Writer(), accelerator: PortableComputeAccelerator()).outputBitmapsAtOutputDPI
        }
        let one = try await run(1), again = try await run(1) == one, four = try await run(4) == one
        #expect(again && four)
    }

    @Test("Thin white lettering on a dark cover stays open, and thin black type on a light one closed", arguments: [6, 10])
    func coverLettering(stroke: Int) {
        var cover = T.page(width: 1200, height: 1200, paper: 60)
        T.fill(&cover, Rect2I(x: 200, y: 200, width: stroke, height: 300), 240)
        T.fill(&cover, Rect2I(x: 0, y: 700, width: 1200, height: 500), 240)
        T.fill(&cover, Rect2I(x: 200, y: 800, width: stroke, height: 300), 20)
        let picture = TintScreen.picture(of: cover, ink: T.threshold(cover), outputDPI: 300)
        #expect(T.share(picture, Rect2I(x: 200, y: 200, width: stroke, height: 300)) == 0)
        #expect(T.share(picture, Rect2I(x: 200, y: 800, width: stroke, height: 300)) == 1)
    }
}

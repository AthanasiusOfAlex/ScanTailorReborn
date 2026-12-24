import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend
@testable import ScanTailorCLI

/// Finding B4: a flat grey tint with sharp edges (the ornament of long.2015: grey 210 on white paper) is print.
@Suite("Flat printed tints")
struct TintTests {

    private struct DiscardingWriter: PDFDocumentWriter, ~Copyable {
        mutating func appendPage(
            bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]
        ) throws(PDFWriteError) {}
        consuming func finalize() throws(PDFWriteError) {}
    }

    // MARK: - Synthetic pages (600 DPI)

    static let ornament = [Rect2I(x: 900, y: 500, width: 62, height: 62), Rect2I(x: 976, y: 500, width: 62, height: 62), Rect2I(x: 1052, y: 500, width: 62, height: 62)]

    /// A deterministic stream of numbers in `0..<1`.
    struct Random {
        var state: UInt64 = 42
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 33) / Double(1 << 31)
        }
    }

    static func page(width: Int = 2000, height: Int = 2600, paper: UInt8 = 250) -> GrayscaleBuffer {
        GrayscaleBuffer(width: width, height: height, dpi: 600, initialValue: paper)
    }

    static func fill(_ page: inout GrayscaleBuffer, _ rect: Rect2I, _ value: UInt8, grain: Double = 0) {
        var random = Random()
        for y in rect.minY..<rect.maxY {
            for x in rect.minX..<rect.maxX {
                page.pixels[y * page.width + x] = UInt8(max(0, min(255, Double(value) + (random.next() - 0.5) * grain)))
            }
        }
    }

    /// Lines of letter-like marks: strokes 9 pixels wide, 60 high.
    static func type(_ page: inout GrayscaleBuffer, in rect: Rect2I, value: UInt8 = 25) {
        for top in stride(from: rect.minY, to: rect.maxY - 60, by: 130) {
            for left in stride(from: rect.minX, to: rect.maxX - 50, by: 56) {
                fill(&page, Rect2I(x: left, y: top, width: 9, height: 60), value)
                fill(&page, Rect2I(x: left + 27, y: top, width: 9, height: 60), value)
                fill(&page, Rect2I(x: left, y: top + 26, width: 36, height: 7), value)
            }
        }
    }

    static func ornamentPage() -> GrayscaleBuffer {
        var page = page()
        for square in ornament { fill(&page, square, 205, grain: 24) }
        type(&page, in: Rect2I(x: 300, y: 900, width: 1400, height: 1400))
        return page
    }

    static func threshold(_ page: borrowing GrayscaleBuffer) -> BinaryBitmap {
        AdaptiveBinarizer(configuration: .init(backgroundNormalization: BackgroundNormalizer.Configuration()))
            .binarize(page, accelerator: PortableComputeAccelerator())
    }

    static func share(_ bitmap: borrowing BinaryBitmap, _ rect: Rect2I) -> Double {
        Double(bitmap.cropped(to: rect).countBlackPixels()) / Double(rect.area)
    }

    // MARK: - What is a tint

    @Test("Three grey squares are found, each with its own bounds and the density of its grey")
    func findsTheOrnament() throws {
        let page = Self.ornamentPage()
        let ink = Self.threshold(page)
        for square in Self.ornament { #expect(Self.share(ink, square) < 0.5, "the fault: the threshold leaves it white") }
        let (layer, print) = try #require(TintDetector().detect(in: page, ink: ink))
        #expect(layer.regions.count == 3)
        for (region, square) in zip(layer.regions.sorted { $0.box.minX < $1.box.minX }, Self.ornament) {
            #expect(abs(region.box.minX - square.minX) <= 6 && abs(region.box.maxX - square.maxX) <= 6)
            #expect(abs(region.box.minY - square.minY) <= 6 && abs(region.box.maxY - square.maxY) <= 6)
            #expect(abs(region.density - 0.18) < 0.03)
            #expect(!region.holdsPrint)
            #expect(Self.share(layer.mask, square) > 0.97)
            #expect(Self.share(print, square) == 0, "the scribble of the grain is no print")
        }
        // Nothing but the squares, and the type as it was.
        let around = Rect2I(x: 0, y: 700, width: 2000, height: 1900)
        #expect(layer.mask.cropped(to: around).countBlackPixels() == 0)
        #expect(print.cropped(to: around) == ink.cropped(to: around))
    }

    @Test("Small squares a hair apart, beside a folio, are found one by one")
    func findsSmallSquares() throws {
        var page = Self.page()
        let squares = (0..<3).map { Rect2I(x: 1500, y: 300 + 38 * $0, width: 29, height: 29) }
        for square in squares { Self.fill(&page, square, 208, grain: 20) }
        Self.type(&page, in: Rect2I(x: 300, y: 600, width: 1240, height: 1500))   // its strokes set the reach of the threshold
        Self.fill(&page, Rect2I(x: 1580, y: 330, width: 9, height: 60), 25)
        let layer = try #require(TintDetector().detect(in: page, ink: Self.threshold(page))).layer
        #expect(layer.regions.count == 3)
        for square in squares { #expect(Self.share(layer.mask, square) > 0.9) }
        #expect(Self.share(layer.mask, Rect2I(x: 1580, y: 330, width: 9, height: 60)) == 0)
    }

    @Test("A square whose rim is a row of screen dots comes out with straight sides and square corners")
    func straightensTheRim() throws {
        var page = Self.page()
        for square in Self.ornament {
            Self.fill(&page, square, 208, grain: 12)
            for step in stride(from: 0, to: 60, by: 14) {
                Self.fill(&page, Rect2I(x: square.minX + step, y: square.minY - 3, width: 6, height: 3), 150)
                Self.fill(&page, Rect2I(x: square.maxX, y: square.minY + step, width: 3, height: 6), 150)
            }
        }
        let layer = try #require(TintDetector().detect(in: page, ink: Self.threshold(page))).layer
        for square in Self.ornament {
            let found = layer.mask.cropped(to: Rect2I(x: square.minX - 5, y: square.minY - 5, width: 72, height: 72))
            let runs = (0..<72).map { y in (0..<72).filter { found[$0, y] }.count }.filter { $0 > 0 }
            #expect(runs.count >= 61 && runs.count <= 66)
            // Every row is as wide as the others, but for a row or two at the corners.
            let widest = runs.max() ?? 0
            #expect(runs.filter { widest - $0 > 3 }.count <= 3, "\(runs)")
        }
    }

    @Test("A soft-edged stain of the same grey is no tint")
    func ignoresAStain() {
        for radius in [40.0, 90, 200] {
            var page = Self.page()
            for y in 0..<1400 {
                for x in 0..<page.width {
                    let d = hypot(Double(x) - 1000, Double(y) - 700)
                    let depth = 1 / (1 + exp((d - radius) / (radius / 6)))
                    page.pixels[y * page.width + x] = UInt8(250 - 45 * depth)
                }
            }
            #expect(TintDetector().detect(in: page, ink: Self.threshold(page)) == nil, "radius \(radius)")
        }
    }

    @Test("A shadow that deepens toward the gutter is no tint, though it ends at a sharp edge")
    func ignoresAShadow() {
        var page = Self.page()
        for y in 0..<page.height {
            for x in 1500..<page.width { page.pixels[y * page.width + x] = UInt8(250 - 120 * Double(x - 1500) / 500) }
        }
        #expect(TintDetector().detect(in: page, ink: Self.threshold(page)) == nil)
        // A band inside the page, sharp on both sides, uneven inside.
        page = Self.page()
        for y in 600..<900 { for x in 400..<1400 { page.pixels[y * page.width + x] = UInt8(225 - 80 * Double(x - 400) / 1000) } }
        #expect(TintDetector().detect(in: page, ink: Self.threshold(page)) == nil)
    }

    @Test("The edges of a page stack, a mottled picture and plain type are no tint")
    func ignoresStripsPicturesAndType() {
        var page = Self.page()
        Self.fill(&page, Rect2I(x: 60, y: 200, width: 28, height: 1500), 205)
        Self.type(&page, in: Rect2I(x: 300, y: 1300, width: 1400, height: 1000))
        var random = Random()
        for by in 0..<40 { for bx in 0..<60 {   // patches of 0.02 in, grey 90...230
            let v = UInt8(90 + 140 * random.next())
            Self.fill(&page, Rect2I(x: 400 + 12 * bx, y: 400 + 12 * by, width: 12, height: 12), v)
        } }
        #expect(TintDetector().detect(in: page, ink: Self.threshold(page)) == nil)
    }

    @Test("Dark grey print that the threshold draws is left to it")
    func leavesDarkGreyPrint() {
        var page = Self.page()
        Self.fill(&page, Rect2I(x: 800, y: 800, width: 36, height: 36), 105)
        let ink = Self.threshold(page)
        #expect(Self.share(ink, Rect2I(x: 802, y: 802, width: 32, height: 32)) > 0.9)
        #expect(TintDetector().detect(in: page, ink: ink) == nil)
    }

    @Test("Type on a shaded box stays; the box is left out where it would bury it")
    func keepsTypeOnAShadedBox() throws {
        var page = Self.page()
        let box = Rect2I(x: 300, y: 500, width: 1400, height: 700)
        Self.fill(&page, box, 215)
        Self.type(&page, in: Rect2I(x: 380, y: 580, width: 1240, height: 560))
        let ink = Self.threshold(page)
        let (layer, print) = try #require(TintDetector().detect(in: page, ink: ink))
        #expect(layer.regions.count == 1 && layer.regions[0].holdsPrint)
        #expect(layer.mask.bitwiseAnd(print).countBlackPixels() == 0)
        let inside = Rect2I(x: 330, y: 530, width: 1340, height: 640)
        #expect(print.cropped(to: inside) == ink.cropped(to: inside))
        #expect(Self.share(layer.mask, inside) > 0.4)
        #expect(TintDetector().detect(in: page, ink: ink, keepingTintsWithPrint: false) == nil)
    }

    @Test("A small patch on mottled paper is no tint, though a sharp square of its size on clean paper is")
    func wantsCleanPaperRoundASmallTint() {
        for grain in [0.0, 90] {
            var page = Self.page(paper: 235)
            var random = Random()
            for by in 0..<200 { for bx in 0..<150 where grain > 0 {
                Self.fill(&page, Rect2I(x: 100 + 12 * bx, y: 100 + 12 * by, width: 12, height: 12), UInt8(235 - grain * random.next() * random.next()))
            } }
            Self.fill(&page, Rect2I(x: 900, y: 900, width: 36, height: 36), 195)
            #expect(TintDetector().regions(in: TintDetector.lightnessMap(of: page)).sure.isEmpty == (grain > 0), "grain \(grain)")
        }
    }

    // MARK: - The screen

    @Test("The screen is even: the share of ink is the density, at both output resolutions", arguments: [300, 600])
    func screenHasTheDensity(dpi: Int) {
        for density in [0.1, 0.18, 0.35, 0.5, 0.8] {
            let mask = BinaryBitmap(width: 240, height: 240, initialBlack: true)
            var page = BinaryBitmap(width: 240, height: 240, initialBlack: true)
            TintScreen.draw([TintRegion(box: Rect2I(x: 0, y: 0, width: 240, height: 240), density: density, holdsPrint: false)], mask: mask, on: &page, dpi: dpi)
            let cell = TintScreen.cell(dpi: dpi)
            #expect(abs(Double(page.countBlackPixels()) / 57600 - density) <= 1.01 / Double(cell * cell))
            // The same dots in every cell.
            let period = Rect2I(x: 0, y: 0, width: cell, height: cell)
            for k in 1..<5 { #expect(page.cropped(to: Rect2I(x: k * cell, y: k * cell, width: cell, height: cell)) == page.cropped(to: period)) }
        }
    }

    @Test("Equal squares get equal dots, wherever they stand")
    func equalSquaresGetEqualDots() {
        var mask = BinaryBitmap(width: 200, height: 60, initialBlack: false)
        let boxes = [Rect2I(x: 5, y: 7, width: 30, height: 30), Rect2I(x: 48, y: 8, width: 30, height: 30)]
        for box in boxes { mask.blit(from: BinaryBitmap(width: 30, height: 30, initialBlack: true), at: Point2I(x: box.minX, y: box.minY)) }
        var page = copy mask
        TintScreen.draw(boxes.map { TintRegion(box: $0, density: 0.18, holdsPrint: false) }, mask: mask, on: &page, dpi: 300)
        #expect(page.cropped(to: boxes[0]) == page.cropped(to: boxes[1]))
    }

    // MARK: - The whole run

    static func run(_ page: GrayscaleBuffer, tint: TintRendering, outputDPI: Int = 300) async throws -> BookPipelineCoordinator.PipelineOutput {
        var configuration = BookPipelineCoordinator.Configuration(
            processingDPI: 600, outputDPI: outputDPI, splitMode: .singlePage, enablePerspectiveRectification: false, enableDeskMasking: false)
        configuration.tint = tint
        return try await BookPipelineCoordinator(configuration: configuration)
            .processGrayscalePages([page], writer: DiscardingWriter(), accelerator: PortableComputeAccelerator())
    }

    /// Whether two runs drew the same pages (compared outside `#expect`, which would print the bitmaps).
    static func samePages(_ a: BookPipelineCoordinator.PipelineOutput, _ b: BookPipelineCoordinator.PipelineOutput) -> Bool {
        a.outputBitmapsAtOutputDPI == b.outputBitmapsAtOutputDPI
    }

    /// The part of the first output page that shows `rect` of the cleaned page.
    static func shown(_ rect: Rect2I, _ output: BookPipelineCoordinator.PipelineOutput) throws -> BinaryBitmap {
        let plan = output.manifest.pages[0].layoutPlan
        let box = try #require(plan.sourceContentBox)
        #expect(box.union(rect) == box, "\(box)")
        let x = (plan.destinationOrigin.x + rect.minX - box.minX) / 2, y = (plan.destinationOrigin.y + rect.minY - box.minY) / 2
        return output.outputBitmapsAtOutputDPI[0].cropped(to: Rect2I(x: x, y: y, width: rect.width / 2, height: rect.height / 2))
    }

    @Test("Off leaves the ornament white; solid draws it black; the halftone draws dots of its density, and no step eats them")
    func rendersTheOrnament() async throws {
        let page = Self.ornamentPage()
        let off = try await Self.run(page, tint: .off), solid = try await Self.run(page, tint: .solid), halftone = try await Self.run(page, tint: .halftone)
        #expect(off.manifest.tint == "off" && off.manifest.pages[0].tints == nil)
        #expect(off.manifest.pages[0].undrawnTintBoxes?.count == 3)
        #expect(solid.manifest.pages[0].undrawnTintBoxes == nil && halftone.manifest.pages[0].undrawnTintBoxes == nil)
        #expect(solid.manifest.tint == "solid" && solid.manifest.pages[0].tints?.count == 3)
        for square in Self.ornament {
            let inner = Rect2I(x: square.minX + 4, y: square.minY + 4, width: 52, height: 52)
            #expect(Self.share(off.cleanedBitmapsAtProcessingDPI[0], inner) < 0.5)
            #expect(try Self.shown(inner, solid).countBlackPixels() == 26 * 26)
            #expect(abs(Double(try Self.shown(inner, halftone).countBlackPixels()) / 676 - 0.18) < 0.05)
        }
        // The type is the same to the pixel in all three.
        let type = Rect2I(x: 300, y: 900, width: 1300, height: 1200)
        let plain = off.cleanedBitmapsAtProcessingDPI[0].cropped(to: type)
        #expect(solid.cleanedBitmapsAtProcessingDPI[0].cropped(to: type) == plain)
        #expect(halftone.cleanedBitmapsAtProcessingDPI[0].cropped(to: type) == plain)
        #expect(try Self.shown(type, solid) == Self.shown(type, halftone))
    }

    @Test("A page without tints comes out the same to the pixel, and a manifest without the new fields still loads")
    func pagesWithoutTintsAreUnchanged() async throws {
        var page = Self.page()
        Self.type(&page, in: Rect2I(x: 300, y: 500, width: 1400, height: 1700))
        let off = try await Self.run(page, tint: .off), halftone = try await Self.run(page, tint: .halftone)
        #expect(off.outputBitmapsAtOutputDPI == halftone.outputBitmapsAtOutputDPI)
        let json = try JSONEncoder().encode(off.manifest)
        #expect(!String(decoding: json, as: UTF8.self).contains("\"tints\""))
        var fields = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        fields["tint"] = nil
        let older = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(older.tint == nil && ScanTailorCLI.formatUndrawnTints(older) == nil)
    }

    @Test("A large tint changes nothing in what is kept beside it, and the content box holds it")
    func keepsWhatStandsBesideATint() async throws {
        // The cover sheet of boyle.1978: a grey logo over the title, a small picture of the journal in a frame at the right.
        var page = Self.page(width: 5100, height: 6600)
        let logo = Rect2I(x: 2160, y: 300, width: 856, height: 1142)
        Self.fill(&page, logo, 190)
        Self.type(&page, in: Rect2I(x: 1800, y: 1600, width: 1300, height: 200))
        Self.type(&page, in: Rect2I(x: 400, y: 2000, width: 2600, height: 1200))
        for (x, y, w, h) in [(3980, 2000, 721, 8), (3980, 3223, 721, 8), (4693, 2000, 8, 1231)] {
            Self.fill(&page, Rect2I(x: x, y: y, width: w, height: h), 20)
        }
        for row in 0..<14 { Self.fill(&page, Rect2I(x: 4040, y: 2080 + 80 * row, width: 560, height: 22), 20) }
        let off = try await Self.run(page, tint: .off).manifest.pages[0].layoutPlan
        for tint in [TintRendering.solid, .halftone] {
            let output = try await Self.run(page, tint: tint)
            let plan = output.manifest.pages[0].layoutPlan
            #expect(output.manifest.pages[0].tints?.count == 1)
            #expect(plan.rejectedClusterBoxes == off.rejectedClusterBoxes)
            let box = try #require(plan.sourceContentBox), before = try #require(off.sourceContentBox)
            #expect(box.union(before) == box && box.union(logo).area - box.area < 6 * box.width)
        }
    }

    @Test("Small squares between a folio and the text hold the folio in the content box")
    func keepsAFolioBesideSquares() async throws {
        // The measures of long.2015 p24: the squares end over the right end of the lines, the folio stands beside them.
        var page = Self.page(width: 3500, height: 5200)
        Self.type(&page, in: Rect2I(x: 304, y: 600, width: 2670, height: 4200))
        for y in 0..<3 { Self.fill(&page, Rect2I(x: 2920, y: 272 + 38 * y, width: 30, height: 30), 205, grain: 20) }
        let folio = Rect2I(x: 3009, y: 311, width: 93, height: 58)
        for x in 0..<3 { Self.fill(&page, Rect2I(x: folio.minX + 36 * x, y: folio.minY, width: 21, height: 58), 25) }
        for tint in [TintRendering.solid, .halftone] {
            let output = try await Self.run(page, tint: tint)
            #expect(output.manifest.pages[0].tints?.count == 3)
            let box = try #require(output.manifest.pages[0].layoutPlan.sourceContentBox)
            #expect(box.union(folio) == box, "\(box)")
        }
    }

    @Test("A page that holds only a tint is not blank")
    func keepsAPageWithATintAlone() async throws {
        var page = Self.page()
        for square in Self.ornament { Self.fill(&page, square, 205, grain: 24) }
        let output = try await Self.run(page, tint: .halftone)
        #expect(output.manifest.pages.count == 1 && output.manifest.pages[0].layoutPlan.sourceContentBox != nil)
    }

    // MARK: - Covers

    @Test("The step that opens filled-in shapes sees the type without the tints: a grey bar is no solid word, and type on a shaded box is opened")
    func isNoFilledInType() async throws {
        var page = Self.page()
        Self.type(&page, in: Rect2I(x: 300, y: 500, width: 1400, height: 1700))
        Self.fill(&page, Rect2I(x: 700, y: 2300, width: 300, height: 60), 205)
        let run = try await Self.run(page, tint: .solid)
        #expect(run.manifest.pages[0].tints?.count == 1)
        #expect(run.manifest.pages[0].openings != nil && run.manifest.pages[0].openings?.solidWords == nil)

        // A ring whose hole has filled in, on a box.
        let box = Rect2I(x: 20, y: 20, width: 960, height: 660), ring = Rect2I(x: 100, y: 70, width: 60, height: 60)
        let hole = Rect2I(x: 120, y: 90, width: 20, height: 20)
        func black(_ rects: [Rect2I]) -> BinaryBitmap {
            var bitmap = BinaryBitmap(width: 1000, height: 700, initialBlack: false)
            for r in rects { for y in r.minY..<r.maxY { for x in r.minX..<r.maxX { bitmap[x, y] = true } } }
            return bitmap
        }
        var tint = black([box])
        tint.clear(ring)
        let opened = CounterOpeningPage(
            bitmap: black([box]), fillings: PageFillings(black([hole]), strokeWidth: 20), contentBox: box, coreHeight: 60, tint: tint).opened()
        #expect(opened == black([box]).subtracting(black([hole])))
    }

    @Test("A cover drawn in dots: white type on a dark grey ground stays white, the ground is an even grey, black type is solid")
    func drawsACoverInDots() {
        var cover = Self.page(width: 1200, height: 1600, paper: 90)
        Self.fill(&cover, Rect2I(x: 200, y: 200, width: 600, height: 100), 240)
        Self.fill(&cover, Rect2I(x: 300, y: 230, width: 40, height: 40), 10)
        let picture = TintScreen.picture(of: cover, ink: Self.threshold(cover), outputDPI: 300)
        #expect(picture.width == 1200 && picture.height == 1600)
        #expect(picture.cropped(to: Rect2I(x: 400, y: 200, width: 400, height: 100)).countBlackPixels() == 0)
        #expect(Self.share(picture, Rect2I(x: 300, y: 230, width: 40, height: 40)) == 1)
        let ground = Self.share(picture, Rect2I(x: 120, y: 600, width: 960, height: 960))
        #expect(ground > 0.6 && ground < 0.75, "\(ground)")
        // The reduction reads the same dots back wherever the page was placed.
        let even = TintScreen.halvingBlocks(of: picture)
        var moved = BinaryBitmap(width: 1210, height: 1610, initialBlack: false)
        moved.blit(from: picture, at: Point2I(x: 5, y: 3))
        let odd = TintScreen.halvingBlocks(of: moved)
        #expect(odd.cropped(to: Rect2I(x: 3, y: 2, width: 590, height: 790)) == even.cropped(to: Rect2I(x: 0, y: 0, width: 590, height: 790)))
    }

    @Test("A cover without anything light stays dark")
    func keepsABlackCoverBlack() {
        let cover = Self.page(width: 600, height: 600, paper: 30)
        let picture = TintScreen.picture(of: cover, ink: Self.threshold(cover), outputDPI: 300)
        #expect(picture.countBlackPixels() > 600 * 600 * 8 / 10)
    }

    @Test("A tint that is found and not drawn is named in the summary: every one with off, one with print on it with solid")
    func namesTheTintsLeftWhite() async throws {
        var page = Self.ornamentPage()
        let box = Rect2I(x: 300, y: 2330, width: 700, height: 200)
        Self.fill(&page, box, 205)
        Self.type(&page, in: Rect2I(x: 380, y: 2390, width: 500, height: 90))
        let off = try await Self.run(page, tint: .off), solid = try await Self.run(page, tint: .solid), halftone = try await Self.run(page, tint: .halftone)
        #expect(off.manifest.pages[0].undrawnTintBoxes?.count == 4)
        #expect(solid.manifest.pages[0].undrawnTintBoxes?.count == 1 && solid.manifest.pages[0].tints?.count == 3)
        #expect(halftone.manifest.pages[0].undrawnTintBoxes == nil && halftone.manifest.pages[0].tints?.count == 4)
        let line = "Printed tints left white (--tint off) on 1 page: [1]. To draw them, give --tint halftone."
        #expect(ScanTailorCLI.formatReviewSummary(off.manifest)?.contains(line) == true, "\(ScanTailorCLI.formatReviewSummary(off.manifest) ?? "")")
        #expect(ScanTailorCLI.formatPageTable(off.manifest).contains(line))
        #expect(ScanTailorCLI.formatUndrawnTints(solid.manifest) == "Printed tints left white (--tint solid, print lies on them) on 1 page: [1]. To draw them, give --tint halftone.")
        #expect(ScanTailorCLI.formatUndrawnTints(halftone.manifest) == nil)
        let stored = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONEncoder().encode(off.manifest))
        #expect(stored.pages[0].undrawnTintBoxes == off.manifest.pages[0].undrawnTintBoxes)
    }

    @Test("An earlier manifest brings its setting along; one from before the option means off; the command line wins")
    func appliesTheManifestsSetting() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tint-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let args = ["in.pdf", "-o", "out.pdf", "--apply-manifest", url.path]
        func loaded(_ json: String, _ more: [String] = []) throws -> TintRendering {
            try Data(json.utf8).write(to: url)
            return try ScanTailorCLI.loadAdjustments(into: ScanTailorCLI.parseProcessOptions(args + more), arguments: args + more).tint
        }
        let older = #"{"processingDPI":600,"pages":[]}"#
        #expect(try loaded(older) == .off)
        #expect(try loaded(older, ["--tint", "halftone"]) == .halftone)
        #expect(try loaded(#"{"processingDPI":600,"pages":[],"tint":"solid"}"#) == .solid)
        #expect(try loaded(#"{"processingDPI":600,"pages":[],"tint":"halftone"}"#, ["--tint", "off"]) == .off)
        // An adjustments file is no earlier run: the default holds.
        #expect(try loaded(#"{"version":1,"book":{}}"#) == .halftone)
        #expect(try loaded(#"{"version":1,"book":{"tint":"solid"}}"#) == .solid)
    }

    @Test("--tint takes solid, halftone and off, and is halftone unless told otherwise")
    func parsesTheOption() throws {
        #expect(try ScanTailorCLI.parseProcessOptions(["in.pdf", "-o", "out.pdf"]).tint == .halftone)
        #expect(BookPipelineCoordinator.Configuration().tint == .halftone)
        for mode in TintRendering.allCases {
            let options = try ScanTailorCLI.parseProcessOptions(["in.pdf", "--tint", mode.rawValue, "-o", "out.pdf"])
            #expect(options.tint == mode && options.outputPDFPath == "out.pdf")
        }
        #expect(throws: (any Error).self) { try ScanTailorCLI.parseProcessOptions(["in.pdf", "-o", "out.pdf", "--tint", "grey"]) }
        #expect(throws: (any Error).self) { try ScanTailorCLI.parseProcessOptions(["in.pdf", "-o", "out.pdf", "--tint"]) }
        #expect(ScanTailorCLI.usageText.contains("--tint"))
    }
}

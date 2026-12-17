import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend
import ScanTailorCLI

private struct NullWriter: PDFDocumentWriter, ~Copyable {
    mutating func appendPage(
        bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]
    ) throws(PDFWriteError) {}
    consuming func finalize() throws(PDFWriteError) {}
}

/// Rulings R5 and R6: the book's pages by default (covers left out), every scan with `--scope cover-to-cover`.
@Suite("Scope and covers (rulings R5, R6)")
struct BookScopeTests {
    // MARK: - Command line

    static func parse(_ extra: [String]) throws(ScanTailorCLI.CLIError) -> ScanTailorCLI.ProcessOptions {
        try ScanTailorCLI.parseProcessOptions(["book.pdf", "-o", "out.pdf"] + extra)
    }

    @Test("The default scope is substantive: blank ends pruned, covers dropped")
    func defaults() throws {
        let options = try Self.parse([])
        #expect(options.scope == .substantive)
        #expect(options.autoPruneBlankPages)
        #expect(options.coverHandling == .auto)
    }

    @Test("cover-to-cover equals --no-auto-prune --cover-handling keep")
    func coverToCover() throws {
        let options = try Self.parse(["--scope", "cover-to-cover"])
        #expect(options.scope == .coverToCover)
        #expect(!options.autoPruneBlankPages)
        #expect(options.coverHandling == .keep)
    }

    @Test("An explicit --cover-handling wins over the scope, in either order")
    func explicitCoverHandlingWins() throws {
        #expect(try Self.parse(["--scope", "cover-to-cover", "--cover-handling", "sheets"]).coverHandling == .sheets)
        #expect(try Self.parse(["--cover-handling", "sheets", "--scope", "cover-to-cover"]).coverHandling == .sheets)
        #expect(try Self.parse(["--cover-handling", "keep", "--scope", "substantive"]).coverHandling == .keep)
        #expect(try Self.parse(["--no-auto-prune", "--scope", "substantive"]).autoPruneBlankPages == false)
    }

    @Test("The cover modes: keep, sheets, auto, and strip as another name for auto")
    func coverModes() throws {
        #expect(try Self.parse(["--cover-handling", "keep"]).coverHandling == .keep)
        #expect(try Self.parse(["--cover-handling", "sheets"]).coverHandling == .sheets)
        #expect(try Self.parse(["--cover-handling", "auto"]).coverHandling == .auto)
        #expect(try Self.parse(["--cover-handling", "strip"]).coverHandling == .auto)
        #expect(CoverHandling.auto.dropsCovers && !CoverHandling.sheets.dropsCovers && !CoverHandling.keep.dropsCovers)
        #expect(CoverHandling.auto.dropsSheets && CoverHandling.sheets.dropsSheets && !CoverHandling.keep.dropsSheets)
    }

    @Test("A bad scope or cover mode is refused with the list of values")
    func badValues() {
        #expect(throws: ScanTailorCLI.CLIError.self) { try Self.parse(["--scope", "everything"]) }
        do {
            _ = try Self.parse(["--scope", "everything"])
        } catch {
            #expect(error.description.contains("substantive") && error.description.contains("cover-to-cover"))
        }
        do {
            _ = try Self.parse(["--cover-handling", "burn"])
        } catch {
            #expect(error.description.contains("keep") && error.description.contains("sheets") && error.description.contains("auto"))
        }
    }

    @Test("The adjustments file's book section takes the scope; the command line still wins")
    func bookSection() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("scope-\(UUID().uuidString).json")
        try Data(#"{"version":1,"book":{"scope":"cover-to-cover"}}"#.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let args = ["book.pdf", "-o", "out.pdf", "--apply-manifest", url.path]
        let fromFile = try ScanTailorCLI.loadAdjustments(into: try ScanTailorCLI.parseProcessOptions(args), arguments: args)
        #expect(fromFile.scope == .coverToCover && fromFile.coverHandling == .keep && !fromFile.autoPruneBlankPages)
        let args2 = args + ["--cover-handling", "auto"]
        let overridden = try ScanTailorCLI.loadAdjustments(into: try ScanTailorCLI.parseProcessOptions(args2), arguments: args2)
        #expect(overridden.coverHandling == .auto && !overridden.autoPruneBlankPages)
        // The reverse: the file names a cover mode and pruning, the command line a scope, which wins over both.
        try Data(#"{"version":1,"book":{"cover-handling":"sheets","no-auto-prune":true}}"#.utf8).write(to: url)
        let args3 = args + ["--scope", "cover-to-cover"]
        let scoped = try ScanTailorCLI.loadAdjustments(into: try ScanTailorCLI.parseProcessOptions(args3), arguments: args3)
        #expect(scoped.scope == .coverToCover && scoped.coverHandling == .keep && !scoped.autoPruneBlankPages)
        let args4 = args + ["--scope", "substantive"]
        let narrow = try ScanTailorCLI.loadAdjustments(into: try ScanTailorCLI.parseProcessOptions(args4), arguments: args4)
        #expect(narrow.coverHandling == .auto && narrow.autoPruneBlankPages)
        let fileOnly = try ScanTailorCLI.loadAdjustments(into: try ScanTailorCLI.parseProcessOptions(args), arguments: args)
        #expect(fileOnly.coverHandling == .sheets && !fileOnly.autoPruneBlankPages)
    }

    @Test("A complete manifest given to --apply-manifest reproduces its scope, cover mode and pruning (review B5)")
    func manifestReproducesScope() throws {
        var manifest = BookProcessingManifest(
            processingDPI: 600, outputDPI: 300, canonicalCanvasSizeAtProcessingDPI: Size2I(width: 10, height: 10),
            versoCanonicalFrame: Rect2I(x: 0, y: 0, width: 1, height: 1), rectoCanonicalFrame: Rect2I(x: 0, y: 0, width: 1, height: 1),
            sourcePageSplits: [], pages: []
        )
        manifest.scope = "cover-to-cover"
        manifest.coverHandling = "sheets"
        manifest.autoPruneBlankPages = false
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("prior-\(UUID().uuidString).json")
        try JSONEncoder().encode(manifest).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let args = ["book.pdf", "-o", "out.pdf", "--apply-manifest", url.path]
        let reproduced = try ScanTailorCLI.loadAdjustments(into: try ScanTailorCLI.parseProcessOptions(args), arguments: args)
        #expect(reproduced.priorManifestPath == url.path)
        #expect(reproduced.scope == .coverToCover && reproduced.coverHandling == .sheets && !reproduced.autoPruneBlankPages)
        let args2 = args + ["--scope", "substantive"]
        let overridden = try ScanTailorCLI.loadAdjustments(into: try ScanTailorCLI.parseProcessOptions(args2), arguments: args2)
        #expect(overridden.scope == .substantive && overridden.coverHandling == .auto && overridden.autoPruneBlankPages)
        let args3 = args + ["--cover-handling", "auto"]
        let partly = try ScanTailorCLI.loadAdjustments(into: try ScanTailorCLI.parseProcessOptions(args3), arguments: args3)
        #expect(partly.scope == .coverToCover && partly.coverHandling == .auto && !partly.autoPruneBlankPages)
        // A manifest written before the fields were recorded changes nothing.
        var dict = try #require(try JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
        for key in ["scope", "coverHandling", "autoPruneBlankPages"] { dict.removeValue(forKey: key) }
        try JSONSerialization.data(withJSONObject: dict).write(to: url)
        let legacy = try ScanTailorCLI.loadAdjustments(into: try ScanTailorCLI.parseProcessOptions(args), arguments: args)
        #expect(legacy.scope == .substantive && legacy.coverHandling == .auto && legacy.autoPruneBlankPages)
    }

    @Test("The manifest records the scope; older manifests decode without it")
    func manifestScope() throws {
        var manifest = BookProcessingManifest(
            processingDPI: 600, outputDPI: 300, canonicalCanvasSizeAtProcessingDPI: Size2I(width: 10, height: 10),
            versoCanonicalFrame: Rect2I(x: 0, y: 0, width: 1, height: 1), rectoCanonicalFrame: Rect2I(x: 0, y: 0, width: 1, height: 1),
            sourcePageSplits: [], pages: []
        )
        manifest.scope = "cover-to-cover"
        let data = try JSONEncoder().encode(manifest)
        #expect(try JSONDecoder().decode(BookProcessingManifest.self, from: data).scope == "cover-to-cover")
        var dict = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        dict.removeValue(forKey: "scope")
        let legacy = try JSONSerialization.data(withJSONObject: dict)
        #expect(try JSONDecoder().decode(BookProcessingManifest.self, from: legacy).scope == nil)
    }

    // MARK: - The ground of a sheet

    /// A page of text: paper at 235 with dark lines of type.
    static func paper(width: Int = 600, height: Int = 750) -> GrayscaleBuffer {
        DimensionConsensusTests.page(width: width, height: height)
    }

    /// A cover: a dark ground over the whole sheet with a few lines of light type.
    static func darkCover(width: Int = 600, height: Int = 750, ground: UInt8 = 70) -> GrayscaleBuffer {
        var gray = GrayscaleBuffer(width: width, height: height, dpi: 300, initialValue: ground)
        for line in 0..<3 {
            for r in RunningHeaderDetectionTests.lineRects(baseline: 200 + 60 * line, x0: 120, x1: width - 120, core: 24) {
                for y in max(0, r.minY)..<min(height, r.maxY) {
                    for x in max(0, r.minX)..<min(width, r.maxX) { gray.pixels[y * width + x] = 230 }
                }
            }
        }
        return gray
    }

    @Test("A page of text is paper; a dark ground with light type is not")
    func groundMeasure() {
        let text = SheetGround.measure(Self.paper())
        let cover = SheetGround.measure(Self.darkCover())
        #expect(text.whole.innerMedian > 200)
        #expect(text.whole.fraction(below: 0.6 * 235, ring: false) < 0.05)
        #expect(cover.whole.innerMedian < 100)
        #expect(cover.whole.fraction(below: 0.6 * 235, ring: false) > 0.6)
        #expect(cover.whole.fraction(below: 0.6 * 235, ring: true) > 0.5)
        #expect(cover.left == nil && cover.right == nil, "a portrait scan has no halves")
        let spread = SheetGround.measure(GrayscaleBuffer(width: 1400, height: 900, dpi: 300, initialValue: 200))
        #expect(spread.left != nil && spread.right != nil)
    }

    // MARK: - The cover test

    static func ground(_ median: Double, dark: Double, ring: Double) -> SheetGround.Region {
        // 64 bins of four levels: `dark` of the blocks at level 40, the rest at `median`.
        var inner = [Int](repeating: 0, count: 64)
        var outer = [Int](repeating: 0, count: 64)
        inner[10] = Int((dark * 1000).rounded()); inner[min(63, Int(median) / 4)] += 1000 - inner[10]
        outer[10] = Int((ring * 1000).rounded()); outer[min(63, Int(median) / 4)] += 1000 - outer[10]
        return SheetGround.Region(innerMedian: median, innerHistogram: inner, ringHistogram: outer)
    }

    @Test("Covers are the first or last scan of the PDF whose sheet is not paper, or that are odd-sized and carry a dark area")
    func coverTest() {
        let page = Size2I(width: 600, height: 750)
        let paper = SheetGround(whole: Self.ground(235, dark: 0, ring: 0))
        let dark = SheetGround(whole: Self.ground(90, dark: 0.95, ring: 0.9))
        let banded = SheetGround(whole: Self.ground(225, dark: 0.15, ring: 0.3))
        let sizes = Array(repeating: page, count: 8)

        // Not paper: a cover at either end; never in the middle.
        var grounds: [SheetGround?] = Array(repeating: paper, count: 8)
        grounds[0] = dark; grounds[3] = dark; grounds[7] = dark
        let found = BookEnds.covers(grounds: grounds, sizes: sizes, firstScan: 0, lastScan: 7)
        #expect(found.keys.sorted() == [0, 7])
        #expect(found[0]?.half == .whole && found[0]?.notPaper == true)

        // Odd-sized with a dark area: a cover; odd-sized white paper (a page of text): kept.
        var oddSizes = sizes
        oddSizes[0] = Size2I(width: 700, height: 820)
        oddSizes[7] = Size2I(width: 700, height: 820)
        var g2: [SheetGround?] = Array(repeating: paper, count: 8)
        g2[0] = banded
        let odd = BookEnds.covers(grounds: g2, sizes: oddSizes, firstScan: 0, lastScan: 7)
        #expect(odd.keys.sorted() == [0])
        #expect(odd[0]?.notPaper == false)
        // Same size with a dark band: kept (the measure is not clear).
        #expect(BookEnds.covers(grounds: g2, sizes: sizes, firstScan: 0, lastScan: 7).isEmpty)

        // Scans that are not the PDF's first or last (a page range) are not tested.
        #expect(BookEnds.covers(grounds: grounds, sizes: sizes, firstScan: nil, lastScan: nil).isEmpty)
    }

    @Test("A small page photographed on a large desk at an end, and a run of two scans, give no cover (review B1)")
    func pageOnDeskIsNotACover() {
        let page = Size2I(width: 900, height: 1150)
        // A page of a sixth of the frame on a desk: the ground is dark, most inner blocks and the ring too.
        let onDesk = Self.inSurround(frame: page, origin: (260, 335), page: Size2I(width: 380, height: 480))
        var grounds: [SheetGround?] = (0..<8).map { _ in SheetGround.measure(Self.paper(width: page.width, height: page.height)) }
        grounds[0] = SheetGround.measure(onDesk)
        let whole = grounds[0]!.whole
        let paper = grounds[1]!.whole.innerMedian
        #expect(whole.innerMedian < 0.6 * paper && whole.fraction(below: 0.6 * paper, ring: false) >= 0.6
                && whole.fraction(below: 0.6 * paper, ring: true) >= 0.5, "the not-paper measure alone takes it for a cover")
        let sizes = Array(repeating: page, count: 8)
        #expect(BookEnds.covers(grounds: grounds, sizes: sizes, firstScan: 0, lastScan: 7).isEmpty)
        // A dark cover on the same desk stays a cover.
        grounds[7] = SheetGround(whole: Self.ground(90, dark: 0.95, ring: 0.9))
        #expect(BookEnds.covers(grounds: grounds, sizes: sizes, firstScan: 0, lastScan: 7).keys.sorted() == [7])
        // Two scans: the median would be the brighter one.
        let dim = SheetGround(whole: Self.ground(90, dark: 0.95, ring: 0.9))
        let bright = SheetGround(whole: Self.ground(235, dark: 0, ring: 0))
        #expect(BookEnds.covers(grounds: [dim, bright], sizes: [page, page], firstScan: 0, lastScan: 1).isEmpty)
        #expect(BookEnds.covers(grounds: [dim, bright, bright], sizes: [page, page, page], firstScan: 0, lastScan: 2).keys.sorted() == [0])
    }

    /// A page of text (`page` × its size) pasted at `origin` on a black frame of `frame` (a copier's border, a desk).
    static func inSurround(frame: Size2I, origin: (Int, Int), page: Size2I) -> GrayscaleBuffer {
        let text = Self.paper(width: page.width, height: page.height)
        var gray = GrayscaleBuffer(width: frame.width, height: frame.height, dpi: 300, initialValue: 15)
        for y in 0..<page.height where y + origin.1 >= 0 && y + origin.1 < frame.height {
            for x in 0..<page.width where x + origin.0 >= 0 && x + origin.0 < frame.width {
                gray.pixels[(y + origin.1) * frame.width + x + origin.0] = text.pixels[y * page.width + x]
            }
        }
        return gray
    }

    /// A jacket of the book's paper with black bands printed across its head and foot (singer.1994 p1, p16).
    static func bandedJacket(width: Int, height: Int) -> GrayscaleBuffer {
        var gray = Self.paper(width: width, height: height)
        for y in 0..<height where y < height / 6 || y >= height * 4 / 5 {
            for x in 0..<width { gray.pixels[y * width + x] = 20 }
        }
        return gray
    }

    @Test("An odd-sized end scan of a page in a dark surround is not a cover; a jacket with printed bands is (review A2)")
    func surroundIsNotACover() async throws {
        let page = Size2I(width: 600, height: 750)
        let odd = Size2I(width: 900, height: 1150)
        let framed = Self.inSurround(frame: odd, origin: (150, 200), page: page)                       // border all round
        let runsOff = Self.inSurround(frame: odd, origin: (150, -100), page: Size2I(width: 600, height: 1050))  // paper off the top
        let jacket = Self.bandedJacket(width: odd.width, height: odd.height)
        var sizes = Array(repeating: page, count: 8)
        sizes[0] = odd; sizes[7] = odd
        func covers(_ first: GrayscaleBuffer, _ last: GrayscaleBuffer) -> [Int: BookEnds.CoverFinding] {
            var grounds: [SheetGround?] = (0..<8).map { _ in SheetGround.measure(Self.paper()) }
            grounds[0] = SheetGround.measure(first); grounds[7] = SheetGround.measure(last)
            return BookEnds.covers(grounds: grounds, sizes: sizes, firstScan: 0, lastScan: 7)
        }
        // The surround alone is dark enough for the odd-sized test.
        let framedGround = SheetGround.measure(framed).whole
        #expect(framedGround.fraction(below: 0.6 * 235, ring: false) >= 0.05)
        #expect(framedGround.sheet(below: 0.6 * 235)?.bordered == true)
        #expect(covers(framed, runsOff).isEmpty, "a page in a copier's border is kept, also when it runs off the frame")
        let found = covers(jacket, jacket)
        #expect(found.keys.sorted() == [0, 7], "printed bands leave two sides of the frame open")
        #expect(found[0]?.notPaper == false)

        // Through the pipeline, by default: the framed title page stays in the book.
        let book = [framed] + (0..<6).map { _ in Self.paper() } + [Self.paper()]
        let manifest = try await Self.pipeline(.auto)
            .processGrayscalePages(book, writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: nil)
            .manifest
        #expect(manifest.prunedPages.filter { $0.kind == "cover" }.isEmpty)
        #expect(manifest.pages.first?.sourcePageIndex == 0)
    }

    @Test("On a spread only the outer half is tested")
    func spreadHalves() {
        let spread = Size2I(width: 1400, height: 900)
        let paper = SheetGround.Region(innerMedian: 235, innerHistogram: Self.ground(235, dark: 0, ring: 0).innerHistogram, ringHistogram: Self.ground(235, dark: 0, ring: 0).ringHistogram)
        let dark = Self.ground(80, dark: 0.95, ring: 0.95)
        let first = SheetGround(whole: paper, left: dark, right: paper)
        let last = SheetGround(whole: paper, left: dark, right: paper)
        var grounds: [SheetGround?] = Array(repeating: SheetGround(whole: paper, left: paper, right: paper), count: 6)
        grounds[0] = first; grounds[5] = last
        let found = BookEnds.covers(grounds: grounds, sizes: Array(repeating: spread, count: 6), firstScan: 0, lastScan: 5)
        #expect(found[0]?.half == .left)
        #expect(found[5] == nil, "the last spread's dark half is its inner half")
    }

    // MARK: - Pipeline

    static func pipeline(_ handling: CoverHandling, prune: Bool = true) -> BookPipelineCoordinator {
        BookPipelineCoordinator(configuration: .init(
            processingDPI: 300, outputDPI: 150, splitMode: .automatic,
            autoPruneBlankPages: prune, coverHandling: handling,
            enableDewarp: false, enableAutomaticFontScaleCalibration: false,
            enablePerspectiveRectification: false, enableDeskMasking: false,
            stopAfter: .layout
        ))
    }

    static func book() -> [GrayscaleBuffer] {
        [Self.darkCover()] + (0..<6).map { _ in Self.paper() } + [Self.darkCover(ground: 60)]
    }

    @Test("By default a cover at either end is left out, with the reason word cover")
    func coversDropped() async throws {
        let manifest = try await Self.pipeline(.auto)
            .processGrayscalePages(Self.book(), writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: nil)
            .manifest
        #expect(manifest.pages.map(\.sourcePageIndex) == [1, 2, 3, 4, 5, 6])
        #expect(manifest.prunedPages.map(\.kind) == ["cover", "cover"])
        #expect(manifest.prunedPages.map(\.sourcePageIndex) == [0, 7])
        #expect(manifest.prunedPages[0].reason.contains("not a paper page"))
        // Announced where a person reads (review A6): the run's summary, `inspect` and `inspect --pages`.
        let leftOut = try #require(ScanTailorCLI.formatPagesLeftOut(manifest))
        #expect(leftOut.hasPrefix("Pages left out: 2"))
        #expect(leftOut.contains("  - s1: cover: a dark sheet, not a paper page (") && leftOut.contains("  - s8: cover: "))
        #expect(leftOut.hasPrefix("Pages left out: 2 (s1 is scan 1 of the source PDF, s1L and s1R its left and right halves)"))
        #expect(leftOut.contains("--scope cover-to-cover") && leftOut.contains(#""s1": { "keep": true }"#))
        #expect(ScanTailorCLI.formatPageTable(manifest).contains("Pages left out: 2"))
        #expect(ScanTailorCLI.formatManifestSummary(manifest).contains("  - s8: cover: "))
    }

    @Test("sheets and keep leave the covers in the book")
    func coversKept() async throws {
        for handling in [CoverHandling.sheets, .keep] {
            let manifest = try await Self.pipeline(handling)
                .processGrayscalePages(Self.book(), writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: nil)
                .manifest
            #expect(manifest.pages.count == 8)
            #expect(manifest.prunedPages.isEmpty)
        }
    }

    @Test("A cover with an edit in the adjustments file is kept, and drawn whole (review A4)")
    func editedCoverStays() async throws {
        let adjustments = try PageAdjustments.parse(Data(#"{"version":1,"pages":{"s1":{"keep":true}}}"#.utf8))
        let pipeline = BookPipelineCoordinator(configuration: .init(
            processingDPI: 300, outputDPI: 150, splitMode: .automatic, coverHandling: .auto,
            enableDewarp: false, enableAutomaticFontScaleCalibration: false,
            enablePerspectiveRectification: false, enableDeskMasking: false,
            adjustments: adjustments, stopAfter: .layout
        ))
        let output = try await pipeline
            .processGrayscalePages(Self.book(), writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: nil)
        let manifest = output.manifest
        #expect(manifest.pages.first?.sourcePageIndex == 0)
        #expect(manifest.prunedPages.map(\.sourcePageIndex) == [7])
        // A cover kept by an edit is drawn whole too (review A4).
        let bitmap = output.cleanedBitmapsAtProcessingDPI[0]
        #expect(manifest.pages[0].layoutPlan.sourceContentBox == Rect2I(x: 0, y: 0, width: bitmap.width, height: bitmap.height))
        #expect(manifest.pages[0].dimension?.dimensionClass == .outlier)
    }

    @Test("A rectification or desk-mask switch for a cover drawn whole is reported as ignored (review B6)")
    func coverEditIgnored() async throws {
        let adjustments = try PageAdjustments.parse(Data(#"{"version":1,"scans":{"s1":{"disableDeskMask":true},"s3":{"disableDeskMask":true}}}"#.utf8))
        let manifest = try await BookPipelineCoordinator(configuration: .init(
            processingDPI: 300, outputDPI: 150, splitMode: .automatic, coverHandling: .keep,
            enableDewarp: false, enableAutomaticFontScaleCalibration: false,
            enablePerspectiveRectification: false, enableDeskMasking: false,
            adjustments: adjustments, stopAfter: .layout
        )).processGrayscalePages(Self.book(), writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: nil).manifest
        let ignored = manifest.adjustments?.ignored ?? []
        #expect(ignored.contains { $0.reference == "s1 disableDeskMask" && $0.reason.contains("cover drawn whole") })
        #expect(!ignored.contains { $0.reference.hasPrefix("s3") })
    }

    // MARK: - A kept cover is drawn whole

    @Test("A kept cover is drawn whole: its box is the whole page, it is not deskewed, and it is an outlier")
    func keptCoverDrawnWhole() async throws {
        let output = try await Self.pipeline(.keep)
            .processGrayscalePages(Self.book(), writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: nil)
        let manifest = output.manifest
        for k in [0, 7] {
            let page = manifest.pages[k]
            let bitmap = output.cleanedBitmapsAtProcessingDPI[k]
            #expect(page.layoutPlan.sourceContentBox == Rect2I(x: 0, y: 0, width: bitmap.width, height: bitmap.height))
            #expect(page.skewAngleDegrees == 0)
            #expect(page.dimension?.dimensionClass == .outlier)
        }
        // The pages of text between them are laid out as before.
        #expect(manifest.pages[1].dimension?.dimensionClass == .canonical)
        #expect(manifest.pages[1].layoutPlan.sourceContentBox != Rect2I(x: 0, y: 0, width: 600, height: 750))
    }

    @Test("A cover that is half of a spread is drawn whole; the page beside it is processed as without the cover (review A3)")
    func halfCoverLeavesItsNeighbour() async throws {
        // A flat copy of a spread whose left page is a dark cover: the scan is cropped and split as a flat copy.
        var first = FlatCopyTests.spread().image
        for y in 0..<1550 { for x in 250..<1250 { first.pixels[y * first.width + x] = 60 } }
        let book = [first, FlatCopyTests.spread().image, FlatCopyTests.spread(bodyLines: 31).image, FlatCopyTests.spread().image]
        func run(_ handling: CoverHandling) async throws -> BookProcessingManifest {
            try await BookPipelineCoordinator(configuration: .init(
                processingDPI: 300, outputDPI: 150, splitMode: .automatic,
                autoPruneBlankPages: false, coverHandling: handling,
                enableDewarp: false, enableAutomaticFontScaleCalibration: false,
                enablePerspectiveRectification: true, enableDeskMasking: false,
                stopAfter: .layout
            )).processGrayscalePages(book, writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: nil).manifest
        }
        let kept = try await run(.keep)
        let dropped = try await run(.auto)
        #expect(dropped.prunedPages.map(\.kind) == ["cover"])
        try #require(kept.pages.count == dropped.pages.count + 1)
        #expect(kept.pages[0].splitSide == .leftVerso && kept.pages[0].layoutPlan.sourceContentBox?.minX == 0, "the cover is drawn whole")
        // The scan's geometry and the right page are the same in both runs.
        #expect(kept.sourcePageGeometry[0].detection == dropped.sourcePageGeometry[0].detection)
        #expect(kept.sourcePageGeometry[0].isFlatCopy == dropped.sourcePageGeometry[0].isFlatCopy)
        #expect(kept.sourcePageGeometry[0].cameraPaperMask == dropped.sourcePageGeometry[0].cameraPaperMask)
        #expect(kept.sourcePageSplits[0] == dropped.sourcePageSplits[0])
        let inner = try #require(kept.pages.first { $0.sourcePageIndex == 0 && $0.splitSide == .rightRecto })
        let alone = try #require(dropped.pages.first { $0.sourcePageIndex == 0 && $0.splitSide == .rightRecto })
        #expect(inner.layoutPlan.sourceContentBox == alone.layoutPlan.sourceContentBox)
        #expect(inner.skewAngleDegrees == alone.skewAngleDegrees)
    }

    @Test("The cover half of a rectified spread is cut at the scan's fold mapped back, not at the middle of the scan (review B F3)")
    func coverCutAtTheFold() throws {
        // The paper runs from x 500 to 2500 of a 3000 px scan; rectified, it fills 2000 px, and the fold lies at 58 %.
        let shift = try Homography2D(matrix: [1, 0, 500, 0, 1, 0, 0, 0, 1])
        let fold = PageSplitDecision(
            layoutType: .twoPageSpread, splitLine: GutterSplitLine(centerX: 1160, normalizedCenterX: 0.58), confidence: 0.9
        )
        let cut = try #require(BookPipelineCoordinator.coverCut(
            fold, rectifiedToSource: shift, rectifiedSize: Size2I(width: 2000, height: 2000), sourceSize: Size2I(width: 3000, height: 2000)
        ))
        let line = try #require(cut.splitLine)
        #expect(abs(line.centerX - 1660) < 0.5 && abs(line.tiltDegrees) < 1e-9, "at the fold, not at 1500")
        var scan = GrayscaleBuffer(width: 3000, height: 2000, dpi: 300, initialValue: 235)
        for y in 0..<2000 { for x in 500..<1660 { scan.pixels[y * 3000 + x] = 60 } }   // the cover, to the fold
        let cover = try #require(PageSplitEstimator.split(scan, using: cut, gutterTrimWidth: 24).first { $0.side == .leftVerso })
        #expect(cover.buffer.width == 1660 - 12, "the cover reaches the fold, less half the gutter trim")

        // Under perspective the cut is the image of the fold: a straight line through the images of its ends.
        let tilt = try Homography2D(matrix: [1.1, 0.05, 300, 0.02, 1.0, 40, 0.00004, 0.00002, 1])
        let slanted = try #require(BookPipelineCoordinator.coverCut(
            fold, rectifiedToSource: tilt, rectifiedSize: Size2I(width: 2000, height: 2000), sourceSize: Size2I(width: 3000, height: 2200)
        )?.splitLine)
        for y in [0.0, 2000.0] {
            let p = try #require(tilt.transform(Point2D(x: 1160, y: y)))
            #expect(abs(slanted.x(atY: p.y, height: 2200) - p.x) < 0.01)
        }
    }

    @Test("A cover edit in the adjustments file still wins over the whole page")
    func coverEditWins() async throws {
        let adjustments = try PageAdjustments.parse(Data(#"{"version":1,"pages":{"s1":{"contentBox":{"rect":["0.1in","0.1in","1in","1in"]}}}}"#.utf8))
        let pipeline = BookPipelineCoordinator(configuration: .init(
            processingDPI: 300, outputDPI: 150, splitMode: .automatic, coverHandling: .keep,
            enableDewarp: false, enableAutomaticFontScaleCalibration: false,
            enablePerspectiveRectification: false, enableDeskMasking: false,
            adjustments: adjustments, stopAfter: .layout
        ))
        let manifest = try await pipeline
            .processGrayscalePages(Self.book(), writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: nil)
            .manifest
        #expect(manifest.pages[0].layoutPlan.sourceContentBox == Rect2I(x: 30, y: 30, width: 270, height: 270))
    }

    @Test("Whether a scan is drawn whole is part of its cache key")
    func coverInCacheKey() {
        var job = ScanJob(index: 0, priorGeometry: nil, splitMode: .automatic, splitX: nil, edits: [:])
        let plain = job.cacheDescription
        job.cover = .whole
        #expect(job.cacheDescription != plain)
    }
}

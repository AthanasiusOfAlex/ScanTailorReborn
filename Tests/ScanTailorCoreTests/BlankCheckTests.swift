import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend
@testable import ScanTailorCLI

private struct NullWriter: PDFDocumentWriter, ~Copyable {
    mutating func appendPage(
        bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]
    ) throws(PDFWriteError) {}
    consuming func finalize() throws(PDFWriteError) {}
}

/// An OCR engine that reads no word anywhere (a faint line Vision misses, finding C6).
private struct NoWordsOCR: OCREngine {
    func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] { [] }
}

/// Finding C6 and ruling R5: a page with a line of print is never blank, whatever OCR reads; a blank page is drawn
/// blank wherever it is kept; a blank page left out with glyphs on it is listed.
@Suite("Blank check (finding C6)")
struct BlankCheckTests {
    // MARK: - Evidence

    /// Glyph-sized blocks (0.10 x 0.06 in at `dpi`) in a row from `x0` on baseline `y`, 0.03 in apart.
    static func glyphs(_ count: Int, x0: Int, y: Int, dpi: Int, into gray: inout GrayscaleBuffer, gapInches: Double = 0.03) {
        let h = Int(0.10 * Double(dpi)), w = Int(0.06 * Double(dpi)), gap = Int(gapInches * Double(dpi))
        for g in 0..<count {
            let x = x0 + g * (w + gap)
            for yy in (y - h)..<y { for xx in x..<(x + w) { gray.pixels[yy * gray.width + xx] = 20 } }
        }
    }

    static func fill(_ r: Rect2I, into gray: inout GrayscaleBuffer) {
        for y in r.minY..<r.maxY { for x in r.minX..<r.maxX { gray.pixels[y * gray.width + x] = 20 } }
    }

    static func bitmap(_ gray: GrayscaleBuffer) -> BinaryBitmap {
        var b = BinaryBitmap(width: gray.width, height: gray.height)
        for y in 0..<gray.height { for x in 0..<gray.width where gray.pixels[y * gray.width + x] < 128 { b.setPixel(x: x, y: y, isBlack: true) } }
        return b
    }

    @Test("A row of five glyphs is a line; three are possibly print; a streak and lone specks are neither")
    func evidence() {
        let dpi = 300
        var line = GrayscaleBuffer(width: 600, height: 750, dpi: dpi, initialValue: 235)
        Self.glyphs(8, x0: 150, y: 300, dpi: dpi, into: &line)
        let lineEvidence = BlankEvidence.measure(Self.bitmap(line), dpi: dpi)
        #expect(lineEvidence.longestLine == 8)
        #expect(lineEvidence.hasLine && !lineEvidence.possiblyPrinted)

        var three = GrayscaleBuffer(width: 600, height: 750, dpi: dpi, initialValue: 235)
        Self.glyphs(3, x0: 150, y: 300, dpi: dpi, into: &three)
        let threeEvidence = BlankEvidence.measure(Self.bitmap(three), dpi: dpi)
        #expect(threeEvidence.longestLine == 3)
        #expect(!threeEvidence.hasLine && threeEvidence.possiblyPrinted)

        var streak = GrayscaleBuffer(width: 600, height: 750, dpi: dpi, initialValue: 235)
        Self.fill(Rect2I(x: 300, y: 100, width: 6, height: 500), into: &streak)            // a scanner streak
        for k in 0..<5 { Self.glyphs(1, x0: 100 + 90 * k, y: 200 + 90 * k, dpi: dpi, into: &streak) }   // scattered specks
        let streakEvidence = BlankEvidence.measure(Self.bitmap(streak), dpi: dpi)
        #expect(streakEvidence.longestLine == 1)
        #expect(!streakEvidence.hasLine && !streakEvidence.possiblyPrinted && !streakEvidence.hasPicture)

        var ornament = GrayscaleBuffer(width: 600, height: 750, dpi: dpi, initialValue: 235)
        Self.fill(Rect2I(x: 250, y: 300, width: 120, height: 100), into: &ornament)
        #expect(BlankEvidence.measure(Self.bitmap(ornament), dpi: dpi).hasPicture)

        // Glyphs at the very edge of the slice (leaf edges, a gutter) do not count.
        var edge = GrayscaleBuffer(width: 600, height: 750, dpi: dpi, initialValue: 235)
        Self.glyphs(8, x0: 150, y: 35, dpi: dpi, into: &edge)   // rows 5 to 35, inside the 0.1 in edge
        #expect(BlankEvidence.measure(Self.bitmap(edge), dpi: dpi).longestLine == 0)
    }

    // MARK: - Pipeline

    static func pipeline(prune: Bool = true, adjustments: PageAdjustments = .empty) -> BookPipelineCoordinator {
        BookPipelineCoordinator(configuration: .init(
            processingDPI: 300, outputDPI: 150, splitMode: .automatic,
            autoPruneBlankPages: prune, coverHandling: .keep,
            enableDewarp: false, enableAutomaticFontScaleCalibration: false,
            enablePerspectiveRectification: false, enableDeskMasking: false,
            adjustments: adjustments, stopAfter: .layout
        ))
    }

    static func lowInk(_ draw: (inout GrayscaleBuffer) -> Void) -> GrayscaleBuffer {
        var gray = GrayscaleBuffer(width: 600, height: 750, dpi: 300, initialValue: 235)
        draw(&gray)
        return gray
    }

    /// Text pages with `middle` at index 3 and `last` at the end.
    static func book(middle: GrayscaleBuffer, last: GrayscaleBuffer) -> [GrayscaleBuffer] {
        (0..<3).map { _ in BookScopeTests.paper() } + [middle] + (0..<2).map { _ in BookScopeTests.paper() } + [last]
    }

    static let streakPage = lowInk { fill(Rect2I(x: 300, y: 100, width: 6, height: 500), into: &$0) }
    static let linePage = lowInk { glyphs(9, x0: 150, y: 300, dpi: 300, into: &$0) }
    static let threeGlyphPage = lowInk { glyphs(3, x0: 150, y: 300, dpi: 300, into: &$0) }

    @Test("A low-ink page with a line of glyphs is kept, even when OCR reads no word")
    func lineKept() async throws {
        let manifest = try await Self.pipeline()
            .processGrayscalePages(Self.book(middle: Self.streakPage, last: Self.linePage),
                                   writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
            .manifest
        #expect(manifest.pages.count == 7)
        #expect(manifest.prunedPages.isEmpty)
        #expect(manifest.pages[6].layoutPlan.sourceContentBox != nil)
    }

    @Test("A blank page left out with glyphs in a row short of a line is listed as possibly printed")
    func possiblyPrinted() async throws {
        let manifest = try await Self.pipeline()
            .processGrayscalePages(Self.book(middle: Self.streakPage, last: Self.threeGlyphPage),
                                   writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
            .manifest
        #expect(manifest.prunedPages.map(\.kind) == ["trailingBlank"])
        #expect(manifest.prunedPages.first?.possiblyPrinted == true)
        #expect(manifest.prunedPages.first?.reason.contains("possibly printed") == true)
        let findings = ScanTailorCLI.reviewFindings(manifest)
        let leftOut = findings.filter { $0.page == 0 }
        #expect(leftOut.map(\.scan) == ["s7"])
        #expect(leftOut.first?.lossKinds == ["blank"])
        #expect(ScanTailorCLI.formatReview(findings).contains("left out (s7): "))
    }

    @Test("A blank page is drawn blank wherever it is kept, also without pruning")
    func keptBlankDrawnBlank() async throws {
        for prune in [true, false] {
            let manifest = try await Self.pipeline(prune: prune)
                .processGrayscalePages(Self.book(middle: Self.streakPage, last: Self.streakPage),
                                       writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
                .manifest
            #expect(manifest.pages[3].layoutPlan.sourceContentBox == nil, "the streak is not drawn (prune \(prune))")
            #expect(ScanTailorCLI.reviewFindings(manifest).allSatisfy { $0.page != 4 }, "a streak is not print")
            if !prune {
                #expect(manifest.pages.count == 7)
                #expect(manifest.pages[6].layoutPlan.sourceContentBox == nil)
            }
        }
    }

    @Test("An edited content box keeps a blank page as content")
    func editedBlankStays() async throws {
        let adjustments = try PageAdjustments.parse(Data(#"{"version":1,"pages":{"s4":{"contentBox":{"rect":["0.5in","0.3in","1.5in","2in"]}}}}"#.utf8))
        let manifest = try await Self.pipeline(adjustments: adjustments)
            .processGrayscalePages(Self.book(middle: Self.streakPage, last: BookScopeTests.paper()),
                                   writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
            .manifest
        #expect(manifest.pages[3].layoutPlan.sourceContentBox != nil)
    }

    @Test("A kept page with glyphs in a row short of a line is drawn as found and listed")
    func keptPossiblyPrinted() async throws {
        let manifest = try await Self.pipeline()
            .processGrayscalePages(Self.book(middle: Self.threeGlyphPage, last: BookScopeTests.paper()),
                                   writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
            .manifest
        #expect(manifest.pages[3].layoutPlan.sourceContentBox != nil)
        let finding = ScanTailorCLI.reviewFindings(manifest).first { $0.page == 4 }
        #expect(finding?.reasons.contains { $0.contains("possibly printed") } == true)
    }

    @Test("The paper outline of a spread photo that leaves out one page is not used to mask it (keenan.1993 scan 1)")
    func cameraOutlineGuard() {
        let keenan = CameraPaperMaskResult(maskedFraction: 0.491, paperLeft: 0.487, paperRight: 0.99)
        let desk = CameraPaperMaskResult(maskedFraction: 0.30, paperLeft: 0.196, paperRight: 0.782)
        #expect(BookPipelineCoordinator.paperOutlineMissesAPage(keenan, scanWidth: 7017, scanHeight: 4958))
        #expect(!BookPipelineCoordinator.paperOutlineMissesAPage(desk, scanWidth: 7017, scanHeight: 4958))
        #expect(!BookPipelineCoordinator.paperOutlineMissesAPage(keenan, scanWidth: 4958, scanHeight: 7017), "one page: the outline may be narrow")
    }

    @Test("Pass 1 no longer depends on pruning")
    func fingerprint() {
        let a = Self.pipeline(prune: true).pass1Fingerprint(effectivePageSize: nil, accelerator: PortableComputeAccelerator(), ocrEngine: nil)
        let b = Self.pipeline(prune: false).pass1Fingerprint(effectivePageSize: nil, accelerator: PortableComputeAccelerator(), ocrEngine: nil)
        #expect(a == b)
    }

    @Test("Records written before the blank check had evidence still decode")
    func legacyRecord() throws {
        let json = #"{"sourcePageIndex":0,"splitSide":"single","inkDensity":0.001,"reason":"Blank","kind":"leadingBlank"}"#
        let record = try JSONDecoder().decode(PrunedPageRecord.self, from: Data(json.utf8))
        #expect(record.possiblyPrinted == nil)
    }
}

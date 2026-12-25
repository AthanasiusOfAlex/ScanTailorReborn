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

/// An OCR engine that fails on every page.
private struct FailingOCR: OCREngine {
    func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] {
        throw .recognitionFailed(reason: "test")
    }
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
        for k in 0..<5 { Self.fill(Rect2I(x: 100 + 90 * k, y: 200 + 90 * k, width: 12, height: 15), into: &streak) }   // specks, 0.05 in
        let streakEvidence = BlankEvidence.measure(Self.bitmap(streak), dpi: dpi)
        #expect(streakEvidence.longestLine == 1 && streakEvidence.markCount == 0)
        #expect(!streakEvidence.hasLine && !streakEvidence.possiblyPrinted && !streakEvidence.hasPicture)
        #expect(streakEvidence.holdsOnlySpecksAndStreaks)

        // Glyph-sized blocks scattered over the page are more than specks: each is a mark.
        var scattered = GrayscaleBuffer(width: 600, height: 750, dpi: dpi, initialValue: 235)
        for k in 0..<5 { Self.glyphs(1, x0: 100 + 90 * k, y: 200 + 90 * k, dpi: dpi, into: &scattered) }
        let scatteredEvidence = BlankEvidence.measure(Self.bitmap(scattered), dpi: dpi)
        #expect(scatteredEvidence.longestLine == 1 && scatteredEvidence.markCount == 5)
        #expect(scatteredEvidence.possiblyPrinted && !scatteredEvidence.holdsOnlySpecksAndStreaks)

        var ornament = GrayscaleBuffer(width: 600, height: 750, dpi: dpi, initialValue: 235)
        Self.fill(Rect2I(x: 250, y: 300, width: 120, height: 100), into: &ornament)
        #expect(BlankEvidence.measure(Self.bitmap(ornament), dpi: dpi).hasPicture)

        // Glyphs at the very edge of the slice (leaf edges, a gutter) do not count.
        var edge = GrayscaleBuffer(width: 600, height: 750, dpi: dpi, initialValue: 235)
        Self.glyphs(8, x0: 150, y: 35, dpi: dpi, into: &edge)   // rows 5 to 35, inside the 0.1 in edge
        #expect(BlankEvidence.measure(Self.bitmap(edge), dpi: dpi).longestLine == 0)
        #expect(BlankEvidence.measure(Self.bitmap(edge), dpi: dpi).edgeBandMarks == 8, "but they are counted as what the check cannot judge")
        #expect(streakEvidence.edgeBandMarks == 0)
    }

    /// A hairline outline (a figure, a frame) `stroke` px wide.
    static func outline(_ r: Rect2I, stroke: Int, into gray: inout GrayscaleBuffer) {
        fill(Rect2I(x: r.minX, y: r.minY, width: r.width, height: stroke), into: &gray)
        fill(Rect2I(x: r.minX, y: r.maxY - stroke, width: r.width, height: stroke), into: &gray)
        fill(Rect2I(x: r.minX, y: r.minY, width: stroke, height: r.height), into: &gray)
        fill(Rect2I(x: r.maxX - stroke, y: r.minY, width: stroke, height: r.height), into: &gray)
    }

    /// A straight line `width` px wide from `(x0, y0)` to `(x1, y1)`.
    static func segment(from p0: (Int, Int), to p1: (Int, Int), width: Int, into gray: inout GrayscaleBuffer) {
        let steps = max(abs(p1.0 - p0.0), abs(p1.1 - p0.1))
        for t in 0...steps {
            let x = p0.0 + (p1.0 - p0.0) * t / max(1, steps), y = p0.1 + (p1.1 - p0.1) * t / max(1, steps)
            fill(Rect2I(x: x, y: y, width: width, height: width), into: &gray)
        }
    }

    /// A lone number of two glyphs ("12"): two glyph blocks side by side.
    static let loneNumberPage = lowInk { glyphs(2, x0: 270, y: 400, dpi: 300, into: &$0) }
    /// A figure in outline, 1.2 x 0.9 in, of 0.01 in strokes: too sparse for a picture.
    static let hairlineFigurePage = lowInk { outline(Rect2I(x: 120, y: 150, width: 360, height: 270), stroke: 3, into: &$0) }

    @Test("A lone number and a figure in outline are marks; slanted streaks, a band of leaf edges and specks are not (review A1)")
    func marks() {
        let dpi = 300
        let number = BlankEvidence.measure(Self.bitmap(Self.loneNumberPage), dpi: dpi)
        #expect(number.markCount == 2 && number.longestLine == 2 && !number.hasLine && !number.hasPicture)
        #expect(number.possiblyPrinted)
        #expect(number.possiblePrint(dpi: dpi)?.contains("2 marks larger than a speck") == true)

        let figure = BlankEvidence.measure(Self.bitmap(Self.hairlineFigurePage), dpi: dpi)
        #expect(!figure.hasPicture, "too sparse for a picture")
        #expect(figure.markCount == 1 && figure.possiblyPrinted)
        #expect(figure.largestMark == Rect2I(x: 120, y: 150, width: 360, height: 270))

        var streaks = GrayscaleBuffer(width: 600, height: 750, dpi: dpi, initialValue: 235)
        Self.segment(from: (100, 100), to: (400, 650), width: 2, into: &streaks)                // a slanted hair
        for k in 0..<3 { Self.segment(from: (450 + 4 * k, 80), to: (500 + 4 * k, 680), width: 1, into: &streaks) }   // leaf edges
        Self.fill(Rect2I(x: 200, y: 100, width: 4, height: 30), into: &streaks)             // a piece of a streak, 0.1 in
        Self.fill(Rect2I(x: 250, y: 300, width: 15, height: 12), into: &streaks)            // a speck
        let streakEvidence = BlankEvidence.measure(Self.bitmap(streaks), dpi: dpi)
        #expect(streakEvidence.markCount == 0)
        #expect(streakEvidence.holdsOnlySpecksAndStreaks)
    }

    /// A "2" of `h` px (top bar, diagonal, foot), 2 px strokes, with its top left at `(x, y)`.
    static func two(x: Int, y: Int, h: Int, into gray: inout GrayscaleBuffer) {
        let w = h * 2 / 3
        fill(Rect2I(x: x, y: y, width: w, height: 2), into: &gray)
        segment(from: (x + w - 2, y + 1), to: (x, y + h - 2), width: 2, into: &gray)
        fill(Rect2I(x: x, y: y + h - 2, width: w, height: 2), into: &gray)
    }

    /// A "0" of `h` px, an outline 2 px thick, with its top left at `(x, y)`.
    static func zero(x: Int, y: Int, h: Int, into gray: inout GrayscaleBuffer) {
        outline(Rect2I(x: x, y: y, width: h * 2 / 3, height: h), stroke: 2, into: &gray)
    }

    /// The folio "20" in figures 0.06 in tall (old-style figures of 10 pt type) at the foot of the page.
    static let smallFolioPage = lowInk { two(x: 285, y: 650, h: 18, into: &$0); zero(x: 300, y: 650, h: 18, into: &$0) }
    /// The folio "11" in figures 0.067 in tall, each "1" a bar 0.01 in thick.
    static let onesFolioPage = lowInk { fill(Rect2I(x: 290, y: 650, width: 3, height: 20), into: &$0); fill(Rect2I(x: 303, y: 650, width: 3, height: 20), into: &$0) }

    @Test("Two small figures side by side, a folio of \"1\"s, or one small glyph make a page possibly printed; leaf-edge fragments and dust do not (review B F1)")
    func smallFigures() {
        let dpi = 300
        let folio = BlankEvidence.measure(Self.bitmap(Self.smallFolioPage), dpi: dpi)
        #expect(folio.markCount == 0 && folio.longestLine < BlankEvidence.possibleGlyphs, "under 0.08 in and only two")
        #expect(folio.figurePairs == 1 && folio.possiblyPrinted)
        #expect(folio.possiblePrint(dpi: dpi)?.contains("1 pair of figures of type size side by side") == true)

        let ones = BlankEvidence.measure(Self.bitmap(Self.onesFolioPage), dpi: dpi)
        #expect(ones.markCount == 0 && ones.smallGlyphCount == 0)
        #expect(ones.figurePairs == 1 && ones.possiblyPrinted)

        let lone = BlankEvidence.measure(Self.bitmap(Self.lowInk { Self.zero(x: 300, y: 400, h: 18, into: &$0) }), dpi: dpi)
        #expect(lone.figurePairs == 0 && lone.smallGlyphCount == 1 && lone.possiblyPrinted)
        #expect(lone.possiblePrint(dpi: dpi)?.contains("1 small piece shaped like a glyph") == true)

        let dust = BlankEvidence.measure(Self.bitmap(Self.lowInk {
            Self.fill(Rect2I(x: 290, y: 650, width: 3, height: 20), into: &$0)      // leaf-edge fragments of two heights
            Self.fill(Rect2I(x: 299, y: 650, width: 3, height: 27), into: &$0)
            Self.fill(Rect2I(x: 400, y: 300, width: 3, height: 20), into: &$0)      // two almost touching
            Self.fill(Rect2I(x: 404, y: 300, width: 3, height: 20), into: &$0)
            Self.fill(Rect2I(x: 150, y: 200, width: 12, height: 17), into: &$0)     // a blot 0.04 x 0.057 in
            Self.fill(Rect2I(x: 200, y: 500, width: 6, height: 14), into: &$0)      // dust 0.047 in tall
        }), dpi: dpi)
        #expect(dust.figurePairs == 0 && dust.smallGlyphCount == 0 && dust.markCount == 0)
        #expect(dust.holdsOnlySpecksAndStreaks)
    }

    /// A page whose only print is a separator rule, 1.5 in by 0.01 in.
    static let rulePage = lowInk { fill(Rect2I(x: 75, y: 375, width: 450, height: 3), into: &$0) }

    @Test("A printed rule is possibly print; a streak near vertical is not (review B P5)")
    func rules() async throws {
        let dpi = 300
        let rule = BlankEvidence.measure(Self.bitmap(Self.rulePage), dpi: dpi)
        #expect(rule.markCount == 0 && rule.ruleCount == 1 && rule.possiblyPrinted)
        #expect(rule.possiblePrint(dpi: dpi)?.contains("1 horizontal rule (1.50 in long)") == true)
        var slanted = GrayscaleBuffer(width: 600, height: 750, dpi: dpi, initialValue: 235)
        Self.segment(from: (200, 100), to: (290, 450), width: 2, into: &slanted)   // 75 degrees, as donagan.1977 s14's hairline
        #expect(BlankEvidence.measure(Self.bitmap(slanted), dpi: dpi).holdsOnlySpecksAndStreaks)
        #expect(BlankEvidence.measure(Self.bitmap(Self.streakPage), dpi: dpi).ruleCount == 0)
        let manifest = try await Self.pipeline()
            .processGrayscalePages(Self.book(middle: Self.streakPage, last: Self.rulePage),
                                   writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
            .manifest
        #expect(manifest.prunedPages.first?.possiblyPrinted == true, "a page of a rule left out is listed")
    }

    @Test("A kept or left-out page whose only print is a small folio is listed as possibly printed (review B F1)")
    func smallFolioListed() async throws {
        for folio in [Self.smallFolioPage, Self.onesFolioPage] {
            let kept = try await Self.pipeline()
                .processGrayscalePages(Self.book(middle: folio, last: BookScopeTests.paper()),
                                       writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
                .manifest
            #expect(kept.pages[3].blankEvidence?.possiblyPrinted == true)
            let finding = ScanTailorCLI.reviewFindings(kept).first { $0.page == 4 }
            #expect(finding?.reasons.contains { $0.contains("possibly printed") && $0.contains("figures of type size") } == true)

            let leftOut = try await Self.pipeline()
                .processGrayscalePages(Self.book(middle: Self.streakPage, last: folio),
                                       writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
                .manifest
            #expect(leftOut.prunedPages.first?.possiblyPrinted == true)
            #expect(ScanTailorCLI.reviewFindings(leftOut).filter { $0.page == 0 }.map(\.scan) == ["s7"])
        }
    }

    @Test("On a page drawn blank the loss guard counts a compact print-sized cluster, and a long one in the edge band (review B F1)")
    func blankPageClustersCounted() async throws {
        let manifest = try await Self.pipeline()
            .processGrayscalePages(Self.book(middle: Self.streakPage, last: BookScopeTests.paper()),
                                   writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
            .manifest
        #expect(manifest.pages[3].layoutPlan.sourceContentBox == nil && manifest.pages[3].blankEvidence?.pageSize != nil)
        func lines(adding piece: Rect2I, bandMarks: Int = 0) -> [String] {
            var m = manifest
            m.pages[3].layoutPlan.rejectedClusters = (m.pages[3].layoutPlan.rejectedClusters ?? [])
                + [ContentBoxDetector.RejectedCluster(box: piece, reason: .blankPage)]
            m.pages[3].blankEvidence?.edgeBandMarks = bandMarks
            return ScanTailorCLI.reviewFindings(m).first { $0.page == 4 }?.reasons ?? []
        }
        // A folio-sized cluster the detector kept on the page, now laid out blank.
        #expect(lines(adding: Rect2I(x: 285, y: 650, width: 33, height: 18)).contains { $0.contains("drawn blank") })
        // A long cluster wholly inside the page: the blank check saw its pixels (a slanted hairline's box).
        #expect(!lines(adding: Rect2I(x: 100, y: 100, width: 60, height: 300)).contains { $0.contains("drawn blank") })
        // A long thick one reaching into the edge band, where pieces of type size stand: a line of type.
        #expect(lines(adding: Rect2I(x: 120, y: 720, width: 360, height: 24), bandMarks: 6).contains { $0.contains("drawn blank") })
        // The same where the band holds only specks and streaks: a slanted hairline running into it (donagan.1977 s14).
        #expect(!lines(adding: Rect2I(x: 2, y: 300, width: 80, height: 300)).contains { $0.contains("drawn blank") })
    }

    @Test("Records written before marks were counted decode with none")
    func legacyEvidence() throws {
        let json = #"{"glyphCount":2,"longestLine":1,"pictureCount":0}"#
        let evidence = try JSONDecoder().decode(BlankEvidence.self, from: Data(json.utf8))
        #expect(evidence.markCount == 0 && evidence.largestMark == nil && !evidence.possiblyPrinted)
        #expect(evidence.figurePairs == 0 && evidence.smallGlyphCount == 0 && evidence.ruleCount == 0 && evidence.pageSize == nil)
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

    @Test("The second read of what OCR leaves out does not decide which pages are blank")
    func secondReadDoesNotDecide() async throws {
        struct Reads: OCREngine {
            func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] {
                [RecognizedTextObservation(text: "word", confidence: 0.95, boundingBox: Rect2D(x: 0.1, y: 0.1, width: 0.8, height: 0.8))]
            }
        }
        // The last page holds a lone hollow figure: print the fill reads, and no line that keeps the page by itself.
        let figure = Self.lowInk { gray in
            Self.fill(Rect2I(x: 300, y: 300, width: 30, height: 44), into: &gray)
            for y in 308..<336 { for x in 308..<322 { gray.pixels[y * gray.width + x] = 235 } }
        }
        let filled = GapFillingOCREngine(primary: NoWordsOCR(), blockFiller: Reads(), lineFiller: Reads(), figureFiller: Reads())
        func pruned(_ engine: any OCREngine) async throws -> [String?] {
            try await Self.pipeline()
                .processGrayscalePages(Self.book(middle: Self.streakPage, last: figure),
                                       writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: engine)
                .manifest.prunedPages.map(\.kind)
        }
        // The filled engine by itself reads the word at the resolution of the check, and a word keeps the page.
        let check = PortableComputeAccelerator().downsampleBinaryTo300DPI(Self.bitmap(figure))
        #expect(try await filled.recognizeText(in: check, dpi: 150, languages: ["en-US"]).map(\.text) == ["word"])
        #expect(try await pruned(Reads()) == [])
        #expect(try await pruned(filled) == ["trailingBlank"])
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
        #expect(manifest.prunedPages.first?.reason.hasPrefix("blank page after the last page with print (") == true)
        #expect(manifest.prunedPages.first?.reason.contains("% ink; no line of print, and OCR read no word)") == true)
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

    @Test("A kept page with a lone number or a figure in outline is drawn as found and listed, never erased (review A1)")
    func keptMarksDrawn() async throws {
        for page in [Self.loneNumberPage, Self.hairlineFigurePage] {
            let manifest = try await Self.pipeline()
                .processGrayscalePages(Self.book(middle: page, last: BookScopeTests.paper()),
                                       writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
                .manifest
            #expect(manifest.pages.count == 7)
            #expect(manifest.pages[3].blankEvidence?.possiblyPrinted == true)
            #expect(manifest.pages[3].layoutPlan.sourceContentBox != nil, "not laid out blank")
            let finding = ScanTailorCLI.reviewFindings(manifest).first { $0.page == 4 }
            #expect(finding?.reasons.contains { $0.contains("possibly printed") && $0.contains("mark") } == true)
        }
    }

    @Test("A blank page left out with a mark on it is listed as possibly printed (review A1)")
    func leftOutMarksListed() async throws {
        let manifest = try await Self.pipeline()
            .processGrayscalePages(Self.book(middle: Self.streakPage, last: Self.loneNumberPage),
                                   writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
            .manifest
        #expect(manifest.prunedPages.map(\.kind) == ["trailingBlank"])
        #expect(manifest.prunedPages.first?.possiblyPrinted == true)
        #expect(manifest.prunedPages.first?.reason.contains("possibly printed: 2 marks larger than a speck") == true)
        let leftOut = ScanTailorCLI.reviewFindings(manifest).filter { $0.page == 0 }
        #expect(leftOut.map(\.scan) == ["s7"])
        #expect(leftOut.first?.reasons.first?.contains("2 marks larger than a speck and not a streak") == true)
    }

    @Test("Without OCR only specks and streaks make a page blank (review A1)")
    func withoutOCR() async throws {
        let manifest = try await Self.pipeline()
            .processGrayscalePages(Self.book(middle: Self.hairlineFigurePage, last: Self.streakPage),
                                   writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: nil)
            .manifest
        #expect(manifest.pages.count == 6, "the streak page at the end is blank and left out")
        #expect(manifest.pages[3].blankEvidence == nil, "the figure page is not blank")
        #expect(manifest.prunedPages.first?.reason.contains("OCR words") == false, "no OCR ran")
        #expect(manifest.prunedPages.first?.reason.contains("nothing but specks and streaks") == true)
    }

    @Test("When OCR fails, a blank page's reason says so, not 0 OCR words (review B D3)")
    func ocrFailed() async throws {
        let manifest = try await Self.pipeline()
            .processGrayscalePages(Self.book(middle: Self.linePage, last: Self.streakPage),
                                   writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: FailingOCR())
            .manifest
        let reason = try #require(manifest.prunedPages.first?.reason)
        #expect(!reason.contains("OCR read no word"), "\(reason)")
        #expect(reason.contains("OCR failed"), "\(reason)")
    }

    @Test("On a page drawn blank a streak-shaped piece at the slice's edge raises no line; a compact one does (review A1, singer.1994 s5)")
    func edgeOfBlankPage() async throws {
        let manifest = try await Self.pipeline()
            .processGrayscalePages(Self.book(middle: Self.streakPage, last: BookScopeTests.paper()),
                                   writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
            .manifest
        #expect(manifest.pages[3].layoutPlan.sourceContentBox == nil && manifest.pages[3].blankEvidence?.holdsOnlySpecksAndStreaks == true)
        func lines(adding piece: Rect2I) -> [String] {
            var m = manifest
            m.pages[3].layoutPlan.rejectedClusters = (m.pages[3].layoutPlan.rejectedClusters ?? [])
                + [ContentBoxDetector.RejectedCluster(box: piece, reason: .outerEdge)]
            return ScanTailorCLI.reviewFindings(m).first { $0.page == 4 }?.reasons ?? []
        }
        // A piece of a hairline in the edge band the blank check does not look at (singer.1994 s5: 25 x 136 px at 600 DPI).
        #expect(!lines(adding: Rect2I(x: 2, y: 300, width: 10, height: 45)).contains { $0.contains("drawn blank") })
        // A compact piece there (a number at the edge) is reported.
        #expect(lines(adding: Rect2I(x: 2, y: 300, width: 40, height: 30)).contains { $0.contains("drawn blank") })
    }

    @Test("On a page drawn blank a line of type in the edge band is reported; only a thin streak is not (review B F2)")
    func lineAtEdgeOfBlankPage() async throws {
        let manifest = try await Self.pipeline()
            .processGrayscalePages(Self.book(middle: Self.streakPage, last: BookScopeTests.paper()),
                                   writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
            .manifest
        #expect(manifest.pages[3].layoutPlan.sourceContentBox == nil)
        func lines(adding piece: Rect2I) -> [String] {
            var m = manifest
            m.pages[3].layoutPlan.rejectedClusters = (m.pages[3].layoutPlan.rejectedClusters ?? [])
                + [ContentBoxDetector.RejectedCluster(box: piece, reason: .outerEdge)]
            return ScanTailorCLI.reviewFindings(m).first { $0.page == 4 }?.reasons ?? []
        }
        // "Printed in Belgium" at the foot, 0.08 x 1.2 in (300 DPI): long, but no streak.
        #expect(lines(adding: Rect2I(x: 120, y: 728, width: 360, height: 24)).contains { $0.contains("drawn blank") })
        // A piece of a hairline 0.04 in thick (singer.1994 s5's, 25 px at 600 DPI) is a streak.
        #expect(!lines(adding: Rect2I(x: 2, y: 300, width: 12, height: 68)).contains { $0.contains("drawn blank") })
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

    // MARK: - Between 1 % and 2 % ink (session 9: long.2015 p23)

    /// A page of 5 x 7 in at 300 dpi.
    static func sheet(_ draw: (inout GrayscaleBuffer) -> Void) -> GrayscaleBuffer {
        var gray = GrayscaleBuffer(width: 1500, height: 2100, dpi: 300, initialValue: 235)
        draw(&gray)
        return gray
    }

    /// The edges of the leaves underneath: a bar 0.3 in wide of upright lines broken here and there, 1.7 % of the page.
    /// The lengths follow no pattern: breaks that shift evenly from line to line read as a page set askew.
    /// At `x` = 1300 the detector knows them for a page-edge stack; farther in, at 1140, it takes them for the body
    /// (long.2015 p23: 0.9 in from the edge).
    static func leafEdges(x: Int = 1300, into gray: inout GrayscaleBuffer) {
        var seed: UInt64 = 7
        for k in 0..<10 {
            var y = 100
            while y < 1980 {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let length = 120 + Int((seed >> 33) % 260)
                fill(Rect2I(x: x + 9 * k, y: y, width: 3, height: min(length, 1980 - y)), into: &gray)
                y += length + 4
            }
        }
    }

    static func ink(_ gray: GrayscaleBuffer) -> Double {
        Double(gray.pixels.filter { $0 < 128 }.count) / Double(gray.pixels.count)
    }

    static func layout(of last: GrayscaleBuffer) async throws -> BookProcessingManifest {
        let text = BookScopeTests.paper(width: 1500, height: 2100)
        return try await pipeline(prune: false)
            .processGrayscalePages([text, text, text, last, text], writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
            .manifest
    }

    @Test("A page that holds only a bar of leaf edges, 1.7 % ink, is drawn blank", arguments: [1300, 1140])
    func leafEdgesOnlyAreBlank(x: Int) async throws {
        let page = Self.sheet { Self.leafEdges(x: x, into: &$0) }
        #expect(Self.ink(page) > 0.014 && Self.ink(page) < 0.019)
        let manifest = try await Self.layout(of: page)
        #expect(manifest.pages.count == 5)
        #expect(manifest.pages[3].layoutPlan.sourceContentBox == nil, "\(String(describing: manifest.pages[3].blankEvidence))")
        #expect(manifest.pages[3].blankEvidence != nil, "blank by the blank check, not for want of clusters")
    }

    @Test("A sparse printed page of 1.5 to 1.8 % ink stays a page: six letters beside the bar of leaf edges, or six large letters alone")
    func sparsePrintIsNotBlank() async throws {
        let besideTheBar = Self.sheet { gray in
            Self.leafEdges(x: 1140, into: &gray)
            Self.glyphs(6, x0: 500, y: 700, dpi: 300, into: &gray)
        }
        // Letters 0.25 x 0.35 in, taller than the glyphs the check counts in a row: each is a picture to it.
        let large = Self.sheet { gray in
            for k in 0..<6 { Self.fill(Rect2I(x: 300 + 110 * k, y: 600, width: 75, height: 105), into: &gray) }
        }
        for (page, titleIsDrawn) in [(besideTheBar, false), (large, true)] {
            #expect(Self.ink(page) > 0.014 && Self.ink(page) < 0.019)
            let manifest = try await Self.layout(of: page)
            #expect(manifest.pages.count == 5)
            let box = try #require(manifest.pages[3].layoutPlan.sourceContentBox, "the page is not blank")
            if titleIsDrawn {
                #expect(box.minX <= 305 && box.maxX >= 920 && box.minY <= 605 && box.maxY >= 700, "\(box) holds the title")
            } else {
                // Beside a bar with so much more ink the detector can take the short title for a smudge in the margin
                // (as before this check reached 2 %): then the loss guard lists the page, since it is not blank.
                let drawn = manifest.pages[3].layoutPlan.retainedClusterBoxes.contains { $0.minX <= 502 && $0.minY <= 702 && $0.maxY < 800 }
                let listed = ScanTailorCLI.reviewFindings(manifest).contains { $0.page == 4 && $0.lossKinds.contains("outside") }
                #expect(drawn || listed, "\(manifest.pages[3].layoutPlan.retainedClusterBoxes)")
            }
        }
    }

    /// Leaf edges: a bar of `strokes` upright lines 0.05 in apart, broken here and there, each piece longer than a figure
    /// and none joined to its neighbour (ten of them: 1.8 % of the page). The folio "12" is printed at their head: the "1"
    /// on one line, the "2" across the next, so that to the blank check they are parts of two streaks.
    static func bar(strokes: Int = 10, folio: Bool) -> GrayscaleBuffer {
        sheet { gray in
            var seed: UInt64 = 7
            for k in 0..<strokes {
                var y = 100
                while y < 1980 {
                    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    let length = 220 + Int((seed >> 33) % 260)
                    let end = 1980 - (y + length) < 150 ? 1980 : y + length
                    fill(Rect2I(x: 1250 + 14 * k, y: y, width: 3, height: end - y), into: &gray)
                    y = end + 6
                }
            }
            if folio {
                fill(Rect2I(x: 1291, y: 110, width: 5, height: 33), into: &gray)
                for r in [Rect2I(x: 1300, y: 110, width: 17, height: 4), Rect2I(x: 1313, y: 110, width: 4, height: 18),
                          Rect2I(x: 1300, y: 124, width: 17, height: 4), Rect2I(x: 1300, y: 124, width: 4, height: 19),
                          Rect2I(x: 1300, y: 139, width: 17, height: 4)] { fill(r, into: &gray) }
            }
        }
    }

    static let onlyEdges = "of it is ink, taken for the edges of the leaves under it; look at the scan"

    @Test("A page drawn blank although 1 % or more of it is ink is listed, with the entry that draws it", arguments: [false, true])
    func inkTakenForLeafEdgesIsListed(folio: Bool) async throws {
        let page = Self.bar(folio: folio)
        #expect(Self.ink(page) > 0.014 && Self.ink(page) < 0.019)
        let manifest = try await Self.layout(of: page)
        try #require(manifest.pages.count == 5)
        #expect(manifest.pages[3].layoutPlan.sourceContentBox == nil, "the page is drawn blank")
        #expect(manifest.pages[3].blankEvidence?.possiblyPrinted == false, "nothing else would name the page")
        let finding = try #require(ScanTailorCLI.reviewFindings(manifest).first { $0.page == 4 })
        #expect(finding.lossKinds == ["blank"])
        #expect(finding.reasons.contains { $0.hasPrefix("the page is drawn blank although 1.") && $0.hasSuffix(Self.onlyEdges) }, "\(finding.reasons)")
        // The manifest read back says the same; so does the table of `inspect`.
        let read = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONEncoder().encode(manifest))
        #expect(ScanTailorCLI.reviewFindings(read).first { $0.page == 4 }?.reasons == finding.reasons)
        #expect(ScanTailorCLI.formatPageTable(read).contains(Self.onlyEdges))

        // The entry it gives draws the ink.
        let suggestion = try #require(finding.suggestion)
        let entry = suggestion.components(separatedBy: "  (")[0]
        let adjustments = try PageAdjustments.parse(Data("{\"version\":1,\"pages\":{\(entry)}}".utf8))
        let text = BookScopeTests.paper(width: 1500, height: 2100)
        let again = try await Self.pipeline(prune: false, adjustments: adjustments)
            .processGrayscalePages([text, text, text, page, text], writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
            .manifest
        let box = try #require(again.pages[3].layoutPlan.sourceContentBox)
        #expect(box.minX <= 1252 && box.maxX >= 1377 && box.minY <= 110 && box.maxY >= 1970, "\(box)")
        #expect(!ScanTailorCLI.reviewFindings(again).contains { $0.page == 4 && $0.reasons.contains { $0.contains("drawn blank") } })
    }

    @Test("Leaf edges of 2 % ink and more, which the blank check subtracts, are listed with all their ink", arguments: [false, true])
    func subtractedLeafEdgesAreListed(folio: Bool) async throws {
        let page = Self.bar(strokes: 16, folio: folio)
        let ink = Self.ink(page)
        #expect(ink > 0.021 && ink < 0.03)
        let manifest = try await Self.layout(of: page)
        try #require(manifest.pages.count == 5)
        #expect(manifest.pages[3].layoutPlan.sourceContentBox == nil, "the page is drawn blank")
        #expect(abs((manifest.pages[3].inkDensity ?? 0) - ink) < 0.002)
        let finding = try #require(ScanTailorCLI.reviewFindings(manifest).first { $0.page == 4 })
        #expect(finding.reasons.contains { $0.hasPrefix("the page is drawn blank although 2.") && $0.hasSuffix(Self.onlyEdges) }, "\(finding.reasons)")

        let text = BookScopeTests.paper(width: 1500, height: 2100)
        let atTheEnd = try await Self.pipeline()
            .processGrayscalePages([text, text, text, page], writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: nil).manifest
        #expect(atTheEnd.pages.count == 3)
        let line = ScanTailorCLI.formatPagesLeftOut(atTheEnd) ?? ""
        #expect(line.contains("that ink was taken for the edges of the leaves") && !line.contains("0.00 % ink"), "\(line)")
    }

    @Test("Such a page at an end of the book is left out, and its line says that the ink was taken for leaf edges", arguments: [false, true])
    func inkTakenForLeafEdgesAtTheEnd(ocr: Bool) async throws {
        func leftOut(_ page: GrayscaleBuffer, first: Bool) async throws -> String {
            let text = BookScopeTests.paper(width: 1500, height: 2100)
            let manifest = try await Self.pipeline()
                .processGrayscalePages(first ? [page, text, text, text] : [text, text, text, page], writer: NullWriter(),
                                       accelerator: PortableComputeAccelerator(), ocrEngine: ocr ? NoWordsOCR() : nil)
                .manifest
            #expect(manifest.pages.count == 3)
            return ScanTailorCLI.formatPagesLeftOut(manifest) ?? ""
        }
        for first in [false, true] {
            let line = try await leftOut(Self.bar(folio: true), first: first)
            #expect(line.contains("that ink was taken for the edges of the leaves under the page: look at the scan"), "\(line)")
        }
        // Under 1 % nothing is added.
        let few = try await leftOut(Self.bar(strokes: 5, folio: false), first: false)
        #expect(few.contains("% ink") && !few.contains("edges of the leaves"), "\(few)")
    }

    @Test("A page of as much ink that is possibly printed and yet has no box is not said to be drawn as found")
    func possiblyPrintedAndBlank() async throws {
        // Two of these strokes touch, and make a mark; the detector still leaves the whole bar out as a page-edge stack.
        let manifest = try await Self.layout(of: Self.sheet { Self.leafEdges(into: &$0) })
        try #require(manifest.pages.count == 5)
        #expect(manifest.pages[3].layoutPlan.sourceContentBox == nil && manifest.pages[3].blankEvidence?.possiblyPrinted == true)
        let finding = try #require(ScanTailorCLI.reviewFindings(manifest).first { $0.page == 4 })
        #expect(finding.lossKinds == ["blank"] && finding.suggestion != nil)
        #expect(finding.reasons.contains { $0.hasSuffix(Self.onlyEdges) } && !finding.reasons.contains { $0.contains("drawn as found") }, "\(finding.reasons)")
    }

    @Test("A page without a content box of which 1 % is ink is listed whatever the reason; a manifest that does not say so is not")
    func inkOnAPageWithoutABox() throws {
        func findings(_ density: Double?) -> [ScanTailorCLI.PageReviewFinding] {
            ScanTailorCLI.reviewFindings(PageReviewLossTests.book { pages in
                pages[2] = PageReviewLossTests.page(2, rejected: [.init(box: Rect2I(x: 600, y: 700, width: 30, height: 12), reason: .speck)], box: nil)
                pages[2].inkDensity = density
            })
        }
        #expect(findings(nil).isEmpty && findings(0.0099).isEmpty)
        let finding = try #require(findings(0.0123).first)
        #expect(finding.page == 3 && finding.lossKinds == ["blank"])
        #expect(finding.reasons == ["the page is drawn blank although 1.23 % of it is ink, none of it taken for print; look at the scan"])
        #expect(finding.suggestion?.contains("[\"1.00in\", \"1.16in\", \"1.05in\", \"1.19in\"]") == true, "\(finding.suggestion ?? "")")
    }

    @Test("A page of leaf edges with less than 1 % ink is drawn blank and not listed, as before")
    func fewLeafEdgesAreNotListed() async throws {
        let page = Self.bar(strokes: 5, folio: false)
        #expect(Self.ink(page) > 0.007 && Self.ink(page) < 0.0095)
        let manifest = try await Self.layout(of: page)
        try #require(manifest.pages.count == 5)
        #expect(manifest.pages[3].layoutPlan.sourceContentBox == nil)
        #expect(!ScanTailorCLI.reviewFindings(manifest).contains { $0.page == 4 })
    }
}

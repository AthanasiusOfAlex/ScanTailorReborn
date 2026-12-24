import Foundation
import ScanTailorCLI
import ScanTailorContracts
import ScanTailorCore
import ScanTailorPipeline
import ScanTailorPortableBackend
import Testing

/// The line that says what the scale of a run rests on (ruling R2), the doubt about an unusual body type, and the
/// manifest field behind both.
@Suite("Scale report")
struct ScaleReportTests {

    // MARK: - The line, basis by basis

    @Test("A declared scale: basis, body type and page")
    func declared() throws {
        let manifest = Self.manifest(estimate: Self.estimate(body: 9.65), canvas: Size2I(width: 3119, height: 4562))
        #expect(manifest.scaleBasis == .declared && manifest.scaleGiven == nil)
        #expect(ScanTailorCLI.formatScaleLine(manifest)
            == "Scale: as the source declares. Body type about 9.7 pt, page 5.20 x 7.60 in.")
    }

    @Test("A declared scale without measured type names the page only")
    func declaredWithoutType() {
        let manifest = Self.manifest(estimate: nil, canvas: Size2I(width: 3600, height: 5400))
        #expect(ScanTailorCLI.formatScaleLine(manifest) == "Scale: as the source declares. Page 6.00 x 9.00 in.")
    }

    @Test("A scale judged from the type says why, what it was set to, and what to give when the size is known")
    func judged() {
        let manifest = Self.manifest(
            estimate: Self.estimate(body: 10.26, declared: 46.7, scale: 10.0 / 46.7, page: Size2D(width: 6.2067, height: 9.4017)),
            canvas: Size2I(width: 3724, height: 5641)
        )
        #expect(manifest.scaleBasis == .judgedFromType)
        #expect(ScanTailorCLI.formatScaleLine(manifest)
            == "Scale: judged from the type, because the source declares no usable resolution (as declared, the body type would be 46.7 pt). Set so that the body type is about 10 pt: page 6.21 x 9.40 in, the same as --input-dpi 336. If the size of the printed page is known, give --page-size, or --input-dpi (a lower number makes the page larger).")
        // The size it was set to comes from the run's own facts, so an older manifest is described as it was made.
        let eleven = Self.manifest(
            estimate: Self.estimate(body: 11.3, declared: 46.7, scale: 11.0 / 46.7), canvas: Size2I(width: 3724, height: 5641))
        #expect(ScanTailorCLI.formatScaleLine(eleven).contains("Set so that the body type is about 11 pt:"))
    }

    @Test("A given scale names the option")
    func given() {
        let resolution = Self.manifest(
            estimate: Self.estimate(body: 11.4, declared: 46.7, scale: 72.0 / 400), canvas: Size2I(width: 3600, height: 5400), inputDPI: 400)
        #expect(resolution.scaleBasis == .given && resolution.scaleGiven == "--input-dpi 400")
        #expect(ScanTailorCLI.formatScaleLine(resolution)
            == "Scale: as given (--input-dpi 400). Body type about 11.4 pt, page 6.00 x 9.00 in.")

        let page = Self.manifest(
            estimate: Self.estimate(body: 9.1, declared: 46.7, scale: 0.2), canvas: Size2I(width: 3600, height: 5400), pageSize: .preset(.octavo))
        #expect(page.scaleGiven == "--page-size octavo")
        #expect(ScanTailorCLI.formatScaleLine(page).hasPrefix("Scale: as given (--page-size octavo). Body type about 9.1 pt"))

        let box = Self.manifest(
            estimate: Self.estimate(body: 9.1, declared: 46.7, scale: 0.2), canvas: Size2I(width: 3600, height: 5400),
            contentBoxSize: PhysicalSizeSpec.parse("114x190mm"))
        #expect(box.scaleGiven == "--content-box-size 114x190mm")
    }

    @Test("A page size on a source of a possible size sets the page, not the type: the scale stays the declared one")
    func givenPageOnDeclaredScale() {
        let manifest = Self.manifest(
            estimate: Self.estimate(body: 7.1), canvas: Size2I(width: 3600, height: 5400), pageSize: PhysicalSizeSpec.parse("6x9in"))
        #expect(manifest.scaleBasis == .declared)
        let line = ScanTailorCLI.formatScaleLine(manifest)
        #expect(line.hasPrefix("Scale: as the source declares (--page-size sets the page, not the type). Body type about 7.1 pt, page 6.00 x 9.00 in."))
        #expect(line.contains("The body type is small for a book"))
    }

    @Test("A fallback says so, with and without measured type, and a clamped canvas reduces the body type with it")
    func fallback() {
        let blind = Self.manifest(
            estimate: Self.estimate(body: 0, declared: 0, scale: 0.22, clamped: true, page: Size2D(width: 5.9, height: 7.8)),
            canvas: Size2I(width: 3540, height: 4680), ambiguous: true)
        #expect(blind.scaleBasis == .fallback)
        let line = ScanTailorCLI.formatScaleLine(blind)
        #expect(line == "Scale: a fallback, not a measure of the book: the size the source declares is too large, and the type did not settle it. Page 5.90 x 7.80 in. If the size of the printed page is known, give --page-size, or --input-dpi (a lower number makes the page larger).")

        // The shared canvas came out too large and was reduced to half: the type is reduced with it.
        let reduced = Self.manifest(
            estimate: Self.estimate(body: 20, page: Size2D(width: 7, height: 14)), canvas: Size2I(width: 8400, height: 16800))
        #expect(reduced.scaleBasis == .fallback)
        #expect(ScanTailorCLI.formatScaleLine(reduced).contains("Body type about 10.0 pt, page 7.00 x 14.00 in."))
    }

    // MARK: - The doubt

    @Test("Only a body type under 8 pt or over 13 pt, as printed, brings the doubt")
    func doubtThresholds() {
        func doubt(_ body: Double) -> ScanTailorCLI.ScaleReport.Doubt? {
            ScanTailorCLI.scaleReport(Self.manifest(estimate: Self.estimate(body: body), canvas: Size2I(width: 3000, height: 4800))).doubt
        }
        #expect(doubt(7.94) == .small && doubt(7.1) == .small)
        #expect(doubt(7.96) == nil && doubt(8.0) == nil && doubt(10) == nil && doubt(13.0) == nil && doubt(13.04) == nil)
        #expect(doubt(13.06) == .large && doubt(16) == .large)
        let configuration = FontScaleAnalyzer.Configuration()
        #expect(configuration.smallBodyTypePointSize == 8 && configuration.largeBodyTypePointSize == 13)
    }

    @Test("The doubt says which way the scale can be wrong and how to correct it; it belongs to a declared scale only")
    func doubtSentence() {
        let canvas = Size2I(width: 3000, height: 4800)
        let small = ScanTailorCLI.formatScaleLine(Self.manifest(estimate: Self.estimate(body: 7.08), canvas: canvas))
        #expect(small == "Scale: as the source declares. Body type about 7.1 pt, page 5.00 x 8.00 in. The body type is small for a book: if the size of the printed page is known and the source's is smaller, correct the scale with --input-dpi (72 keeps the declared size; a lower number enlarges it in proportion, 60 to 1.2 times).")
        let large = ScanTailorCLI.formatScaleLine(Self.manifest(estimate: Self.estimate(body: 13.32), canvas: canvas))
        #expect(large.hasSuffix("The body type is large for a book: if the size of the printed page is known and the source's is larger, correct the scale with --input-dpi (72 keeps the declared size; a higher number reduces it in proportion, 80 to 0.9 times)."))

        let given = Self.manifest(estimate: Self.estimate(body: 7.1), canvas: canvas, inputDPI: 90)
        #expect(ScanTailorCLI.scaleReport(given).doubt == nil)
        let judged = Self.manifest(estimate: Self.estimate(body: 14, declared: 47, scale: 0.21), canvas: canvas)
        #expect(ScanTailorCLI.scaleReport(judged).doubt == nil)
    }

    // MARK: - The run summary and inspect

    @Test("A run prints one scale line, after the warning when the size is a fallback; inspect repeats it")
    func oneLine() throws {
        let declared = Self.manifest(estimate: Self.estimate(body: 7.1), canvas: Size2I(width: 3000, height: 4800))
        #expect(ScanTailorCLI.formatScaleSummary(declared) == ScanTailorCLI.formatScaleLine(declared))
        let ambiguous = Self.manifest(
            estimate: Self.estimate(body: 0, declared: 0, scale: 0.22, clamped: true, page: Size2D(width: 5.9, height: 7.8)),
            canvas: Size2I(width: 3540, height: 4680), ambiguous: true)
        for manifest in [declared, ambiguous] {
            let line = ScanTailorCLI.formatScaleLine(manifest)
            for text in [ScanTailorCLI.formatScaleSummary(manifest), ScanTailorCLI.formatManifestSummary(manifest),
                         ScanTailorCLI.formatPageTable(manifest)] {
                let scaleLines = text.split(separator: "\n").filter { $0.hasPrefix("Scale:") }
                #expect(scaleLines.map(String.init) == [line])
            }
        }
        #expect(ScanTailorCLI.formatScaleSummary(ambiguous).hasPrefix("WARNING [physicalScaleAmbiguous=true]"))
        #expect(!line(ScanTailorCLI.formatScaleSummary(ambiguous), contains: "Auto-rescaled"))
    }

    private func line(_ text: String, contains part: String) -> Bool { text.contains(part) }

    @Test("inspect --json carries the facts on every page row")
    func json() async throws {
        let output = try await Self.run([Self.page(body: 10)])
        let rows = ScanTailorCLI.pageRows(output.manifest)
        let row = try #require(rows.first?.scale)
        #expect(row == ScanTailorCLI.scaleReport(output.manifest))
        #expect(row.basis == .declared && row.wasRescaled == false && row.equivalentInputDPI == nil)
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(rows)) as? [[String: Any]])
        #expect((object[0]["scale"] as? [String: Any])?["basis"] as? String == "declared")
    }

    // MARK: - The manifest

    @Test("The basis goes through JSON, and a manifest from before the field gets its basis from its other facts")
    func roundTrip() throws {
        let judged = Self.manifest(
            estimate: Self.estimate(body: 10, declared: 47, scale: 10.0 / 47), canvas: Size2I(width: 3600, height: 5400))
        let given = Self.manifest(
            estimate: Self.estimate(body: 10, declared: 47, scale: 0.2), canvas: Size2I(width: 3600, height: 5400), inputDPI: 360)
        for manifest in [judged, given] {
            let data = try JSONEncoder().encode(manifest)
            let decoded = try JSONDecoder().decode(BookProcessingManifest.self, from: data)
            #expect(decoded == manifest)
            var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(object["scaleBasis"] as? String == manifest.scaleBasis?.rawValue)
            object.removeValue(forKey: "scaleBasis")
            object.removeValue(forKey: "scaleGiven")
            let old = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONSerialization.data(withJSONObject: object))
            #expect(old.scaleBasis == nil && old.scaleGiven == nil)
            #expect(ScanTailorCLI.formatScaleLine(old) == ScanTailorCLI.formatScaleLine(manifest))
        }
    }

    @Test("Every run records the basis, and a run on an earlier manifest keeps it")
    func pipelineRecordsBasis() async throws {
        let declared = try await Self.run([Self.page(body: 10)]).manifest
        #expect(declared.scaleBasis == .declared)

        // The same page wrapped at 72 DPI.
        let wrapped = [Self.page(body: 10, declaredDPI: 72)]
        let judged = try await Self.run(wrapped).manifest
        #expect(judged.scaleBasis == .judgedFromType && judged.scaleGiven == nil)
        let again = try await Self.run(wrapped, existing: judged).manifest
        #expect(again.scaleBasis == .judgedFromType)
        #expect(ScanTailorCLI.formatScaleLine(again) == ScanTailorCLI.formatScaleLine(judged))

        let given = try await Self.run(wrapped, inputDPI: 200).manifest
        #expect(given.scaleBasis == .given && given.scaleGiven == "--input-dpi 200")
        let givenAgain = try await Self.run(wrapped, existing: given).manifest
        #expect(givenAgain.scaleBasis == .given && givenAgain.scaleGiven == "--input-dpi 200")

        let blank = try await Self.run([Self.plate(declaredDPI: 36)]).manifest
        #expect(blank.scaleBasis == .fallback)
    }

    @Test("A run that stops after the layout measures the type too, and says the same as the complete run")
    func stopAfterLayout() async throws {
        for pages in [[Self.page(body: 10)], [Self.page(body: 10, declaredDPI: 72)]] {
            let full = try await Self.run(pages).manifest
            let stopped = try await Self.run(pages, stopAfter: .layout).manifest
            #expect((stopped.fontScaleEstimate?.estimatedBodyPointSize ?? 0) > 0)
            #expect(stopped.fontScaleEstimate == full.fontScaleEstimate)
            #expect(ScanTailorCLI.formatScaleLine(stopped) == ScanTailorCLI.formatScaleLine(full))
        }
    }

    @Test("A given scale without any type measured reports no body type")
    func noInventedType() async throws {
        let manifest = try await Self.run([Self.plate(declaredDPI: 72)], inputDPI: 200).manifest
        #expect(manifest.scaleBasis == .given)
        #expect(ScanTailorCLI.scaleReport(manifest).bodyTypePoints == nil)
    }

    // MARK: - Building blocks

    static func estimate(
        body: Double, declared: Double? = nil, scale: Double = 1, clamped: Bool = false, page: Size2D? = nil
    ) -> FontScaleAnalyzer.BookScaleEstimate {
        .init(
            wasAutoRescaled: scale != 1, wasAntiBillboardClamped: clamped, appliedScaleCorrectionFactor: scale,
            inferredSourceOpticalDPI: 72 / scale, processingDPI: 600,
            medianXHeightPixels: body * 4, medianCapHeightPixels: body * 5.9, medianEmHeightPixels: body * 600 / 72,
            medianStrokeWidthPixels: 7, medianBaselineSpacingPixels: nil,
            estimatedBodyPointSize: body, declaredBodyPointSizeBeforeRescale: declared ?? body,
            // Zero stands for "as large as the canvas", filled in by `manifest`.
            estimatedSinglePageSizeInches: page ?? Size2D(width: 0, height: 0), sampledPageCount: body > 0 ? 8 : 0, confidence: 1
        )
    }

    static func manifest(
        estimate: FontScaleAnalyzer.BookScaleEstimate?, canvas: Size2I, inputDPI: Int? = nil,
        pageSize: PhysicalSizeSpec? = nil, contentBoxSize: PhysicalSizeSpec? = nil, ambiguous: Bool = false
    ) -> BookProcessingManifest {
        let filled = estimate.map { e in
            FontScaleAnalyzer.BookScaleEstimate(
                wasAutoRescaled: e.wasAutoRescaled, wasAntiBillboardClamped: e.wasAntiBillboardClamped,
                appliedScaleCorrectionFactor: e.appliedScaleCorrectionFactor, inferredSourceOpticalDPI: e.inferredSourceOpticalDPI,
                processingDPI: e.processingDPI, medianXHeightPixels: e.medianXHeightPixels,
                medianCapHeightPixels: e.medianCapHeightPixels, medianEmHeightPixels: e.medianEmHeightPixels,
                medianStrokeWidthPixels: e.medianStrokeWidthPixels, medianBaselineSpacingPixels: nil,
                estimatedBodyPointSize: e.estimatedBodyPointSize, declaredBodyPointSizeBeforeRescale: e.declaredBodyPointSizeBeforeRescale,
                estimatedSinglePageSizeInches: e.estimatedSinglePageSizeInches.width > 0
                    ? e.estimatedSinglePageSizeInches
                    : Size2D(width: Double(canvas.width) / 600, height: Double(canvas.height) / 600),
                sampledPageCount: e.sampledPageCount, confidence: e.confidence
            )
        }
        let frame = Rect2I(x: 300, y: 150, width: canvas.width - 600, height: canvas.height - 300)
        var manifest = BookProcessingManifest(
            processingDPI: 600, outputDPI: 300, canonicalCanvasSizeAtProcessingDPI: canvas,
            versoCanonicalFrame: frame, rectoCanonicalFrame: frame, sourcePageSplits: [], pages: [],
            fontScaleEstimate: filled, inputDPI: inputDPI, pageSize: pageSize, contentBoxSize: contentBoxSize,
            physicalScaleAmbiguous: ambiguous
        )
        (manifest.scaleBasis, manifest.scaleGiven) = manifest.scaleBasisFromFacts()
        return manifest
    }

    static func run(
        _ pages: [GrayscaleBuffer], inputDPI: Int? = nil, stopAfter: PipelineStop? = nil, existing: BookProcessingManifest? = nil
    ) async throws -> BookPipelineCoordinator.PipelineOutput {
        try await BookPipelineCoordinator(configuration: .init(
            processingDPI: 200, outputDPI: 100, inputDPI: inputDPI, splitMode: .singlePage, enableDewarp: false, stopAfter: stopAfter
        )).processGrayscalePages(
            pages, writer: DiscardingPDFWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: nil, existingManifest: existing)
    }

    /// A 6 x 9 in page scanned at 200 DPI, set in lines of `body` point type.
    static func page(body: Double, declaredDPI: Int = 200) -> GrayscaleBuffer {
        let width = 1200, height = 1800
        var buffer = GrayscaleBuffer(width: width, height: height, dpi: declaredDPI, initialValue: 245)
        let em = body * 200 / 72
        let xHeight = Int((em * 0.48).rounded()), capHeight = Int((em * 0.71).rounded())
        let stroke = 3, glyphWidth = max(9, xHeight * 3 / 4), leading = Int((em * 1.25).rounded())
        for (line, baseline) in stride(from: 220, through: height - 220, by: leading).enumerated() {
            var x = 160, glyph = 0
            while x + glyphWidth <= width - 160 {
                let h = glyph == 0 || (glyph + line) % 6 == 0 ? capHeight : xHeight
                for y in (baseline - h)..<baseline {
                    for dx in 0..<stroke { buffer[x + dx, y] = 20; buffer[x + glyphWidth - stroke + dx, y] = 20 }
                }
                for y in (baseline - h)..<(baseline - h + stroke) { for dx in 0..<glyphWidth { buffer[x + dx, y] = 20 } }
                x += glyphWidth + 4 + (glyph % 5 == 4 ? 8 : 0)
                glyph += 1
            }
        }
        return buffer
    }

    /// A page with one plate and no type.
    static func plate(declaredDPI: Int) -> GrayscaleBuffer {
        var buffer = GrayscaleBuffer(width: 1200, height: 1800, dpi: declaredDPI, initialValue: 245)
        for y in 300..<1500 { for x in 200..<1000 { buffer[x, y] = 60 } }
        return buffer
    }
}

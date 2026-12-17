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

/// Flat copies with a dark surround (finding C3, pellegrino.1988): a photocopy of a book whose paper lies in the
/// copier's black border is cropped and split like a camera photo, but gets neither strict margins nor text-block
/// scaling.
@Suite("Flat copies with a dark surround: evenly lit paper is not a camera photo")
struct FlatCopyTests {
    // MARK: - Synthetic scans

    /// Lighting of the paper at `(x, y)` in `[0, 1]²` of the photo.
    typealias Lighting = @Sendable (_ x: Double, _ y: Double) -> Double
    static let even: Lighting = { _, _ in 1 }
    /// A lamp at one side: the far side of the paper gets 75 % of the light.
    static let lamp: Lighting = { x, _ in 0.75 + 0.25 * x }
    /// A camera vignette: 80 % of the light in the corners.
    static let vignette: Lighting = { x, y in 1 - 0.2 * min(1, ((x - 0.5) * (x - 0.5) + (y - 0.5) * (y - 0.5)) * 2) }

    /// A line of text: word-like runs of glyphs `glyph` px tall, from `x0` to at most `x1`.
    static func line(_ px: inout ContiguousArray<UInt8>, width w: Int, x0: Int, x1: Int, y: Int, glyph: Int, seed: Int) {
        var x = x0
        var word = seed
        while x < x1 {
            let letters = 2 + (word * 7 + 3) % 6
            for _ in 0..<letters where x + 9 <= x1 {
                for yy in y..<(y + glyph) { for xx in x..<(x + 9) { px[yy * w + xx] = 30 } }
                x += 13
            }
            x += 14
            word += 1
        }
    }

    /// The 1200 × 700 photo of the measure tests: a black surround (10) left of x = 180 and below y = 640, paper
    /// (250 times `lighting`) running off the top and the right, and lines of text every `pitch` px.
    static func surroundPhoto(lighting: Lighting = even, pitch: Int = 24) -> GrayscaleBuffer {
        let w = 1200, h = 700
        var px = ContiguousArray<UInt8>(repeating: 10, count: w * h)
        for y in 0..<640 {
            for x in 180..<w { px[y * w + x] = UInt8(min(255, 250 * lighting(Double(x) / Double(w), Double(y) / Double(h)))) }
        }
        for (k, y) in stride(from: 60, to: 600, by: pitch).enumerated() {
            line(&px, width: w, x0: 240, x1: 660, y: y, glyph: 10, seed: k)
            line(&px, width: w, x0: 740, x1: 1140, y: y, glyph: 10, seed: k + 5)
        }
        return GrayscaleBuffer(width: w, height: h, dpi: 600, pixels: px)
    }

    // MARK: - The measure

    @Test("Evenly lit paper measures under 0.02, a lamp at one side or a vignette 0.08 and more, whatever the text")
    func illuminationSpread() throws {
        func spread(_ photo: GrayscaleBuffer) throws -> Double {
            let outline = try #require(CameraGutterLocator.Outline(photo: photo))
            return try #require(outline.illuminationSpread)
        }
        let even = try spread(Self.surroundPhoto())
        let dense = try spread(Self.surroundPhoto(pitch: 14))
        let lamp = try spread(Self.surroundPhoto(lighting: Self.lamp))
        let vignette = try spread(Self.surroundPhoto(lighting: Self.vignette))
        #expect(even <= 0.02, "even \(even)")
        #expect(dense <= 0.02, "dense text \(dense)")
        #expect(lamp >= 0.08, "lamp \(lamp)")
        #expect(vignette >= 0.08, "vignette \(vignette)")

        // Too little paper to measure: no value, never NaN in the manifest.
        let dark = GrayscaleBuffer(width: 400, height: 300, dpi: 300, initialValue: 0)
        #expect(CameraGutterLocator.Outline(photo: dark)?.illuminationSpread == nil)
    }

    // MARK: - The class

    static func record(confidence: Double, flatCopy: Bool) -> SourcePageGeometryRecord {
        let quad = DocumentQuad(
            topLeft: Point2D(x: 0, y: 0), topRight: Point2D(x: 100, y: 0),
            bottomRight: Point2D(x: 100, y: 100), bottomLeft: Point2D(x: 0, y: 100)
        )
        var record = SourcePageGeometryRecord(
            sourcePageIndex: 0, rasterSize: Size2I(width: 100, height: 100),
            detection: DocumentQuadDetection(outcome: .rejected, quad: quad, confidence: confidence, areaFraction: 0.77),
            rectified: false, plan: nil,
            deskMask: DeskMaskResult(mode: .skipped, maskedFraction: 0, flags: ["capped:coverage", "skipped:coverageCapExceeded"])
        )
        record.isFlatCopy = flatCopy
        return record
    }

    @Test("A flat copy keeps the dark surround but is no camera photo; the rule needs even light and a straight-edged candidate")
    func flatCopyGate() {
        let flat = Self.record(confidence: 0.7, flatCopy: true)
        #expect(flat.hasDarkSurround)
        #expect(!flat.looksLikeCameraPhoto)
        let camera = Self.record(confidence: 0.7, flatCopy: false)
        #expect(camera.hasDarkSurround)
        #expect(camera.looksLikeCameraPhoto)

        // pellegrino.1988 (spread up to 0.016, confidence 0.47 to 0.81) is a flat copy.
        #expect(SourcePageGeometryRecord.isFlatCopy(illuminationSpread: 0.016, quadConfidence: 0.47))
        #expect(SourcePageGeometryRecord.isFlatCopy(illuminationSpread: 0.0, quadConfidence: 0.81))
        // hofstadter.1970 s15, a flat photo with a dark surround: its light is uneven.
        #expect(!SourcePageGeometryRecord.isFlatCopy(illuminationSpread: 0.12, quadConfidence: 0.44))
        // No straight-edged candidate (simpson.1968, the covers): camera, however even the light.
        #expect(!SourcePageGeometryRecord.isFlatCopy(illuminationSpread: 0.0, quadConfidence: 0.0))
        #expect(!SourcePageGeometryRecord.isFlatCopy(illuminationSpread: 0.0, quadConfidence: nil))
        #expect(!SourcePageGeometryRecord.isFlatCopy(illuminationSpread: nil, quadConfidence: 0.7))
    }

    @Test("Manifests without the flat-copy fields decode as before; the fields round-trip")
    func decoding() throws {
        var flat = Self.record(confidence: 0.7, flatCopy: true)
        flat.illuminationSpread = 0.012
        let data = try JSONEncoder().encode(flat)
        #expect(try JSONDecoder().decode(SourcePageGeometryRecord.self, from: data) == flat)

        var legacy = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "isFlatCopy")
        legacy.removeValue(forKey: "illuminationSpread")
        let decoded = try JSONDecoder().decode(SourcePageGeometryRecord.self, from: try JSONSerialization.data(withJSONObject: legacy))
        #expect(decoded.isFlatCopy == false)
        #expect(decoded.illuminationSpread == nil)
        #expect(decoded.looksLikeCameraPhoto)
    }

    // MARK: - The crop

    @Test("The crop of a flat copy grows past the top and bottom paper edges only: the sliver of the paper's foot goes")
    func cropGrowsAtTopAndBottom() throws {
        // The paper's foot: a 2 px dark line (the edge of the sheet) on a bright lip just above the black surround.
        var photo = Self.surroundPhoto()
        let w = photo.width
        for x in 180..<w {
            for y in 628..<630 { photo.pixels[y * w + x] = 90 }
            for y in 630..<640 { photo.pixels[y * w + x] = 200 }
        }
        let outline = try #require(CameraGutterLocator.Outline(photo: photo))
        let (plain, _) = try #require(CameraPaperMasker.mask(photo, outline: outline))
        let (grown, result) = try #require(CameraPaperMasker.mask(photo, outline: outline, edgeGrowthInches: 0.02))
        func darkest(_ page: GrayscaleBuffer, rows: Range<Int>) -> Int {
            var lowest = 255
            for y in rows { for x in 300..<1100 { lowest = min(lowest, Int(page.pixels[y * w + x])) } }
            return lowest
        }
        #expect(darkest(plain, rows: 620..<640) < 150, "without the growth the sliver stays")
        #expect(darkest(grown, rows: 620..<640) >= 150, "with it the sliver goes")

        // The left edge is not grown: between the head and foot bands every pixel the plain crop leaves alone is
        // left alone by the grown one too, and the paper next to the surround is untouched.
        #expect(abs(result.paperLeft * Double(w) - 180) <= 12)
        for y in 40..<600 {
            for x in 0..<w where plain.pixels[y * w + x] == photo.pixels[y * w + x] && grown.pixels[y * w + x] != photo.pixels[y * w + x] {
                Issue.record("pixel (\(x), \(y)) painted by the grown crop only: \(grown.pixels[y * w + x]) against \(plain.pixels[y * w + x]), photo \(photo.pixels[y * w + x])")
                return
            }
        }
        #expect(grown.pixels[300 * w + 200] == photo.pixels[300 * w + 200])
    }

    @Test("The crop does not grow where the paper runs off the frame: print at the frame's edge stays (review A5)")
    func noGrowthAtTheFrame() throws {
        // The paper of surroundPhoto runs off the top of the frame; a running head stands 4 px below it.
        var photo = Self.surroundPhoto()
        let w = photo.width
        var px = photo.pixels
        Self.line(&px, width: w, x0: 300, x1: 1100, y: 4, glyph: 8, seed: 3)
        photo = GrayscaleBuffer(width: w, height: photo.height, dpi: photo.dpi, pixels: px)
        let outline = try #require(CameraGutterLocator.Outline(photo: photo))
        let (grown, _) = try #require(CameraPaperMasker.mask(photo, outline: outline, edgeGrowthInches: 0.02))
        var lost = 0
        for y in 0..<12 { for x in 300..<1100 where photo.pixels[y * w + x] == 30 && grown.pixels[y * w + x] != 30 { lost += 1 } }
        #expect(lost == 0, "\(lost) pixels of the head painted over")
    }

    // MARK: - Pipeline

    /// Lines of text planted on a synthetic spread, in scan pixels.
    struct Spread {
        var image: GrayscaleBuffer
        /// Per page (left, right), the boxes of the planted line blocks.
        var blocks: [[Rect2I]]
    }

    /// A 2500 × 1700 spread at 300 DPI copied flat: a black surround (10) left of x = 250, right of x = 2250 and
    /// below y = 1550, white paper (245 times `lighting`) running off the top of the frame, the fold at x = 1250.
    /// The left page holds a title block, a second block 0.3 in below it and a block at the foot; the right page
    /// a full page of text broken by a heading with 0.25 in of white above and below it. `bodyLines` sets how far
    /// the right page's text runs.
    static func spread(lighting: Lighting = even, bodyLines: Int = 33) -> Spread {
        let w = 2500, h = 1700
        var px = ContiguousArray<UInt8>(repeating: 10, count: w * h)
        for x in 250..<2250 {
            let head = max(0, 30 * (800 - x) / 550)
            for y in head..<1550 { px[y * w + x] = UInt8(min(255, 245 * lighting(Double(x) / Double(w), Double(y) / Double(h)))) }
        }
        let glyph = 22, pitch = 38
        // Draws the lines and returns the box of their ink.
        func block(_ x0: Int, _ x1: Int, _ y0: Int, lines: Int, seed: Int) -> Rect2I {
            for k in 0..<lines { line(&px, width: w, x0: x0, x1: x1, y: y0 + k * pitch, glyph: glyph, seed: seed + k) }
            let y1 = y0 + (lines - 1) * pitch + glyph
            var inked = (x0..<x1).filter { x in (y0..<y1).contains { px[$0 * w + x] == 30 } }
            if inked.isEmpty { inked = [x0] }
            return Rect2I(minX: inked.first!, minY: y0, maxX: inked.last! + 1, maxY: y1)
        }
        // Left page: x 400–1100.
        let title = block(600, 900, 220, lines: 2, seed: 1)
        let second = block(620, 880, title.maxY + 90, lines: 3, seed: 4)
        let foot = block(580, 920, 1300, lines: 2, seed: 9)
        // Right page: x 1400–2100.
        let upper = block(1400, 2100, 140, lines: 14, seed: 11)
        let heading = block(1600, 1900, upper.maxY + 75 + (pitch - glyph), lines: 1, seed: 30)
        let lower = block(1400, 2100, heading.maxY + 75 + (pitch - glyph), lines: bodyLines - 15, seed: 31)
        return Spread(
            image: GrayscaleBuffer(width: w, height: h, dpi: 300, pixels: px),
            blocks: [[title, second, foot], [upper, heading, lower]]
        )
    }

    static func pipeline() -> BookPipelineCoordinator {
        BookPipelineCoordinator(configuration: .init(
            processingDPI: 300, outputDPI: 150, splitMode: .automatic,
            autoPruneBlankPages: false,
            enableDewarp: false, enableAutomaticFontScaleCalibration: false,
            enablePerspectiveRectification: true, enableDeskMasking: false,
            stopAfter: .layout
        ))
    }

    static func union(_ boxes: [Rect2I]) -> Rect2I {
        boxes.dropFirst().reduce(boxes[0]) { a, b in
            Rect2I(minX: min(a.minX, b.minX), minY: min(a.minY, b.minY), maxX: max(a.maxX, b.maxX), maxY: max(a.maxY, b.maxY))
        }
    }

    @Test("A flat copy with a black surround is cropped like a photo, but its boxes hold every block and nothing is rescaled")
    func flatCopyPipeline() async throws {
        let first = Self.spread(), second = Self.spread(bodyLines: 31)
        let manifest = try await Self.pipeline().processGrayscalePages(
            [first.image, second.image], writer: NullWriter(), accelerator: PortableComputeAccelerator()
        ).manifest

        #expect(manifest.sourcePageGeometry.count == 2)
        for record in manifest.sourcePageGeometry {
            #expect(record.detection?.outcome == .rejected)
            #expect((record.detection?.confidence ?? 0) >= 0.30)
            #expect(record.hasDarkSurround)
            #expect(record.isFlatCopy)
            #expect(!record.looksLikeCameraPhoto)
            #expect((record.illuminationSpread ?? 1) <= 0.02)
            #expect(record.cameraPaperMask != nil, "the crop to the paper outline stays")
        }
        try #require(manifest.pages.count == 4)
        for page in manifest.pages {
            let planted = Self.union((page.outputPageIndex < 2 ? first : second).blocks[page.outputPageIndex % 2])
            let box = try #require(page.layoutPlan.sourceContentBox)
            // Strict margins off: the box holds every block, not just the heaviest one.
            #expect(abs(box.minY - planted.minY) <= 2, "page \(page.outputPageIndex + 1): box \(box), planted \(planted)")
            #expect(abs(box.height - planted.height) <= 2, "page \(page.outputPageIndex + 1): box \(box), planted \(planted)")
            #expect(abs(box.width - planted.width) <= 2, "page \(page.outputPageIndex + 1): box \(box), planted \(planted)")
            // Text-block scaling off.
            #expect(page.textBlockScale == nil)
            #expect(page.dimension?.pdfPageSizePoints == nil, "no page needs a canvas of its own")
        }
        #expect(Set(manifest.pages.map(\.layoutPlan.canvasSize)).count == 1)
        // `inspect --pages` shows the class.
        #expect(ScanTailorCLI.pageRows(manifest).allSatisfy { $0.scanClass == "flatCopy" })
        #expect(ScanTailorCLI.formatPageTable(manifest).contains("flat-copy"))
    }

    @Test("The same spread under a lamp at one side stays a camera photo: strict margins and text-block scaling stay on")
    func unevenlyLitSpreadStaysCamera() async throws {
        let first = Self.spread(lighting: Self.lamp), second = Self.spread(lighting: Self.lamp, bodyLines: 31)
        let manifest = try await Self.pipeline().processGrayscalePages(
            [first.image, second.image], writer: NullWriter(), accelerator: PortableComputeAccelerator()
        ).manifest

        for record in manifest.sourcePageGeometry {
            #expect((record.detection?.confidence ?? 0) >= 0.30)
            #expect((record.illuminationSpread ?? 0) >= 0.08)
            #expect(!record.isFlatCopy)
            #expect(record.looksLikeCameraPhoto)
            #expect(record.cameraPaperMask != nil)
        }
        try #require(manifest.pages.count == 4)
        #expect(manifest.pages.contains { $0.textBlockScale != nil }, "text-block scaling runs on camera pages")
        // The camera class is read from the record and the scaling above. The box of the title page no longer
        // tells the classes apart: since the join of finding C4 a block of type above or below the heaviest
        // block joins the body on a camera page too (StrictMarginJoinTests pins what stays out).
        #expect(ScanTailorCLI.pageRows(manifest).allSatisfy { $0.scanClass == "camera" })
    }
}

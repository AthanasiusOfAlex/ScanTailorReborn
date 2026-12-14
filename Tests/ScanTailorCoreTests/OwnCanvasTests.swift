import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend

/// Records the size of every page the pipeline writes.
private final class WrittenPages: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [(box: Rect2D, pixels: Size2I)] = []
    func add(_ box: Rect2D, _ pixels: Size2I) { lock.lock(); storage.append((box, pixels)); lock.unlock() }
    var pages: [(box: Rect2D, pixels: Size2I)] { lock.lock(); defer { lock.unlock() }; return storage }
}

private struct WrittenPagesWriter: PDFDocumentWriter, ~Copyable {
    let log: WrittenPages
    mutating func appendPage(
        bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]
    ) throws(PDFWriteError) {
        log.add(pageBoxPoints, Size2I(width: bitmap.width, height: bitmap.height))
    }
    consuming func finalize() throws(PDFWriteError) {}
}

/// A box larger than the book's canvas is never cut at the canvas edge: the page gets a canvas of its own.
///
/// The harmonizer book is built by hand at 300 dpi with the default margins (0.25 in = 75 px top and bottom,
/// 0.5 in = 150 px left and right): ten pages 1950 × 2850 px whose body box is 1350 × 2250 px at (300, 300), so the
/// canvas is 1650 × 2400 px with the frame at (150, 75).
@Suite("A box larger than the canvas gets a canvas of its own")
struct OwnCanvasTests {
    static let pageSize = Size2I(width: 1950, height: 2850)
    static let body = Rect2I(x: 300, y: 300, width: 1350, height: 2250)

    static func input(_ index: Int, box: Rect2I) -> MarginHarmonizer.PageInput {
        MarginHarmonizer.PageInput(
            pageIndex: index, side: index % 2 == 0 ? .recto : .verso, pageSize: pageSize, dpi: 300,
            detection: ContentBoxDetector.DetectionResult(
                contentBox: box, mainBodyBox: box,
                retainedClusters: [.init(exactBounds: box, foregroundPixels: box.area / 5, largestComponentPixels: 100)],
                rejectedClusters: [], confidence: 1
            )
        )
    }

    static let bodyPages = (0..<10).map { input($0, box: body) }

    static func harmonizer(pageSize: String? = nil) -> MarginHarmonizer {
        MarginHarmonizer(configuration: .init(targetPageSize: pageSize.flatMap(PhysicalSizeSpec.parse)))
    }

    /// The page's box drawn on its canvas: a bitmap with ink in the box's first and last rows and columns.
    static func render(_ plan: MarginHarmonizer.PageLayoutPlan, box: Rect2I) -> BinaryBitmap {
        var source = BinaryBitmap(width: pageSize.width, height: pageSize.height, initialBlack: false)
        for x in box.minX..<box.maxX {
            source.setPixel(x: x, y: box.minY, isBlack: true)
            source.setPixel(x: x, y: box.maxY - 1, isBlack: true)
        }
        for y in box.minY..<box.maxY {
            source.setPixel(x: box.minX, y: y, isBlack: true)
            source.setPixel(x: box.maxX - 1, y: y, isBlack: true)
        }
        return harmonizer().renderPage(from: source, plan: plan)
    }

    static func rowInk(_ bitmap: borrowing BinaryBitmap, _ y: Int) -> Int {
        bitmap.cropped(to: Rect2I(x: 0, y: y, width: bitmap.width, height: 1)).countBlackPixels()
    }

    static func columnInk(_ bitmap: borrowing BinaryBitmap, _ x: Int) -> Int {
        bitmap.cropped(to: Rect2I(x: x, y: 0, width: 1, height: bitmap.height)).countBlackPixels()
    }

    @Test("a box 20 % taller than the book's gets a taller canvas, sits at the top margin and is drawn to its last row")
    func tallBox() throws {
        let base = Self.harmonizer().harmonizeBook(pages: Self.bodyPages)
        #expect(base.canvasSize == Size2I(width: 1650, height: 2400))

        let tall = Rect2I(x: 300, y: 75, width: 1350, height: 2700)
        let model = Self.harmonizer().harmonizeBook(pages: Self.bodyPages + [Self.input(10, box: tall)])
        // The book's sizes and the other pages are as without the tall page.
        #expect(model.canvasSize == base.canvasSize)
        #expect(model.rectoCanonicalFrame == base.rectoCanonicalFrame && model.versoCanonicalFrame == base.versoCanonicalFrame)
        #expect(Array(model.pagePlans.prefix(10)) == base.pagePlans)
        #expect(base.pagePlans.allSatisfy { $0.ownCanvasReason == nil && $0.canvasSize == base.canvasSize })

        let plan = model.pagePlans[10]
        #expect(plan.ownCanvasReason == MarginHarmonizer.PageLayoutPlan.boxLargerThanCanvas)
        #expect(plan.proposedCanvasSize == nil && !plan.isDimensionOutlier)
        #expect(plan.canvasSize == Size2I(width: 1650, height: 2700 + 150))
        #expect(plan.destinationOrigin == Point2I(x: 150, y: 75))
        #expect(plan.canvasSize.height - plan.destinationOrigin.y - tall.height == 75)

        let page = Self.render(plan, box: tall)
        #expect(page.height == plan.canvasSize.height)
        #expect(Self.rowInk(page, 75) == tall.width)
        #expect(Self.rowInk(page, 75 + tall.height - 1) == tall.width)
    }

    @Test("a box wider than the canvas gets a wider canvas, sits at the left margin and is drawn to its last column")
    func wideBox() throws {
        let base = Self.harmonizer().harmonizeBook(pages: Self.bodyPages)
        let wide = Rect2I(x: 75, y: 300, width: 1800, height: 2250)
        let model = Self.harmonizer().harmonizeBook(pages: Self.bodyPages + [Self.input(10, box: wide)])
        #expect(model.canvasSize == base.canvasSize)
        #expect(Array(model.pagePlans.prefix(10)) == base.pagePlans)

        let plan = model.pagePlans[10]
        #expect(plan.ownCanvasReason == MarginHarmonizer.PageLayoutPlan.boxLargerThanCanvas)
        #expect(plan.proposedCanvasSize == nil)
        // Wider only: the height and the vertical placement stay as for a page that fits.
        #expect(plan.canvasSize == Size2I(width: 1800 + 300, height: 2400))
        #expect(plan.destinationOrigin == Point2I(x: 150, y: 75))

        let page = Self.render(plan, box: wide)
        #expect(page.width == plan.canvasSize.width)
        #expect(Self.columnInk(page, 150) == wide.height)
        #expect(Self.columnInk(page, 150 + wide.width - 1) == wide.height)
    }

    @Test("with an explicit page size the page keeps the shared canvas and today's placement")
    func explicitPageSizeKeepsSharedCanvas() {
        let tall = Rect2I(x: 300, y: 75, width: 1350, height: 2700)
        let model = Self.harmonizer(pageSize: "5.5x8in").harmonizeBook(pages: Self.bodyPages + [Self.input(10, box: tall)])
        #expect(model.canvasSize == Size2I(width: 1650, height: 2400))
        let plan = model.pagePlans[10]
        #expect(plan.canvasSize == model.canvasSize)
        #expect(plan.ownCanvasReason == nil)
        #expect(plan.destinationOrigin.y == 0)
    }

    @Test("a dimensional outlier keeps the outlier rule, not a canvas of its own")
    func outlierKeepsItsRule() {
        let tall = Rect2I(x: 300, y: 75, width: 1350, height: 2700)
        let model = Self.harmonizer().harmonizeBook(pages: Self.bodyPages + [Self.input(10, box: tall)], dimensionOutliers: [10])
        let plan = model.pagePlans[10]
        #expect(plan.ownCanvasReason == nil)
        #expect(plan.proposedCanvasSize == Self.pageSize)
    }

    @Test("a plan written before the field existed decodes with no reason")
    func oldPlansDecode() throws {
        let tall = Rect2I(x: 300, y: 75, width: 1350, height: 2700)
        let plan = Self.harmonizer().harmonizeBook(pages: Self.bodyPages + [Self.input(10, box: tall)]).pagePlans[10]
        let data = try JSONEncoder().encode(plan)
        #expect(try JSONDecoder().decode(MarginHarmonizer.PageLayoutPlan.self, from: data) == plan)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["ownCanvasReason"] as? String == "boxLargerThanCanvas")
        object.removeValue(forKey: "ownCanvasReason")
        let old = try JSONDecoder().decode(MarginHarmonizer.PageLayoutPlan.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.ownCanvasReason == nil)
    }

    // MARK: - Pipeline

    /// A page 600 × 1800 px at 300 dpi with `lines` lines of type every 20 px from y = 110.
    static func scan(lines: Int) -> GrayscaleBuffer {
        var gray = GrayscaleBuffer(width: 600, height: 1800, dpi: 300, initialValue: 235)
        for i in 0..<lines {
            for r in RunningHeaderDetectionTests.lineRects(baseline: 110 + i * 20, x0: 100, x1: 500, core: 10) {
                for y in max(0, r.minY)..<min(gray.height, r.maxY) {
                    for x in max(0, r.minX)..<min(gray.width, r.maxX) { gray.pixels[y * gray.width + x] = 30 }
                }
            }
        }
        return gray
    }

    /// The anti-billboard cap is lowered to 5 in so that the book's canvas (about 5.1 in tall) is scaled down.
    static func pipeline() -> BookPipelineCoordinator {
        BookPipelineCoordinator(configuration: .init(
            processingDPI: 300, outputDPI: 150, splitMode: .automatic,
            enableDewarp: false, enableAutomaticFontScaleCalibration: false,
            fontScaleConfiguration: .init(maxCalibratedPortraitHeightInches: 5, maxCalibratedSpreadHeightInches: 5),
            enablePerspectiveRectification: false, enableDeskMasking: false,
            dimensionConsensusConfiguration: .init(enabled: false)
        ))
    }

    @Test("Pipeline: the tall page comes out at its own size, at the body's scale; the book's sizes do not change")
    func pipelineOwnCanvas() async throws {
        let accelerator = PortableComputeAccelerator()
        let bodyScans = (0..<6).map { _ in Self.scan(lines: 70) }
        let baseLog = WrittenPages()
        let base = try await Self.pipeline()
            .processGrayscalePages(bodyScans, writer: WrittenPagesWriter(log: baseLog), accelerator: accelerator)
        let log = WrittenPages()
        let output = try await Self.pipeline()
            .processGrayscalePages(bodyScans + [Self.scan(lines: 80)], writer: WrittenPagesWriter(log: log), accelerator: accelerator)

        let canvas = output.manifest.canonicalCanvasSizeAtProcessingDPI
        #expect(canvas == base.manifest.canonicalCanvasSizeAtProcessingDPI)
        #expect(Double(canvas.height) / 300 > 5, "the book's canvas is clamped: \(canvas)")
        #expect(output.manifest.physicalScaleAmbiguous == base.manifest.physicalScaleAmbiguous)
        #expect(output.manifest.dimensionConsensus?.isolatedCanvasPages ?? [] == [])

        let plan = output.manifest.pages[6].layoutPlan
        let box = try #require(plan.sourceContentBox)
        #expect(plan.ownCanvasReason == MarginHarmonizer.PageLayoutPlan.boxLargerThanCanvas, "\(plan)")
        #expect(plan.canvasSize.height > canvas.height)
        #expect(plan.destinationOrigin.y >= 0 && plan.destinationOrigin.y + box.height <= plan.canvasSize.height)
        #expect(output.manifest.pages[6].dimension?.pdfPageSizePoints == nil)

        let written = log.pages
        #expect(written.count == 7)
        // The body pages are written as without the tall page; the tall page at its own canvas, halved to 150 dpi.
        #expect(written.prefix(6).map(\.pixels) == baseLog.pages.map(\.pixels))
        #expect(written.prefix(6).map(\.box) == baseLog.pages.map(\.box))
        #expect(written[6].pixels == Size2I(width: plan.canvasSize.width / 2, height: plan.canvasSize.height / 2))
        // The same scale from pixels to points as the body pages (the book's anti-billboard factor, not its own).
        let bodyScale = written[0].box.height / Double(written[0].pixels.height)
        let ownScale = written[6].box.height / Double(written[6].pixels.height)
        #expect(abs(ownScale - bodyScale) < 0.01 * bodyScale, "body \(bodyScale), own \(ownScale)")
        #expect(bodyScale < 72.0 / 150 - 0.001, "the body pages are scaled down")
    }
}

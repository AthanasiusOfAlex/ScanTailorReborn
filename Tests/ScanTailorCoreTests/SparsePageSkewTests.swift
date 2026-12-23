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

private struct NoWordsOCR: OCREngine {
    func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] { [] }
}

/// A page with too little print to measure a skew is not rotated (probe end-folio, scan 6: a page that holds only the
/// folio "5" was rotated by 15 degrees, and the edges of the paper were drawn against the white fill).
@Suite("Skew of a page with next to no print")
struct SparsePageSkewTests {
    /// The figure "7" with its top left corner at `(x, y)`, 0.08 x 0.11 in at 300 dpi. Its projection is sharpest
    /// when the page is turned by about -9.9 degrees.
    static func seven(x: Int, y: Int, into gray: inout GrayscaleBuffer) {
        BlankCheckTests.segment(from: (x, y + 4), to: (x + 20, y), width: 4, into: &gray)
        BlankCheckTests.segment(from: (x + 20, y), to: (x + 6, y + 30), width: 4, into: &gray)
    }

    /// A sheet of toned, grained paper, 4 x 5 in at 300 dpi. Turned, its edges stand against the white fill of the
    /// rotation and are binarized as four long streaks.
    static func sheet(_ draw: (inout GrayscaleBuffer) -> Void) -> GrayscaleBuffer {
        var gray = GrayscaleBuffer(width: 1200, height: 1500, dpi: 300, initialValue: 233)
        var state: UInt64 = 7
        for i in 0..<gray.pixels.count {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            gray.pixels[i] = UInt8(227 + Int((state >> 40) % 13))
        }
        draw(&gray)
        return gray
    }

    static func skewed(_ page: GrayscaleBuffer, by degrees: Double) -> GrayscaleBuffer {
        // `deskew` by the negative angle turns the page clockwise by `degrees`.
        SkewEstimator.deskew(page, by: -degrees, accelerator: PortableComputeAccelerator())
    }

    @Test("A lone figure gives no skew: the angle is 0")
    func loneFigure() {
        let page = Self.sheet { Self.seven(x: 590, y: 1300, into: &$0) }
        let estimate = SkewEstimator.estimateSkew(in: page)
        #expect(estimate.angleDegrees == 0)
        #expect(estimate.confidence < 0.5)
        // Dust below type size does not make a measurement of it.
        let dusty = Self.sheet { gray in
            Self.seven(x: 590, y: 1300, into: &gray)
            for (x, y) in [(200, 300), (900, 420), (350, 760), (1010, 900), (640, 180), (120, 1100)] {
                BlankCheckTests.fill(Rect2I(x: x, y: y, width: 6, height: 6), into: &gray)
            }
        }
        #expect(SkewEstimator.estimateSkew(in: dusty).angleDegrees == 0)
    }

    @Test("A word of five letters or more, and a long rule alone, are still measured")
    func shortPrintStillMeasured() {
        let word = Self.sheet { BlankCheckTests.glyphs(9, x0: 450, y: 700, dpi: 300, into: &$0) }
        #expect(abs(SkewEstimator.estimateSkew(in: Self.skewed(word, by: 2)).angleDegrees - 2) < 0.5)
        let rule = Self.sheet { BlankCheckTests.fill(Rect2I(x: 200, y: 700, width: 800, height: 6), into: &$0) }
        let estimate = SkewEstimator.estimateSkew(in: Self.skewed(rule, by: 2))
        #expect(abs(estimate.angleDegrees - 2) < 0.1)
    }

    @Test("A page that holds only a folio is drawn upright, without the edges of the paper, and listed as possibly printed")
    func folioPageUpright() async throws {
        let folio = Self.sheet { Self.seven(x: 590, y: 1300, into: &$0) }
        let manifest = try await BlankCheckTests.pipeline()
            .processGrayscalePages(BlankCheckTests.book(middle: folio, last: BookScopeTests.paper()),
                                   writer: NullWriter(), accelerator: PortableComputeAccelerator(), ocrEngine: NoWordsOCR())
            .manifest
        let page = manifest.pages[3]
        #expect(page.skewAngleDegrees == 0)
        let box = try #require(page.layoutPlan.sourceContentBox)
        #expect(abs(box.minX - 590) <= 3 && abs(box.minY - 1300) <= 3 && box.width < 40 && box.height < 50, "the box holds the figure, not the edges of a rotated sheet")
        #expect(page.blankEvidence?.possiblyPrinted == true)
        let finding = ScanTailorCLI.reviewFindings(manifest).first { $0.page == 4 }
        #expect(finding?.reasons.contains { $0.contains("possibly printed") } == true)
    }
}

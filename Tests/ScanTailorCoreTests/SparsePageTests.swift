import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend
@testable import ScanTailorCLI

private struct Writer: PDFDocumentWriter, ~Copyable {
    mutating func appendPage(bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]) throws(PDFWriteError) {}
    consuming func finalize() throws(PDFWriteError) {}
}
private struct NoWords: OCREngine {
    func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] { [] }
}

/// Pictures of 1 to 2 % ink that the blank check does not see as print (review B of session 9): each is drawn with
/// the limit of 1 % and must be drawn, or at least listed, with 2 %.
@Suite("Sparse pictures between 1 % and 2 % ink")
struct SparsePageTests {
    /// A stippled drawing: dots of 0.4 mm.
    static let stipple = BlankCheckTests.sheet { g in
        for j in 0..<40 { for i in 0..<52 { BlankCheckTests.fill(Rect2I(x: 400 + 14 * i + (j % 2) * 7, y: 600 + 14 * j, width: 5, height: 5), into: &g) } }
    }
    /// A line drawing whose strokes run off the paper: they start 0.09 in from the scan's edge.
    static let bleeding = BlankCheckTests.sheet { g in
        for k in 0..<4 {
            BlankCheckTests.segment(from: (27, 300 + 300 * k), to: (1400, 700 + 260 * k), width: 6, into: &g)
        }
        BlankCheckTests.segment(from: (500, 300), to: (620, 1700), width: 8, into: &g)
    }

    static func run(_ page: GrayscaleBuffer, last: Bool, limit: Double, ocr: Bool) async throws -> BookProcessingManifest {
        let text = BookScopeTests.paper(width: 1500, height: 2100)
        let base = BlankCheckTests.pipeline().configuration
        var c = base
        c.blankPageInkDensityThreshold = limit
        return try await BookPipelineCoordinator(configuration: c)
            .processGrayscalePages(last ? [text, text, text, text, page] : [text, text, text, page, text],
                                   writer: Writer(), accelerator: PortableComputeAccelerator(), ocrEngine: ocr ? NoWords() : nil).manifest
    }

    @Test(arguments: ["stipple", "bleeding"], [false, true])
    func sparsePictures(name: String, last: Bool) async throws {
        let page = name == "stipple" ? Self.stipple : Self.bleeding
        for ocr in [true, false] {
            for limit in [0.01, 0.02] {
                let m = try await Self.run(page, last: last, limit: limit, ocr: ocr)
                let k = last ? 4 : 3
                let drawn = m.pages.count == 5 && m.pages[k].layoutPlan.sourceContentBox != nil
                let listed = ScanTailorCLI.reviewFindings(m).filter { $0.page == k + 1 || $0.page == 0 }.flatMap(\.reasons)
                if limit == 0.01 { #expect(drawn, "\(name) is drawn with the limit of 1 % (ocr \(ocr))") }
                if limit == 0.02 { #expect(drawn || !listed.isEmpty, "\(name) is gone and no page is listed (ocr \(ocr))") }
            }
        }
    }

    /// A plain "1", 0.02 x 0.11 in: a streak by its shape.
    static let one = Rect2I(x: 700, y: 1000, width: 6, height: 33)

    @Test("Leaf edges and a lone \"1\": the page is not blank, and the figure is drawn or the page is listed", arguments: [false, true], [1300, 1140])
    func loneFigureBesideLeafEdges(last: Bool, x: Int) async throws {
        let page = BlankCheckTests.sheet { g in
            BlankCheckTests.leafEdges(x: x, into: &g)
            BlankCheckTests.fill(Self.one, into: &g)
        }
        #expect(BlankCheckTests.ink(page) > 0.01 && BlankCheckTests.ink(page) < 0.02)
        for ocr in [true, false] {
            let m = try await Self.run(page, last: last, limit: 0.02, ocr: ocr)
            let k = last ? 4 : 3
            #expect(m.pages.count == 5, "the page stays in the book (ocr \(ocr))")
            guard m.pages.count == 5 else { continue }
            let plan = m.pages[k].layoutPlan
            #expect(plan.sourceContentBox != nil, "the page is not blank (ocr \(ocr))")
            let listed = ScanTailorCLI.reviewFindings(m).contains { $0.page == k + 1 }
            let drawn = plan.retainedClusterBoxes.contains { $0.minX <= 702 && $0.maxX >= 704 && $0.minY <= 1002 && $0.maxY >= 1031 && $0.width < 60 }
            #expect(drawn || listed, "ocr \(ocr): \(plan.retainedClusterBoxes)")
        }
    }
}

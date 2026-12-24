import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend
@testable import ScanTailorCLI

/// The run says which pages have printed tints or covers in dots, and how to do without them.
@Suite("The lines on tints")
struct TintMessageTests {
    typealias T = TintTests

    private struct NoWriter: PDFDocumentWriter, ~Copyable {
        mutating func appendPage(
            bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]
        ) throws(PDFWriteError) {}
        consuming func finalize() throws(PDFWriteError) {}
    }

    static func book(_ pages: [GrayscaleBuffer], tint: TintRendering) async throws -> BookProcessingManifest {
        var configuration = BookPipelineCoordinator.Configuration(
            processingDPI: 600, outputDPI: 300, splitMode: .singlePage, autoPruneBlankPages: true, coverHandling: .keep,
            enablePerspectiveRectification: false, enableDeskMasking: false)
        configuration.tint = tint
        return try await BookPipelineCoordinator(configuration: configuration)
            .processGrayscalePages(pages, writer: NoWriter(), accelerator: PortableComputeAccelerator()).manifest
    }

    static func says(_ line: String, _ manifest: BookProcessingManifest) -> [Bool] {
        [ScanTailorCLI.formatReviewSummary(manifest) ?? "", ScanTailorCLI.formatPageTable(manifest), ScanTailorCLI.formatManifestSummary(manifest)]
            .map { $0.components(separatedBy: "\n").filter { $0 == line }.count == 1 }
    }

    @Test("The summary and inspect name the pages with printed tints", arguments: [(TintRendering.halftone, "in dots"), (.solid, "black")])
    func namesTheDrawnTints(tint: TintRendering, how: String) async throws {
        let manifest = try await T.run(T.ornamentPage(), tint: tint).manifest
        #expect(Self.says("Printed tints drawn \(how) on 1 page: [1]. --tint off leaves them white.", manifest) == [true, true, true])
    }

    @Test("With --tint off nothing is said to be drawn")
    func saysNothingWithoutTints() async throws {
        let manifest = try await T.run(T.ornamentPage(), tint: .off).manifest
        for text in [ScanTailorCLI.formatReviewSummary(manifest) ?? "", ScanTailorCLI.formatPageTable(manifest), ScanTailorCLI.formatManifestSummary(manifest)] {
            #expect(!text.contains("Printed tints drawn"))
        }
    }

    static func text() -> GrayscaleBuffer {
        var page = T.page()
        T.type(&page, in: Rect2I(x: 300, y: 400, width: 1400, height: 1800))
        return page
    }

    @Test("The summary and inspect name the covers drawn as pictures")
    func namesTheCovers() async throws {
        var cover = T.page(width: 2400, height: 3000)
        T.fill(&cover, Rect2I(x: 0, y: 1900, width: 2400, height: 1100), 30)
        T.type(&cover, in: Rect2I(x: 400, y: 400, width: 1400, height: 400))
        let pages = [cover] + (0..<5).map { _ in Self.text() }
        let line = "Covers drawn as pictures in dots on 1 page: [1]. --tint off thresholds them."
        let half = try await Self.book(pages, tint: .halftone)
        #expect(half.pages[0].isPicture == true && half.pages.dropFirst().allSatisfy { $0.isPicture == nil })
        #expect(Self.says(line, half) == [true, true, true])
        let off = try await Self.book(pages, tint: .off)
        #expect(off.pages.allSatisfy { $0.isPicture == nil } && Self.says(line, off) == [false, false, false])
    }

    @Test("A page left out as blank with a grey area on it says so")
    func saysItOfABlankPage() async throws {
        var blank = T.page()
        T.fill(&blank, Rect2I(x: 500, y: 700, width: 1000, height: 800), 224)
        blank = TintReviewFTests.softened(blank, radius: 8)   // so light and soft that the threshold draws specks of it
        let manifest = try await Self.book([blank] + (0..<5).map { _ in Self.text() }, tint: .off)
        #expect(manifest.prunedPages.count == 1)
        #expect(manifest.prunedPages.first?.reason.hasSuffix("; a grey area on it that may be a printed tint is left out with it: look at the scan") == true,
                "\(manifest.prunedPages.first?.reason ?? "")")
    }
}

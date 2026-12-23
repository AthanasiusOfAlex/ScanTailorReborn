import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend
import ScanTailorCLI

private struct NoWriter: PDFDocumentWriter, ~Copyable {
    mutating func appendPage(
        bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]
    ) throws(PDFWriteError) {}
    consuming func finalize() throws(PDFWriteError) {}
}

/// Eight pages of 2.0 x 2.5 in at 300 DPI, all with the same text block. The book's page is the largest block of the
/// main cluster (2 %) plus the margins, so one box a little taller than the others sets it, and a shorter one does not.
@Suite("A hand-made content box that changes the book's page size is announced")
struct HandMadeBoxPageSizeTests {
    private static func run(
        _ json: String?, configure: (inout BookPipelineCoordinator.Configuration) -> Void = { _ in },
        existing: BookProcessingManifest? = nil
    ) async throws -> BookProcessingManifest {
        var configuration = AdjustmentsTests.pipeline(
            adjustments: try json.map(AdjustmentsTests.adjustments) ?? .empty, stopAfter: .layout
        ).configuration
        configure(&configuration)
        return try await BookPipelineCoordinator(configuration: configuration).processGrayscalePages(
            AdjustmentsTests.book(), writer: NoWriter(), accelerator: PortableComputeAccelerator(), existingManifest: existing
        ).manifest
    }

    private static func inches(_ manifest: BookProcessingManifest) -> Size2D {
        let canvas = manifest.canonicalCanvasSizeAtProcessingDPI
        return Size2D(width: Double(canvas.width) / 300, height: Double(canvas.height) / 300)
    }

    private static let taller = #""contentBox": { "nudge": { "bottom": "0.02in" } }"#
    private static let shorter = #""contentBox": { "nudge": { "bottom": "-0.3in" } }"#

    @Test("A box that sets a new page size is reported with both sizes and the entry; an entry without effect is not named")
    func changed() async throws {
        let automatic = try await Self.run(nil)
        let manifest = try await Self.run("{ \"pages\": { \"s3\": { \(Self.taller) }, \"5\": { \(Self.shorter) }, \"s6\": { \"skew\": 0 } } }")
        #expect(abs(Self.inches(manifest).height - Self.inches(automatic).height - 0.02) < 1e-9)
        let change = try #require(manifest.adjustments?.pageSizeChange)
        #expect(change.pageInches == Self.inches(manifest))
        #expect(change.withoutBoxesInches == Self.inches(automatic))
        #expect(change.entries == ["s3"])
    }

    @Test("Boxes that only change the page together are all named; so is an entry by page number")
    func changedTogether() async throws {
        // Either box alone keeps the taller page.
        let manifest = try await Self.run("{ \"pages\": { \"s3\": { \(Self.taller) }, \"5\": { \(Self.taller) } } }")
        #expect(manifest.adjustments?.pageSizeChange?.entries == ["5", "s3"])
    }

    @Test("An absolute box counts like a nudge")
    func absoluteBox() async throws {
        let box = try #require(try await Self.run(nil).pages[1].layoutPlan.sourceContentBox)
        func rect(_ extra: Int) -> String {
            // `px` are pixels at 600 DPI; the test's pages are at 300.
            "\"contentBox\": { \"rect\": [\"\(box.minX * 2)px\", \"\(box.minY * 2)px\", \"\(box.maxX * 2)px\", \"\((box.maxY + extra) * 2)px\"] }"
        }
        #expect(try await Self.run("{ \"pages\": { \"s2\": { \(rect(6)) } } }").adjustments?.pageSizeChange?.entries == ["s2"])
        // The detected box itself, and one 0.0067 in taller, stay under 0.01 in.
        #expect(try await Self.run("{ \"pages\": { \"s2\": { \(rect(0)) } } }").adjustments?.pageSizeChange == nil)
        #expect(try await Self.run("{ \"pages\": { \"s2\": { \(rect(2)) } } }").adjustments?.pageSizeChange == nil)
    }

    @Test("Nothing is reported when the size stays, when the page size is fixed, or when no box is set by hand")
    func unchanged() async throws {
        #expect(try await Self.run("{ \"pages\": { \"s3\": { \(Self.shorter) } } }").adjustments?.pageSizeChange == nil)
        #expect(try await Self.run("{ \"pages\": { \"s3\": { \"offset\": { \"y\": \"0.1in\" } } } }").adjustments?.pageSizeChange == nil)
        let fixed = try await Self.run("{ \"pages\": { \"s3\": { \(Self.taller) } } }") { $0.targetPageSize = PhysicalSizeSpec.parse("3x4in") }
        #expect(fixed.adjustments?.applied.count == 1 && fixed.adjustments?.pageSizeChange == nil)
        let block = try await Self.run("{ \"pages\": { \"s3\": { \(Self.taller) } } }") { $0.targetContentBoxSize = PhysicalSizeSpec.parse("1.3x1.8in") }
        #expect(block.adjustments?.applied.count == 1 && block.adjustments?.pageSizeChange == nil)
    }

    /// The content box of a page of `manifest` made taller by `extra` px, as the file writes it.
    private static func rect(_ manifest: BookProcessingManifest, page: Int, tallerBy extra: Int) throws -> String {
        let box = try #require(manifest.pages[page - 1].layoutPlan.sourceContentBox)
        return "\"contentBox\": { \"rect\": [\"\(box.minX * 2)px\", \"\(box.minY * 2)px\", \"\(box.maxX * 2)px\", \"\((box.maxY + extra) * 2)px\"] }"
    }

    @Test("A second run with the same --manifest and the same file reports the change again (review-a 1.4)")
    func secondRun() async throws {
        let automatic = try await Self.run(nil)
        let json = try "{ \"pages\": { \"s3\": { \(Self.rect(automatic, page: 3, tallerBy: 6)) }, \"5\": { \(Self.shorter) } } }"
        let first = try await Self.run(json)
        let change = try #require(first.adjustments?.pageSizeChange)
        #expect(change.entries == ["s3"])
        let second = try await Self.run(json, existing: first)
        #expect(Self.inches(second) == Self.inches(first))
        #expect(second.adjustments?.pageSizeChange == change)
    }

    @Test("A stored box that changes the page is reported under its scan's name, with another file or with none (review-a 1.4)")
    func storedBoxes() async throws {
        let automatic = try await Self.run(nil)
        let stored = try await Self.run("{ \"pages\": { \"3\": { \(Self.taller) } } }")
        #expect(stored.adjustments?.pageSizeChange?.entries == ["3"])
        let again = try await Self.run("{ \"pages\": { \"s5\": { \(Self.shorter) } } }", existing: stored)
        #expect(Self.inches(again) == Self.inches(stored))
        let change = try #require(again.adjustments?.pageSizeChange)
        #expect(change.entries == ["s3"] && change.withoutBoxesInches == Self.inches(automatic))

        let alone = try await Self.run(nil, existing: stored)
        let report = try #require(alone.adjustments)
        #expect(report.pageSizeChange == change && report.applied.isEmpty && report.ignored.isEmpty)
        #expect(ScanTailorCLI.formatReviewSummary(alone)?.contains("without the hand-made box (s3) it would be") == true)

        // A stored box without effect on the page, and no box at all: nothing to report.
        let shorter = try await Self.run("{ \"pages\": { \"s3\": { \(Self.shorter) } } }")
        #expect(try await Self.run(nil, existing: shorter).adjustments == nil)
        #expect(try await Self.run(nil, existing: automatic).adjustments == nil)
    }

    @Test("The run and inspect print the message, inspect as the first line under Pages to check")
    func message() throws {
        let change = AdjustmentReport.PageSizeChange(
            pageInches: Size2D(width: 5.5, height: 5.64), withoutBoxesInches: Size2D(width: 5.5, height: 6.15), entries: ["s1L", "s1R"])
        let text = "The book's page is now 5.50 x 5.64 in; without the hand-made boxes (s1L, s1R) it would be 5.50 x 6.15 in. "
            + "Every page is placed anew on it: look at every page again."
        let report = AdjustmentReport(applied: [.init(reference: "s1L", fields: ["contentBox.rect"])], pageSizeChange: change)
        #expect(ScanTailorCLI.formatAdjustmentReport(report).components(separatedBy: "\n").last == text)

        #expect(ScanTailorCLI.formatReview([], pageSizeChange: change) == "Pages to check: every page\n  " + text)
        let finding = try JSONDecoder().decode(ScanTailorCLI.PageReviewFinding.self, from: Data(
            #"{ "page": 4, "scan": "s2R", "reasons": ["box touches the top edge of the scan"] }"#.utf8))
        let lines = ScanTailorCLI.formatReview([finding], pageSizeChange: change).components(separatedBy: "\n")
        #expect(lines[0].hasPrefix("Pages to check (1);") && lines[1] == "  " + text && lines[2].hasPrefix("  page 4 (s2R)"))

        // One box; an entry by page number; a long list is cut.
        func names(_ entries: [String]) -> String {
            ScanTailorCLI.formatPageSizeChange(.init(pageInches: change.pageInches, withoutBoxesInches: change.withoutBoxesInches, entries: entries))
        }
        #expect(names(["s3"]).contains("without the hand-made box (s3) it would be"))
        #expect(names(["45", "s3"]).contains("(page 45, s3)"))
        #expect(names((1...23).map { "s\($0)" }).contains("s19, s20 and 3 more)"))
    }

    @Test("The run's closing summary carries the message first under Pages to check, also when no page is listed")
    func closingSummary() async throws {
        var manifest = try await Self.run("{ \"pages\": { \"s3\": { \(Self.taller) } } }")
        let message = "  " + ScanTailorCLI.formatPageSizeChange(try #require(manifest.adjustments?.pageSizeChange))
        #expect(ScanTailorCLI.reviewFindings(manifest).isEmpty)
        #expect(ScanTailorCLI.formatReviewSummary(manifest) == "Pages to check: every page\n" + message)

        // With a page listed (its box runs past the canvas).
        manifest.pages[4].layoutPlan.destinationOrigin.y = manifest.pages[4].layoutPlan.canvasSize.height - 100
        let lines = try #require(ScanTailorCLI.formatReviewSummary(manifest)).components(separatedBy: "\n")
        #expect(lines.count == 2 && lines[0].hasPrefix("Pages to check (1): [5]. Reasons") && lines[1] == message, "\(lines)")

        // Without a change nothing is said of it.
        manifest.adjustments?.pageSizeChange = nil
        #expect(try #require(ScanTailorCLI.formatReviewSummary(manifest)).components(separatedBy: "\n").count == 1)
        #expect(try await ScanTailorCLI.formatReviewSummary(Self.run(nil)) == nil)
    }

    @Test("The change survives the manifest and shows in inspect --pages; a report without it still loads")
    func coding() async throws {
        let manifest = try await Self.run("{ \"pages\": { \"s3\": { \(Self.taller) } } }")
        let decoded = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONEncoder().encode(manifest))
        let change = try #require(decoded.adjustments?.pageSizeChange)
        #expect(decoded == manifest)
        #expect(ScanTailorCLI.formatPageTable(decoded).contains("\n  " + ScanTailorCLI.formatPageSizeChange(change)))
        let old = try JSONDecoder().decode(AdjustmentReport.self, from: Data(#"{ "applied": [], "ignored": [] }"#.utf8))
        #expect(old.pageSizeChange == nil)
        // A change recorded before erasures were counted is one of boxes.
        let boxes = try JSONDecoder().decode(AdjustmentReport.PageSizeChange.self, from: Data(
            #"{ "pageInches": { "width": 5, "height": 7 }, "withoutBoxesInches": { "width": 5, "height": 8 }, "entries": ["s3"] }"#.utf8))
        #expect(boxes.includesBoxes && !boxes.includesErasures)
        #expect(ScanTailorCLI.formatPageSizeChange(boxes).contains("without the hand-made box (s3) it would be 5.00 x 8.00 in"))
    }
}

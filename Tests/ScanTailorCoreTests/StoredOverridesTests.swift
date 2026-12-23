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

/// Edits read back from the manifest of an earlier run (`--manifest`, or a complete manifest given to `--apply-manifest`)
/// belong to the scan and half they were stored for, whatever number the page has now (review-a 1.1; skill-verify,
/// anscombe.1963: with the cover left out every edit landed one page too early, and a page of text came out blank).
@Suite("Edits stored in a manifest go to the scan they were stored for")
struct StoredOverridesTests {
    struct Run {
        var output: BookPipelineCoordinator.PipelineOutput
        var manifest: BookProcessingManifest { output.manifest }
        /// Scan names of the pages in order.
        var names: [String] { manifest.pages.map(manifest.scanReference(of:)) }
        func record(_ name: String) throws -> PageProcessingRecord {
            try #require(manifest.pages.first { manifest.scanReference(of: $0) == name }, "\(names)")
        }
        func cleaned(_ name: String) throws -> BinaryBitmap {
            output.cleanedBitmapsAtProcessingDPI[try #require(names.firstIndex(of: name), "\(names)")]
        }
        /// The names of the pages with an override.
        var edited: [String] { manifest.pages.filter { $0.manualOverride != nil }.map(manifest.scanReference(of:)) }
    }

    static func run(
        _ json: String? = nil, pages: [GrayscaleBuffer] = covered, covers: CoverHandling = .auto, existing: BookProcessingManifest? = nil
    ) async throws -> Run {
        var configuration = try EraseAdjustmentTests.pipeline(json).configuration
        configuration.coverHandling = covers
        configuration.stopAfter = .layout
        // As the CLI does it: written to JSON and read again.
        let stored = try existing.map { try JSONDecoder().decode(BookProcessingManifest.self, from: JSONEncoder().encode($0)) }
        return Run(output: try await BookPipelineCoordinator(configuration: configuration).processGrayscalePages(
            pages, writer: NoWriter(), accelerator: PortableComputeAccelerator(), existingManifest: stored))
    }

    /// Eight scans, the first and the last a cover.
    static let covered = BookScopeTests.book()
    /// A rectangle over the type of every page: on another page, it takes print.
    static let overType = #""erase": [["100px","200px","900px","600px"]]"#
    /// Every kind of edit that a page record stores.
    static let everything = """
        "skew": 0.5, "contentBox": { "rect": ["190px","150px","1060px","1300px"] }, "offset": { "x": "10px", "y": "-6px" },
        "tier": "standaloneFloating", "outlier": false, "keep": true, "verticalRegistration": "boxTop", "runningHeader": "absent",
        "borderFallback": "disabled", "disableDewarp": true, \(overType)
        """

    @Test("With a cover left out at the front, a stored edit lands on its own scan and the cover stays out")
    func coverLeftOut() async throws {
        let plain = try await Self.run()
        #expect(plain.names == ["s2", "s3", "s4", "s5", "s6", "s7"])
        let first = try await Self.run("{ \"pages\": { \"s2\": { \"offset\": { \"y\": \"10px\" } }, \"s5\": { \(Self.everything) } } }")
        #expect(first.edited == ["s2", "s5"])

        let again = try await Self.run(existing: first.manifest)
        #expect(again.names == plain.names, "the cover stays out")
        #expect(again.edited == ["s2", "s5"])
        for name in plain.names {
            #expect(try again.record(name) == first.record(name) && again.cleaned(name) == first.cleaned(name), "\(name)")
        }
        #expect(try again.cleaned("s4") == plain.cleaned("s4"), "the type of the page before stays")
        // Nothing is ignored; the box of s5 sets the book's page, and is named as in the first run.
        let report = try #require(again.manifest.adjustments), before = try #require(first.manifest.adjustments?.pageSizeChange)
        #expect(report.ignored.isEmpty && report.applied.isEmpty && report.pageSizeChange == before && before.entries == ["s5"])
    }

    @Test("A manifest written cover-to-cover and read by a run that leaves the covers out, and the reverse")
    func scopeChanged() async throws {
        let json = "{ \"pages\": { \"s5\": { \(Self.everything) } } }"
        let whole = try await Self.run(json, covers: .keep)
        #expect(whole.names.count == 8 && whole.edited == ["s5"])
        let narrow = try await Self.run(json)
        #expect(narrow.names.count == 6 && narrow.edited == ["s5"])

        let toNarrow = try await Self.run(existing: whole.manifest)
        #expect(toNarrow.names == narrow.names && toNarrow.edited == ["s5"])
        #expect(try toNarrow.record("s5") == narrow.record("s5") && toNarrow.cleaned("s5") == narrow.cleaned("s5"))
        let toWhole = try await Self.run(covers: .keep, existing: narrow.manifest)
        #expect(toWhole.names == whole.names && toWhole.edited == ["s5"])
        #expect(try toWhole.record("s5") == whole.record("s5") && toWhole.cleaned("s5") == whole.cleaned("s5"))
    }

    @Test("A page dropped by the file moves no stored edit; a page that comes back does not either")
    func droppedPage() async throws {
        let pages = EraseAdjustmentTests.book(third: EraseAdjustmentTests.page())
        let plain = try await Self.run(pages: pages)
        let first = try await Self.run("{ \"pages\": { \"s3\": { \(Self.overType) }, \"s8\": { \(Self.overType) } } }", pages: pages)
        let second = try await Self.run(#"{ "pages": { "s2": { "drop": true } } }"#, pages: pages, existing: first.manifest)
        #expect(second.names == ["s1", "s3", "s4", "s5", "s6", "s7", "s8"] && second.edited == ["s3", "s8"])
        #expect(try second.cleaned("s3") == first.cleaned("s3") && first.cleaned("s3") != plain.cleaned("s3"))
        #expect(try second.cleaned("s4") == plain.cleaned("s4") && second.cleaned("s8") == first.cleaned("s8"))
        #expect(second.manifest.adjustments?.ignored == [])
        // The drop is not stored in a page record: without the file scan 2 is back, unedited.
        let third = try await Self.run(pages: pages, existing: second.manifest)
        #expect(third.names == plain.names && third.edited == ["s3", "s8"])
    }

    @Test("A blank end page is not kept by the edits of another scan")
    func blankEnd() async throws {
        let pages = Array(repeating: EraseAdjustmentTests.page(), count: 7) + [EraseAdjustmentTests.page(text: false)]
        let first = try await Self.run("{ \"pages\": { \"s7\": { \"offset\": { \"y\": \"10px\" } } } }", pages: pages)
        #expect(first.names.count == 7, "the blank last scan is left out")
        let again = try await Self.run(#"{ "pages": { "s1": { "drop": true } } }"#, pages: pages, existing: first.manifest)
        #expect(again.names == ["s2", "s3", "s4", "s5", "s6", "s7"] && again.edited == ["s7"])
    }

    @Test("Stored edits of a half go to that half; when the scan is split differently they are not applied, and the report names the scan")
    func halves() async throws {
        let pages = EraseAdjustmentTests.book(third: EraseAdjustmentTests.spread())
        let split = #""scans": { "s3": { "splitX": "50%" } }"#, single = #""scans": { "s3": { "split": "single" } }"#
        let plain = try await Self.run("{ \(split) }", pages: pages)
        let half = try await Self.run("{ \(split), \"pages\": { \"s3R\": { \(Self.overType) }, \"s4\": { \"offset\": { \"y\": \"10px\" } } } }", pages: pages)
        #expect(half.names.count == 9 && half.edited == ["s3R", "s4"])
        // Scan 1 dropped: both halves have other numbers.
        let moved = try await Self.run("{ \(split), \"pages\": { \"s1\": { \"drop\": true } } }", pages: pages, existing: half.manifest)
        #expect(moved.edited == ["s3R", "s4"])
        #expect(try moved.cleaned("s3L") == plain.cleaned("s3L") && moved.cleaned("s3R") == half.cleaned("s3R") && half.cleaned("s3R") != plain.cleaned("s3R"))

        // No longer split.
        let whole = try await Self.run("{ \(single) }", pages: pages)
        let joined = try await Self.run("{ \(single) }", pages: pages, existing: half.manifest)
        #expect(joined.names.contains("s3") && joined.edited == ["s4"])
        #expect(try joined.cleaned("s3") == whole.cleaned("s3"))
        #expect(joined.manifest.adjustments?.applied.map(\.reference) == ["s3"])
        #expect(joined.manifest.adjustments?.ignored == [
            .init(reference: "s3R (stored in the manifest)", reason: "scan 3 was not split into two pages"),
        ])

        // Split now: the edits of the whole scan are those of neither half.
        let stored = try await Self.run("{ \(single), \"pages\": { \"s3\": { \(Self.overType) } } }", pages: pages)
        let cut = try await Self.run("{ \(split) }", pages: pages, existing: stored.manifest)
        #expect(cut.edited.isEmpty)
        #expect(try cut.cleaned("s3L") == plain.cleaned("s3L") && cut.cleaned("s3R") == plain.cleaned("s3R"))
        #expect(cut.manifest.adjustments?.ignored == [
            .init(reference: "s3 (stored in the manifest)", reason: "scan 3 was split into two pages, s3L and s3R"),
        ])
    }

    @Test("The scan number of the source PDF counts, also when a manifest comes from another page range")
    func pageRange() async throws {
        let pages = EraseAdjustmentTests.book(third: EraseAdjustmentTests.page())
        var stored = try await Self.run("{ \"pages\": { \"s2\": { \(Self.overType) }, \"s6\": { \"offset\": { \"y\": \"10px\" } } } }", pages: pages).manifest
        // As if it came from `--page-range 4-11`: its second page is scan 5, its sixth scan 9.
        stored.sourceScanNumbers = Array(4...11)
        let run = try await Self.run(pages: pages, existing: stored)
        #expect(run.edited == ["s5"])
        let report = try #require(run.manifest.adjustments)
        #expect(ScanTailorCLI.formatAdjustmentReport(report) == "Adjustments: 0 applied, 1 ignored\n"
            + "  IGNORED  s9 (stored in the manifest): scan 9 was not processed (outside --page-range, excluded, or not in the PDF)")
    }

    @Test("The adjustments file still wins over a stored edit of the same page, field by field")
    func fileWins() async throws {
        let first = try await Self.run(#"{ "pages": { "s5": { "offset": { "y": "10px" }, "tier": "standaloneFloating" } } }"#)
        let again = try await Self.run(#"{ "pages": { "s5": { "offset": { "y": "20px" } }, "3": { "keep": true } } }"#, existing: first.manifest)
        #expect(again.edited == ["s4", "s5"])
        let edits = try #require(try again.record("s5").manualOverride)
        #expect(edits.destinationOffset == Point2I(x: 0, y: 10) && edits.forcedTier == .standaloneFloating)
        #expect(try again.record("s4").manualOverride == PageManualOverride(keep: true))
    }
}

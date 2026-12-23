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

@Suite("The adjustments report: entries counted once, and the book section")
struct AdjustmentReportTests {
    private static func report(_ adjustments: PageAdjustments) async throws -> AdjustmentReport? {
        try await AdjustmentsTests.pipeline(adjustments: adjustments, stopAfter: .layout).processGrayscalePages(
            AdjustmentsTests.book(), writer: NoWriter(), accelerator: PortableComputeAccelerator()
        ).manifest.adjustments
    }

    /// Writes `json`, loads it as the CLI does with `flags` on the command line, and returns the options.
    private static func load(_ json: String, flags: [String] = []) throws -> ScanTailorCLI.ProcessOptions {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("report-\(UUID().uuidString).json")
        try Data(json.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let args = ["in.pdf", "-o", "out.pdf", "--apply-manifest", file.path] + flags
        return try ScanTailorCLI.loadAdjustments(into: try ScanTailorCLI.parseProcessOptions(args), arguments: args)
    }

    private static func overrides(_ json: String, flags: [String]) throws -> [String: String] {
        let options = try load(json, flags: flags).adjustments.bookOptions
        return Dictionary(uniqueKeysWithValues: options.compactMap { o in o.overriddenBy.map { (o.name, $0) } })
    }

    @Test("A drop is counted once when the scans section holds only a note for the same scan (anscombe.1963)")
    func dropCountsOnce() async throws {
        let adjustments = try AdjustmentsTests.adjustments("""
        { "scans": { "s8": { "_note": "back cover" } },
          "pages": { "s8": { "drop": true }, "s1": { "offset": { "x": "1mm" } }, "s2": { "skew": 0 } } }
        """)
        let report = try #require(try await Self.report(adjustments))
        #expect(report.applied == [
            .init(reference: "s1", fields: ["offset"]), .init(reference: "s2", fields: ["skew"]), .init(reference: "s8", fields: ["drop"]),
        ])
        #expect(report.ignored.isEmpty)
        #expect(ScanTailorCLI.formatAdjustmentReport(report).contains("3 applied, 0 ignored"))
    }

    @Test("A scan entry and a page entry of the same name are two entries, each with its own fields")
    func sameNameInBothSections() async throws {
        let adjustments = try AdjustmentsTests.adjustments("""
        { "scans": { "s3": { "split": "single" } }, "pages": { "s3": { "skew": 0.2 } } }
        """)
        let report = try #require(try await Self.report(adjustments))
        #expect(report.applied == [.init(reference: "s3", fields: ["split"]), .init(reference: "s3", fields: ["skew"])])

        // The scan entry applies, the page entry finds no page: the one must not hide the other.
        let dropped = try AdjustmentsTests.adjustments("""
        { "scans": { "s3": { "split": "single" } }, "pages": { "s3L": { "skew": 0.2 } } }
        """)
        let second = try #require(try await Self.report(dropped))
        #expect(second.applied.map(\.reference) == ["s3"] && second.ignored.map(\.reference) == ["s3L"])
    }

    @Test("An entry that holds only a note is no edit: a blank end page leaves the book as if the entry were absent; a real key keeps it")
    func noteOnlyEntry() async throws {
        let pages = AdjustmentsTests.book(count: 7) + [GrayscaleBuffer(width: 600, height: 750, dpi: 300, initialValue: 235)]
        func manifest(_ json: String) async throws -> BookProcessingManifest {
            try await AdjustmentsTests.pipeline(adjustments: try AdjustmentsTests.adjustments(json), stopAfter: .layout)
                .processGrayscalePages(pages, writer: NoWriter(), accelerator: PortableComputeAccelerator()).manifest
        }
        let without = try await manifest("{}")
        #expect(without.pages.count == 7 && without.prunedPages.map(\.sourcePageIndex) == [7])

        for entry in [#"{ "note": "back cover" }"#, #"{ "_why": "x", "comment": "y", "notes": "z" }"#, "{}", #"{ "contentBox": { "_note": "x" }, "offset": {} }"#] {
            let noted = try await manifest(#"{ "scans": { "s8": { "note": "x" } }, "pages": { "s8": \#(entry), "8": \#(entry), "s2": \#(entry) } }"#)
            #expect(noted.pages == without.pages && noted.prunedPages == without.prunedPages, "\(entry)")
        }
        let parsed = try AdjustmentsTests.adjustments(#"{ "scans": { "s8": { "note": "x" } }, "pages": { "s8": { "note": "x" } } }"#)
        #expect(parsed.isEmpty)

        let kept = try await manifest(#"{ "pages": { "s8": { "note": "the last leaf", "keep": true } } }"#)
        #expect(kept.pages.count == 8 && kept.prunedPages.isEmpty)
        #expect(kept.adjustments?.applied == [.init(reference: "s8", fields: ["keep"])])
    }

    @Test("The report lists the book section's options, also when the file has no entries")
    func bookOptions() async throws {
        let adjustments = try AdjustmentsTests.adjustments("""
        { "book": { "page-size": "octavo", "margins": "0.75in", "no-dewarp": true, "outlier-tolerance": 0.1, "exclude-pages": [1, 2], "_note": "x" } }
        """)
        let report = try #require(try await Self.report(adjustments))
        #expect(report.bookOptions == [
            .init(name: "exclude-pages", value: "1,2"), .init(name: "margins", value: "0.75in"), .init(name: "no-dewarp", value: "true"),
            .init(name: "outlier-tolerance", value: "0.1"), .init(name: "page-size", value: "octavo"),
        ])
        let lines = ScanTailorCLI.formatAdjustmentReport(report).components(separatedBy: "\n")
        #expect(lines == [
            "Adjustments: 0 applied, 0 ignored; 5 book options",
            "  book     exclude-pages: 1,2, margins: 0.75in, no-dewarp: true, outlier-tolerance: 0.1, page-size: octavo",
        ])
    }

    @Test("An option the command line overrode names the flag that won")
    func overridden() throws {
        let file = #"{ "book": { "scope": "substantive", "margins": "0.5in", "page-size": "octavo" } }"#
        #expect(try Self.overrides(file, flags: []) == [:])
        #expect(try Self.overrides(file, flags: ["--scope", "cover-to-cover"]) == ["scope": "--scope cover-to-cover"])
        // Another spelling of the same option; the last one given counts.
        #expect(try Self.overrides(file, flags: ["--margin", "0.6in", "--margins", "0.9in", "--trim-size", "a5"])
            == ["margins": "--margins 0.9in", "page-size": "--trim-size a5"])

        let options = try Self.load(file, flags: ["--scope", "cover-to-cover"]).adjustments.bookOptions
        let text = ScanTailorCLI.formatAdjustmentReport(AdjustmentReport(bookOptions: options))
        #expect(text.contains("; 3 book options\n"))
        #expect(text.contains("scope: substantive (overridden by --scope cover-to-cover on the command line)"), "\(text)")
        #expect(ScanTailorCLI.formatAdjustmentReport(AdjustmentReport(bookOptions: [.init(name: "scope", value: "x")])).contains("; 1 book option\n"))
    }

    @Test("Switches: the command line's scope wins over the file's pruning and cover mode; a cache flag over the other; a repeated switch over nothing")
    func overriddenSwitches() throws {
        let covers = #"{ "book": { "no-auto-prune": true, "cover-handling": "sheets" } }"#
        #expect(try Self.overrides(covers, flags: ["--scope", "substantive"])
            == ["no-auto-prune": "--scope substantive", "cover-handling": "--scope substantive"])
        #expect(try Self.overrides(covers, flags: ["--scope", "substantive", "--cover-handling", "keep", "--no-auto-prune"])
            == ["cover-handling": "--cover-handling keep"])
        #expect(try Self.overrides(#"{ "book": { "no-ocr": true } }"#, flags: ["--no-ocr"]) == [:])
        #expect(try Self.overrides(#"{ "book": { "no-ocr": false } }"#, flags: ["--no-ocr"]) == ["no-ocr": "--no-ocr"])
        #expect(try Self.overrides(#"{ "book": { "no-cache": true } }"#, flags: ["--cache-dir", "/c"]) == ["no-cache": "--cache-dir /c"])
        #expect(try Self.overrides(#"{ "book": { "cache-dir": "/c" } }"#, flags: ["--no-cache"]) == ["cache-dir": "--no-cache"])
    }

    @Test("The book options survive the manifest; a report written before them still loads")
    func coding() throws {
        let report = AdjustmentReport(source: "a.json", applied: [.init(reference: "s1", fields: ["skew"])],
                                      bookOptions: [.init(name: "scope", value: "substantive", overriddenBy: "--scope cover-to-cover")])
        let decoded = try JSONDecoder().decode(AdjustmentReport.self, from: JSONEncoder().encode(report))
        #expect(decoded == report)
        let old = try JSONDecoder().decode(AdjustmentReport.self, from: Data(
            #"{ "source": "a.json", "applied": [{ "reference": "s1", "fields": ["skew"] }], "ignored": [] }"#.utf8))
        #expect(old.bookOptions.isEmpty && old.applied.count == 1)
        #expect(ScanTailorCLI.formatAdjustmentReport(old) == "Adjustments (a.json): 1 applied, 0 ignored\n  applied  s1: skew")
    }
}

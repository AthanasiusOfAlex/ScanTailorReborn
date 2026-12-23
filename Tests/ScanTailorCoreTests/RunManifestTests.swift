import Foundation
import Testing
import ScanTailorCLI

@Suite("Where a run saves its manifest")
struct RunManifestTests {
    private static func target(_ arguments: [String]) throws -> ScanTailorCLI.ManifestTarget? {
        let options = try ScanTailorCLI.parseProcessOptions(arguments)
        return ScanTailorCLI.manifestTarget(options: options, outputURL: URL(fileURLWithPath: options.outputPDFPath))
    }

    @Test("A plain render saves its manifest beside the PDF, named after it")
    func plainRender() throws {
        let target = try #require(try Self.target(["/scans/book.pdf", "-o", "/out/book-clean.pdf"]))
        #expect(target.url.path == "/out/book-clean-manifest.json")
        #expect(target.isDefault)
        // Contact sheets, OCR and the like do not matter; a name with dots loses only its extension.
        #expect(try Self.target(["/scans/book.pdf", "-o", "/out/long.2015.pdf", "--no-ocr"])?.url.path == "/out/long.2015-manifest.json")
    }

    @Test("--no-manifest turns the default file off, and only that")
    func noManifest() throws {
        let base = ["/scans/book.pdf", "-o", "/out/book-clean.pdf", "--no-manifest"]
        #expect(try ScanTailorCLI.parseProcessOptions(base).writesDefaultManifest == false)
        #expect(try ScanTailorCLI.parseProcessOptions(["/scans/book.pdf", "-o", "/out/book-clean.pdf"]).writesDefaultManifest)
        #expect(try Self.target(base) == nil)
        #expect(try Self.target(base + ["--manifest", "/m/run.json"])?.url.path == "/m/run.json")
        #expect(try Self.target(base + ["--diagnostics-dir", "/d"])?.url.path == "/d/book-clean-manifest.json")
    }

    @Test("--manifest and --diagnostics-dir name the file as before, --manifest first")
    func explicitTargets() throws {
        let base = ["/scans/book.pdf", "-o", "/out/book-clean.pdf"]
        let explicit = try #require(try Self.target(base + ["--manifest", "/m/run.json", "--diagnostics-dir", "/d"]))
        #expect(explicit.url.path == "/m/run.json" && !explicit.isDefault)
        let diagnostics = try #require(try Self.target(base + ["--diagnostics-dir", "/d"]))
        #expect(diagnostics.url.path == "/d/book-clean-manifest.json" && !diagnostics.isDefault)
    }

    @Test("--stop-after layout keeps its names, and never gets the default file")
    func stopAfterLayout() throws {
        let stop = ["/scans/book.pdf", "--stop-after", "layout"]
        #expect(try Self.target(stop + ["--diagnostics-dir", "/d"])?.url.path == "/d/book-layout-manifest.json")
        #expect(try Self.target(stop + ["--manifest", "/m/run.json"])?.url.path == "/m/run.json")
        // The parser refuses a stopped run without a place for its results; the choice of the file does not make one up.
        var options = ScanTailorCLI.ProcessOptions(inputPDFPath: "/scans/book.pdf", outputPDFPath: "/scans/book-layout.pdf")
        options.stopAfter = .layout
        #expect(ScanTailorCLI.manifestTarget(options: options, outputURL: URL(fileURLWithPath: options.outputPDFPath)) == nil)
    }

    @Test("The default file never replaces the file given to --apply-manifest")
    func neverReplacesTheAdjustments() throws {
        let base = ["/scans/book.pdf", "-o", "/out/book.pdf", "--apply-manifest"]
        #expect(try Self.target(base + ["/out/book-manifest.json"]) == nil)
        #expect(try Self.target(base + ["/out/../out/book-manifest.json"]) == nil)
        #expect(try Self.target(base + ["/out/adjustments.json"])?.url.path == "/out/book-manifest.json")
    }

    @Test("A second render does not read the default manifest of the first; only an explicit --manifest that exists is read")
    func defaultIsWriteOnly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("manifest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = dir.appendingPathComponent("out-manifest.json")
        try Data("{}".utf8).write(to: first)

        let base = ["/scans/book.pdf", "-o", dir.appendingPathComponent("out.pdf").path]
        let again = try ScanTailorCLI.parseProcessOptions(base)
        #expect(try Self.target(base)?.url.path == first.path, "the first run's file is overwritten")
        #expect(again.manifestPath == nil && ScanTailorCLI.storedManifestPath(options: again) == nil)
        #expect(try ScanTailorCLI.storedManifestPath(options: ScanTailorCLI.parseProcessOptions(base + ["--diagnostics-dir", dir.path])) == nil)

        #expect(try ScanTailorCLI.storedManifestPath(options: ScanTailorCLI.parseProcessOptions(base + ["--manifest", first.path])) == first.path)
        let missing = dir.appendingPathComponent("none.json").path
        #expect(try ScanTailorCLI.storedManifestPath(options: ScanTailorCLI.parseProcessOptions(base + ["--manifest", missing])) == nil)
    }

    @Test("The help text names the flag and the default file")
    func help() {
        #expect(ScanTailorCLI.usageText.contains("--no-manifest"))
        #expect(ScanTailorCLI.usageText.contains("<output>-manifest.json"))
    }
}

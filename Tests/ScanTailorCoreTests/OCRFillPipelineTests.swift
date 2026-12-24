import Foundation
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend
import Testing

/// The second read of the print the first OCR engine leaves out is for the hidden text of the PDF, and for nothing else.
@Suite("The OCR fill changes nothing but the hidden text")
struct OCRFillPipelineTests {
    final class Pages: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [[RecognizedTextObservation]] = []
        var layers: [[RecognizedTextObservation]] { lock.withLock { stored } }
        func add(_ layer: [RecognizedTextObservation]) { lock.withLock { stored.append(layer) } }
    }

    private struct LayerWriter: PDFDocumentWriter, ~Copyable {
        let pages: Pages
        mutating func appendPage(
            bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]
        ) throws(PDFWriteError) { pages.add(ocrLayer) }
        consuming func finalize() throws(PDFWriteError) {}
    }

    /// Reads one line at the top of every page, in lower case.
    struct TopLine: OCREngine {
        func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] {
            [RecognizedTextObservation(text: "one line in lower case", confidence: 0.95, boundingBox: Rect2D(x: 0.1, y: 0.1, width: 0.8, height: 0.06))]
        }
    }

    /// Reads lines of capitals about as tall as the page's type (17 px at 300 DPI), which the measure of the type size
    /// would take into account.
    struct Capitals: OCREngine {
        func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] {
            let height = 17.0 / Double(bitmap.height)
            return (0..<4).map { RecognizedTextObservation(text: "CAPITALS THAT WERE LEFT OUT", confidence: 0.95, boundingBox: Rect2D(x: 0.2, y: 0.2 + 0.15 * Double($0), width: 0.6, height: height)) }
        }
    }

    static let filled = GapFillingOCREngine(primary: TopLine(), blockFiller: Capitals(), lineFiller: Capitals(), figureFiller: Capitals())

    /// The manifest as JSON, without the engine's name and the record of the run.
    static func comparable(_ manifest: BookProcessingManifest) throws -> String {
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(manifest)) as? [String: Any])
        object["ocrEngine"] = nil
        object["run"] = nil
        return String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted]), as: UTF8.self)
    }

    @Test("With and without the fill the manifest is the same but for the engine's name; the writer gets the filled lines")
    func manifestUnchanged() async throws {
        func run(_ engine: any OCREngine) async throws -> (manifest: BookProcessingManifest, layers: [[RecognizedTextObservation]]) {
            let pages = Pages()
            let coordinator = BookPipelineCoordinator(configuration: .init(
                processingDPI: 300, outputDPI: 150, splitMode: .automatic, enableDewarp: false,
                enablePerspectiveRectification: false, enableDeskMasking: false
            ))
            let output = try await coordinator.processGrayscalePages(
                (0..<4).map { _ in BookScopeTests.paper() }, writer: LayerWriter(pages: pages),
                accelerator: PortableComputeAccelerator(), ocrEngine: engine
            )
            return (output.manifest, pages.layers)
        }
        let plain = try await run(TopLine()), filled = try await run(Self.filled)
        #expect(plain.manifest.fontScaleEstimate != nil)
        #expect(try Self.comparable(filled.manifest) == Self.comparable(plain.manifest))
        #expect(plain.layers.allSatisfy { $0.count == 1 })
        #expect(filled.layers.count == 4)
        #expect(filled.layers.allSatisfy { $0.contains { $0.text.hasPrefix("CAPITALS") } })
    }

    @Test("A filled line is marked, also in the cache; a stored line without the mark is the first engine's")
    func mark() throws {
        let box = Rect2D(x: 0, y: 0, width: 1, height: 1)
        let read = RecognizedTextObservation(text: "a", confidence: 1, boundingBox: box)
        let filled = RecognizedTextObservation(text: "a", confidence: 1, boundingBox: box, isFilled: true)
        let data = try JSONEncoder().encode([read, filled])
        #expect(try JSONDecoder().decode([RecognizedTextObservation].self, from: data) == [read, filled])
        #expect(!String(decoding: try JSONEncoder().encode(read), as: UTF8.self).contains("isFilled"))
    }

    @Test("A page whose second read failed is not kept in the cache, and the run counts it")
    func failedFillNotCached() async throws {
        /// Fails as long as `broken` is set.
        final class Switch: OCREngine, @unchecked Sendable {
            private let lock = NSLock()
            private var value = true
            var broken: Bool { get { lock.withLock { value } } set { lock.withLock { value = newValue } } }
            var cacheIdentity: String { "Switch" }
            func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] {
                if broken { throw .engineUnavailable(reason: "broken") }
                return try await Capitals().recognizeText(in: bitmap, dpi: dpi, languages: languages)
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("fill-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let filler = Switch()
        let engine = GapFillingOCREngine(primary: TopLine(), blockFiller: filler, lineFiller: filler, figureFiller: filler)
        func run() async throws -> (output: BookPipelineCoordinator.PipelineOutput, layers: [[RecognizedTextObservation]]) {
            let pages = Pages()
            let coordinator = BookPipelineCoordinator(configuration: .init(
                processingDPI: 300, outputDPI: 150, splitMode: .automatic, enableDewarp: false,
                enablePerspectiveRectification: false, enableDeskMasking: false,
                cache: PipelineCacheOptions(directory: directory, codeVersion: "test")
            ))
            let output = try await coordinator.processGrayscalePages(
                (0..<3).map { _ in BookScopeTests.paper() }, writer: LayerWriter(pages: pages),
                accelerator: PortableComputeAccelerator(), ocrEngine: engine
            )
            return (output, pages.layers)
        }
        let failed = try await run()
        #expect(failed.output.incompleteOCRPages == [0, 1, 2])
        #expect(failed.layers.allSatisfy { $0.count == 1 })
        filler.broken = false
        let repaired = try await run()
        #expect(repaired.output.incompleteOCRPages == [])
        #expect(repaired.layers.allSatisfy { $0.count > 1 })
        filler.broken = true   // now it is in the cache
        #expect(try await run().layers.allSatisfy { $0.count > 1 })
    }
}

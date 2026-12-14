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

/// The low-confidence flag: its three terms are reported apart, without floors, and a weak skew peak at an angle
/// of zero is not a flag (ruling R9 of the v1.1.0 findings: singer.1994 p14, a two-column index page).
@Suite("Page confidence terms")
struct ConfidenceTermsTests {
    @Test("A weak skew peak at an angle of zero does not lower the confidence")
    func weakSkewAtZeroAngleIsNoFlag() {
        // singer.1994 p14: skew confidence 0.62 at -0.002 degrees, split and detection sound.
        let terms = PageConfidenceTerms(
            splitConfidence: 1.0, skewConfidence: 0.62, skewAngleDegrees: -0.002, detectionConfidence: 0.95,
            hasContentBox: true
        )
        #expect(terms.skew == 1.0)
        #expect(terms.overall == 0.95)
        #expect(terms.overall >= 0.75, "the page is not flagged at the default threshold")
        #expect(terms.measuredSkew == 0.62, "the measured value is still reported")
    }

    @Test("A weak skew peak at a real angle lowers the confidence, with no floor at 0.5")
    func weakSkewAtRealAngleFlags() {
        let terms = PageConfidenceTerms(
            splitConfidence: 1.0, skewConfidence: 0.15, skewAngleDegrees: -9.98, detectionConfidence: 0.9,
            hasContentBox: true
        )
        #expect(terms.skew == 0.15)
        #expect(terms.overall == 0.15)
        #expect(terms.weakest == "skew")
    }

    @Test("The weakest term is named; a blank page has no skew term")
    func weakestTerm() {
        let detection = PageConfidenceTerms(
            splitConfidence: 0.9, skewConfidence: 1.0, skewAngleDegrees: 0.4, detectionConfidence: 0.31,
            hasContentBox: true
        )
        #expect(detection.weakest == "detection" && detection.overall == 0.31)
        let split = PageConfidenceTerms(
            splitConfidence: 0.6, skewConfidence: 0.9, skewAngleDegrees: 0.4, detectionConfidence: 1.0,
            hasContentBox: true
        )
        #expect(split.weakest == "split" && split.overall == 0.6)
        let blank = PageConfidenceTerms(
            splitConfidence: 1.0, skewConfidence: 0.1, skewAngleDegrees: 2.0, detectionConfidence: 1.0,
            hasContentBox: false
        )
        #expect(blank.skew == 1.0 && blank.overall == 1.0)
    }

    @Test("Just past the zero-angle band the skew term counts")
    func zeroAngleBand() {
        func skew(at angle: Double) -> Double {
            PageConfidenceTerms(
                splitConfidence: 1, skewConfidence: 0.6, skewAngleDegrees: angle, detectionConfidence: 1,
                hasContentBox: true
            ).skew
        }
        #expect(skew(at: 0.049) == 1.0 && skew(at: -0.049) == 1.0)
        #expect(skew(at: 0.051) == 0.6 && skew(at: -0.051) == 0.6)
    }

    @Test("The pipeline stores the terms with every page; the page table names the weakest term of a flagged page")
    func pipelineAndPageTable() async throws {
        let output = try await AdjustmentsTests.pipeline().processGrayscalePages(
            AdjustmentsTests.book(), writer: NullWriter(), accelerator: PortableComputeAccelerator(), existingManifest: nil
        )
        var manifest = output.manifest
        #expect(!manifest.pages.isEmpty)
        for record in manifest.pages {
            let terms = try #require(record.confidenceTerms)
            #expect(record.overallConfidence == terms.overall)
            #expect(record.skewConfidence == terms.measuredSkew)
            #expect(record.flaggedLowConfidence == (terms.overall < 0.75))
        }

        manifest.pages[0].flaggedLowConfidence = true
        manifest.pages[0].confidenceTerms = PageConfidenceTerms(
            splitConfidence: 1.0, skewConfidence: 0.3, skewAngleDegrees: 2.0, detectionConfidence: 0.9, hasContentBox: true
        )
        #expect(ScanTailorCLI.formatPageTable(manifest).contains("LOW-CONF(skew)"))
        // A manifest written before the terms were reported apart still marks the page.
        manifest.pages[0].confidenceTerms = nil
        let table = ScanTailorCLI.formatPageTable(manifest)
        #expect(table.contains("LOW-CONF") && !table.contains("LOW-CONF("))
        let old = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONEncoder().encode(manifest))
        #expect(old.pages[0].confidenceTerms == nil && old.pages[1].confidenceTerms != nil)
    }
}

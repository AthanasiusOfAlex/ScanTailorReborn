import Foundation
import ScanTailorContracts
import ScanTailorCore
import ScanTailorPipeline

extension ScanTailorCLI {
    /// What a run's scale rests on and what came of it: the facts behind the scale line, and the `scale` field of
    /// `inspect --json`.
    public struct ScaleReport: Codable, Equatable {
        /// Why a declared scale is worth checking.
        public enum Doubt: String, Codable, Sendable {
            case small, large
        }

        public var basis: ScaleBasis
        /// The option that gave the scale, with its value (basis `given` only).
        public var given: String?
        /// Size of the body type in the output, in points (absent when no type was measured).
        public var bodyTypePoints: Double?
        /// Size the body type would have at the source's declared page size (only where the source was rescaled).
        public var declaredBodyTypePoints: Double?
        /// The book's page, in inches.
        public var pageInches: PageRow.Inches
        /// Whether the source's declared page size was changed.
        public var wasRescaled: Bool
        /// The `--input-dpi` that gives the same scale (only where the source was rescaled).
        public var equivalentInputDPI: Int?
        /// Set when a declared scale gives a body type unusual for a book. The scale is not changed for it.
        public var doubt: Doubt?
    }

    public static func scaleReport(
        _ manifest: BookProcessingManifest,
        configuration: FontScaleAnalyzer.Configuration = .init()
    ) -> ScaleReport {
        func tenths(_ value: Double) -> Double { (value * 10).rounded() / 10 }
        let facts = manifest.scaleBasisFromFacts()
        let basis = manifest.scaleBasis ?? facts.basis
        let estimate = manifest.fontScaleEstimate
        let dpi = Double(max(1, manifest.processingDPI))
        let canvas = manifest.canonicalCanvasSizeAtProcessingDPI
        let whole = Size2D(width: Double(canvas.width) / dpi, height: Double(canvas.height) / dpi)
        let page = estimate?.estimatedSinglePageSizeInches
            ?? (basis == .fallback
                ? FontScaleAnalyzer(configuration: configuration).clampAntiBillboardPageSizeInches(whole).sizeInches
                : whole)
        let body = estimate.flatMap { $0.estimatedBodyPointSize > 0 ? tenths($0.estimatedBodyPointSize * manifest.canvasReduction) : nil }
        let rescaled = estimate?.wasAutoRescaled ?? false

        var doubt: ScaleReport.Doubt? = nil
        if basis == .declared, let body {
            if body < configuration.smallBodyTypePointSize { doubt = .small }
            if body > configuration.largeBodyTypePointSize { doubt = .large }
        }
        return ScaleReport(
            basis: basis,
            given: manifest.scaleBasis == nil ? facts.given : manifest.scaleGiven,
            bodyTypePoints: body,
            declaredBodyTypePoints: rescaled
                ? estimate.flatMap { $0.declaredBodyPointSizeBeforeRescale > 0 ? tenths($0.declaredBodyPointSizeBeforeRescale) : nil }
                : nil,
            pageInches: .init(width: page.width, height: page.height),
            wasRescaled: rescaled,
            equivalentInputDPI: rescaled ? estimate.map { Int($0.inferredSourceOpticalDPI.rounded()) } : nil,
            doubt: doubt
        )
    }

    /// The one line that says what the scale rests on, the size of the body type and the page (ruling R2).
    public static func formatScaleLine(_ manifest: BookProcessingManifest) -> String {
        let report = scaleReport(manifest)
        let page = String(format: "%.2f x %.2f in", report.pageInches.width, report.pageInches.height)
        let sizes = report.bodyTypePoints.map { String(format: "Body type about %.1f pt, page ", $0) + page + "." } ?? "Page \(page)."
        // --input-dpi sets the scale as 72/dpi of the declared page, whatever the resolution of the picture in it.
        let ask = "If the size of the printed page is known, give --page-size, or --input-dpi (a lower number makes the page larger)."

        switch report.basis {
        case .declared:
            let setsPage = manifest.pageSize != nil ? "--page-size" : manifest.contentBoxSize != nil ? "--content-box-size" : nil
            var line = "Scale: as the source declares" + (setsPage.map { " (\($0) sets the page, not the type)" } ?? "") + ". " + sizes
            switch report.doubt {
            case .small:
                line += " The body type is small for a book: if the size of the printed page is known and the source's is smaller, correct the scale with --input-dpi (72 keeps the declared size; a lower number enlarges it in proportion, 60 to 1.2 times)."
            case .large:
                line += " The body type is large for a book: if the size of the printed page is known and the source's is larger, correct the scale with --input-dpi (72 keeps the declared size; a higher number reduces it in proportion, 80 to 0.9 times)."
            case nil:
                break
            }
            return line
        case .judgedFromType:
            var line = "Scale: judged from the type, because the source declares no usable resolution"
            var target = ""
            if let estimate = manifest.fontScaleEstimate, estimate.declaredBodyPointSizeBeforeRescale > 0 {
                line += String(format: " (as declared, the body type would be %.1f pt)", estimate.declaredBodyPointSizeBeforeRescale)
                // From the run's own facts, not from today's target: an older manifest is described as it was made.
                let aimed = (estimate.declaredBodyPointSizeBeforeRescale * estimate.appliedScaleCorrectionFactor * 10).rounded() / 10
                target = String(format: "Set so that the body type is about %g pt: page ", aimed)
            } else {
                target = "Page "
            }
            let same = report.equivalentInputDPI.map { ", the same as --input-dpi \($0)" } ?? ""
            return "\(line). \(target)\(page)\(same). \(ask)"
        case .given:
            return "Scale: as given\(report.given.map { " (\($0))" } ?? ""). \(sizes)"
        case .fallback:
            return "Scale: a fallback, not a measure of the book: the size the source declares is too large, and the type did not settle it. \(sizes) \(ask)"
        }
    }

    /// What a run prints about its scale: the scale line, under the warning when the page size could not be determined.
    public static func formatScaleSummary(_ manifest: BookProcessingManifest) -> String {
        let line = formatScaleLine(manifest)
        guard manifest.physicalScaleAmbiguous else { return line }
        let page = scaleReport(manifest).pageInches
        let size = String(format: "%.2f\" x %.2f\"", page.width, page.height)
        return "WARNING [physicalScaleAmbiguous=true]: Physical page scale could not be determined automatically with high confidence (estimated height > 14\"). Clamped output canvas to \(size) to prevent billboard pages. Escalate to user and re-run with --page-size (e.g. octavo, trade-paperback, a5, a4, letter, or <w>x<h>) or --input-dpi.\n" + line
    }
}

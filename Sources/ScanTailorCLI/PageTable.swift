import Foundation
import ScanTailorContracts
import ScanTailorCore
import ScanTailorPipeline

extension ScanTailorCLI {
    /// One page of `inspect --pages`: everything an agent needs to judge size and margins, in inches.
    public struct PageRow: Codable, Equatable {
        public struct Inches: Codable, Equatable {
            public var width: Double
            public var height: Double
        }

        public struct Margins: Codable, Equatable {
            public var left: Double
            public var top: Double
            public var right: Double
            public var bottom: Double
        }

        /// 1-based output page number.
        public var page: Int
        /// Stable scan-based name for adjustments files (`s12`, `s12L`, `s12R`).
        public var scan: String
        public var side: String
        public var tier: String
        /// Why the page is a dimensional outlier (empty for canonical pages).
        public var outlierKinds: [String]
        /// `true` when the page is drawn on a canvas of its own.
        public var ownCanvas: Bool
        /// The page's canvas in inches at the processing resolution (before any anti-billboard scaling).
        public var canvasInches: Inches
        /// The PDF page size in inches when the page has its own canvas.
        public var pdfPageInches: Inches?
        public var textBlockInches: Inches?
        /// Space between the text block and each edge of the page.
        public var marginsInches: Margins?
        public var skewDegrees: Double
        public var dewarped: Bool
        /// `true` when the page's scan was a 1-bit scan whose dithered shading was turned back into gray.
        public var descreened: Bool
        public var confidence: Double
        public var flaggedLowConfidence: Bool
        /// The lowest of the confidence terms (`split`, `skew` or `detection`) on a low-confidence page whose
        /// manifest reports the terms.
        public var weakestConfidenceTerm: String?
        /// Names of the manual overrides stored for the page.
        public var overrides: [String]
        /// `camera` when the page's scan was taken for a camera photo (crop to the paper, strict margins,
        /// text-block scaling), `flatCopy` for a flat copy with a dark surround (crop to the paper only), absent
        /// for an ordinary scan.
        public var scanClass: String? = nil
        /// What the book's scale rests on, its body type and page: the same on every row, as the rows are the whole
        /// of `inspect --json`.
        public var scale: ScaleReport? = nil
    }

    private static func inches(_ pixels: Int, dpi: Int) -> Double {
        (Double(pixels) / Double(max(1, dpi)) * 1000).rounded() / 1000
    }

    private static func overrideNames(_ o: PageManualOverride?) -> [String] {
        guard let o else { return [] }
        var names: [String] = []
        if o.overrideSkewDegrees != nil { names.append("skew") }
        if o.disableDewarp != nil { names.append("disableDewarp") }
        if o.binarizeDPI != nil { names.append("binarizeDPI") }
        if o.overrideContentBox != nil { names.append("contentBox") }
        if o.eraseRects != nil { names.append("erase") }
        if o.overrideDestinationOrigin != nil { names.append("origin") }
        if o.destinationOffset != nil { names.append("offset") }
        if o.forcedTier != nil { names.append("tier") }
        if o.dimensionClass != nil { names.append("outlier") }
        if o.pageSizeInches != nil { names.append("pageSize") }
        if o.keep != nil { names.append("keep") }
        if o.runningHeader != nil { names.append("runningHeader") }
        if o.verticalRegistration != nil { names.append("verticalRegistration") }
        if o.borderFallback != nil { names.append("borderFallback") }
        return names
    }

    /// The per-page table behind `inspect --pages`.
    public static func pageRows(_ manifest: BookProcessingManifest) -> [PageRow] {
        let dpi = manifest.processingDPI
        let descreenedScans = Set(manifest.sourcePageGeometry.filter { $0.descreen != nil }.map(\.sourcePageIndex))
        var scanClasses: [Int: String] = [:]
        for geometry in manifest.sourcePageGeometry {
            if geometry.looksLikeCameraPhoto { scanClasses[geometry.sourcePageIndex] = "camera" }
            else if geometry.isFlatCopy && geometry.hasDarkSurround { scanClasses[geometry.sourcePageIndex] = "flatCopy" }
        }
        let scale = scaleReport(manifest)
        return manifest.pages.map { record in
            let plan = record.layoutPlan
            var margins: PageRow.Margins? = nil
            var block: PageRow.Inches? = nil
            if let box = plan.sourceContentBox, !box.isEmpty {
                block = .init(width: inches(box.width, dpi: dpi), height: inches(box.height, dpi: dpi))
                margins = .init(
                    left: inches(plan.destinationOrigin.x, dpi: dpi),
                    top: inches(plan.destinationOrigin.y, dpi: dpi),
                    right: inches(plan.canvasSize.width - plan.destinationOrigin.x - box.width, dpi: dpi),
                    bottom: inches(plan.canvasSize.height - plan.destinationOrigin.y - box.height, dpi: dpi)
                )
            }
            let own = record.dimension?.pdfPageSizePoints
            return PageRow(
                page: record.outputPageIndex + 1,
                scan: manifest.scanReference(of: record),
                side: record.bookSide.rawValue,
                tier: plan.tier.rawValue,
                outlierKinds: plan.isDimensionOutlier ? (record.dimension?.kinds.map(\.rawValue) ?? []) : [],
                ownCanvas: own != nil,
                canvasInches: .init(width: inches(plan.canvasSize.width, dpi: dpi), height: inches(plan.canvasSize.height, dpi: dpi)),
                pdfPageInches: own.map { .init(width: ($0.width / 72 * 1000).rounded() / 1000, height: ($0.height / 72 * 1000).rounded() / 1000) },
                textBlockInches: block,
                marginsInches: margins,
                skewDegrees: (record.skewAngleDegrees * 100).rounded() / 100,
                dewarped: record.dewarpApplied,
                descreened: descreenedScans.contains(record.sourcePageIndex),
                confidence: (record.overallConfidence * 100).rounded() / 100,
                flaggedLowConfidence: record.flaggedLowConfidence,
                weakestConfidenceTerm: record.flaggedLowConfidence ? record.confidenceTerms?.weakest : nil,
                overrides: overrideNames(record.manualOverride),
                scanClass: scanClasses[record.sourcePageIndex],
                scale: scale
            )
        }
    }

    /// A compact text table of the pages, followed by how uniform the margins of ordinary full-body pages are.
    public static func formatPageTable(_ manifest: BookProcessingManifest) -> String {
        let rows = pageRows(manifest)
        var lines: [String] = []
        lines.append("page scan   side   tier  page(in)     text(in)     margins L/T/R/B (in)       skew   conf  notes")
        for row in rows {
            let page = row.pdfPageInches ?? row.canvasInches
            let pageText = String(format: "%.2fx%.2f", page.width, page.height)
            let textBlock = row.textBlockInches.map { String(format: "%.2fx%.2f", $0.width, $0.height) } ?? "-"
            let margins = row.marginsInches.map { String(format: "%.2f/%.2f/%.2f/%.2f", $0.left, $0.top, $0.right, $0.bottom) } ?? "-"
            var notes: [String] = []
            if row.ownCanvas { notes.append("own canvas") }
            if !row.outlierKinds.isEmpty { notes.append("outlier:" + row.outlierKinds.joined(separator: "+")) }
            else if row.ownCanvas { notes.append("outlier") }
            if row.flaggedLowConfidence { notes.append("LOW-CONF" + (row.weakestConfidenceTerm.map { "(\($0))" } ?? "")) }
            if row.dewarped { notes.append("dewarped") }
            if row.descreened { notes.append("descreened") }
            if row.scanClass == "camera" { notes.append("camera") }
            if row.scanClass == "flatCopy" { notes.append("flat-copy") }
            if !row.overrides.isEmpty { notes.append("set:" + row.overrides.joined(separator: ",")) }
            let tier: String
            switch row.tier {
            case "fullBody": tier = "T1"
            case "edgeAnchoredPartial": tier = "T2"
            default: tier = "T3"
            }
            func pad(_ text: String, _ width: Int) -> String {
                text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
            }
            lines.append(
                String(format: "%4d ", row.page) + pad(row.scan, 6) + " " + pad(row.side, 6) + " " + pad(tier, 5) + " "
                    + pad(pageText, 12) + " " + pad(textBlock, 12) + " " + pad(margins, 25) + " "
                    + String(format: "%+5.2f  %4.2f  ", row.skewDegrees, row.confidence) + notes.joined(separator: " ")
            )
        }

        // Uniformity of ordinary full-body pages, per side: the number to drive toward zero.
        func spread(_ values: [Double]) -> String {
            guard let lo = values.min(), let hi = values.max() else { return "-" }
            return String(format: "%.3f", hi - lo)
        }
        for side in ["verso", "recto", "single"] {
            let group = rows.filter { $0.side == side && $0.tier == "fullBody" && !$0.ownCanvas }
            guard group.count >= 2 else { continue }
            let m = group.compactMap(\.marginsInches)
            lines.append(
                "Full-body \(side) pages (\(group.count)): margin spread left \(spread(m.map(\.left))) · top \(spread(m.map(\.top))) · right \(spread(m.map(\.right))) · bottom \(spread(m.map(\.bottom))) in"
            )
        }
        let ownCanvasPages = rows.filter(\.ownCanvas).map { String($0.page) }
        if !ownCanvasPages.isEmpty {
            lines.append("Pages on their own canvas (outliers): " + ownCanvasPages.joined(separator: ", "))
        }
        let flagged = rows.filter(\.flaggedLowConfidence).map { String($0.page) }
        if !flagged.isEmpty {
            lines.append("Low-confidence pages: " + flagged.joined(separator: ", "))
        }
        if let leftOut = formatPagesLeftOut(manifest) { lines.append(leftOut) }
        lines.append(formatScaleLine(manifest))
        if let line = formatOpeningLine(manifest) { lines.append(line) }
        lines.append(formatReview(reviewFindings(manifest), pageSizeChange: manifest.adjustments?.pageSizeChange))
        if let runs = formatMarginRuns(manifest) { lines.append(runs) }
        if let marks = formatRecurringMarks(recurringMarks(manifest)) { lines.append(marks) }
        if let marks = formatLeftOutMarks(manifest) { lines.append(marks) }
        if let kept = formatKeptLightMarks(manifest) { lines.append(kept) }
        if let tints = formatDrawnTints(manifest) { lines.append(tints) }
        if let tints = formatUndrawnTints(manifest) { lines.append(tints) }
        return lines.joined(separator: "\n")
    }

    /// Every page left out of the book, one line each: the scan (and half), why, and how to keep it (`nil` when no
    /// page was left out). Printed at the end of a run and by `inspect`: whatever is not kept is announced.
    public static func formatPagesLeftOut(_ manifest: BookProcessingManifest) -> String? {
        guard !manifest.prunedPages.isEmpty else { return nil }
        var lines = ["Pages left out: \(manifest.prunedPages.count) (s1 is scan 1 of the source PDF, s1L and s1R its left and right halves)"]
        for pruned in manifest.prunedPages {
            let number = manifest.sourceScanNumbers.indices.contains(pruned.sourcePageIndex)
                ? manifest.sourceScanNumbers[pruned.sourcePageIndex] : pruned.sourcePageIndex + 1
            let scan = "s\(number)" + (pruned.splitSide == .leftVerso ? "L" : pruned.splitSide == .rightRecto ? "R" : "")
            let entry = "\"\(scan)\": { \"keep\": true } in the adjustments file"
            let keep: String
            switch pruned.kind {
            case "cover": keep = "to keep it: --scope cover-to-cover, or \(entry)"
            case "coverSheet": keep = "to keep it: --cover-handling keep (or --scope cover-to-cover), or \(entry)"
            case "leadingBlank", "trailingBlank": keep = "to keep it: --scope cover-to-cover, or \(entry)"
            case "adjustment": keep = "to keep it: remove \"drop\" from its entry in the adjustments file"
            default: keep = "to keep it: \(entry)"
            }
            lines.append("  - \(scan): \(pruned.reason); \(keep)")
        }
        return lines.joined(separator: "\n")
    }
}

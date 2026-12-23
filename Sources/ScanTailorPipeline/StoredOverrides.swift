import ScanTailorContracts
import ScanTailorCore

/// The per-page overrides of an earlier manifest, which a run lays under those of the adjustments file.
///
/// Each belongs to the scan (by its number in the source PDF) and the half it was stored for, never to an output page
/// number: the numbers shift when a cover or a blank page is left out, a page is dropped or a scan is split differently.
struct StoredOverrides: Sendable {
    private var overrides: [PageReference: PageManualOverride] = [:]

    init(_ manifest: BookProcessingManifest?) {
        guard let manifest else { return }
        for record in manifest.pages {
            guard let override = record.manualOverride else { continue }
            overrides[PageReference(scan: manifest.scanNumber(of: record), side: record.splitSide)] = override
        }
    }

    /// The override stored for `page` (`s12`, `s12L`).
    func override(for page: PageReference) -> PageManualOverride? { overrides[page] }

    /// The stored overrides that belong to no page of this run, for the report.
    /// - Parameter pages: Every page the run's scans gave, those left out of the book included.
    func unused(in pages: Set<PageReference>) -> [AdjustmentReport.Ignored] {
        let split = Set(pages.compactMap { page in
            if case .scan(let n, let half) = page, half != .whole { n } else { nil }
        })
        return overrides.keys.filter { !pages.contains($0) }.sorted().compactMap { page in
            guard case .scan(let n, let half) = page else { return nil }
            let reason = if split.contains(n) {
                "scan \(n) was split into two pages, s\(n)L and s\(n)R"
            } else if half != .whole, pages.contains(.scan(n, .whole)) {
                AdjustmentResolver.notSplit(n)
            } else {
                AdjustmentResolver.notProcessed(n)
            }
            return .init(reference: "\(page) (stored in the manifest)", reason: reason)
        }
    }
}

extension PageReference {
    /// The name of one page of a scan: `s12`, or `s12L` and `s12R` for the halves of a split one.
    init(scan: Int, side: PageSide) {
        switch side {
        case .single: self = .scan(scan, .whole)
        case .leftVerso: self = .scan(scan, .left)
        case .rightRecto: self = .scan(scan, .right)
        }
    }
}

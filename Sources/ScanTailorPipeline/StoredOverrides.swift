import ScanTailorContracts
import ScanTailorCore

/// The per-page overrides of an earlier manifest, which a run lays under those of the adjustments file.
///
/// They are matched by output page number. When a page before it was dropped, or a scan was split differently, a number
/// goes to another page. A stored `erase` would then take the print of that page, so its rectangles are used only on the
/// scan and half they were stored for.
struct StoredOverrides: Sendable {
    /// By output page index: the override, and the page it was stored for.
    private var pages: [Int: (override: PageManualOverride, page: PageReference)] = [:]

    init(_ manifest: BookProcessingManifest?) {
        for record in manifest?.pages ?? [] {
            guard let manifest, let override = record.manualOverride else { continue }
            pages[record.outputPageIndex] = (override, PageReference(scan: manifest.scanNumber(of: record), side: record.splitSide))
        }
    }

    /// The override stored for the output page at `index`, which is now `page`, without the rectangles of another page
    /// (`nil` when nothing else was stored, so that such a page counts as unedited).
    func override(at index: Int, for page: PageReference) -> PageManualOverride? {
        guard var stored = pages[index] else { return nil }
        if stored.page != page, stored.override.eraseRects != nil {
            stored.override.eraseRects = nil
            if stored.override == PageManualOverride() { return nil }
        }
        return stored.override
    }

    /// The stored rectangles that were not used, given the pages of the book in order.
    func unusedErasures(in book: [PageReference]) -> [AdjustmentReport.Ignored] {
        pages.sorted { $0.key < $1.key }.compactMap { index, stored in
            guard stored.override.eraseRects?.isEmpty == false else { return nil }
            let now: String
            if !book.indices.contains(index) {
                now = "there is no output page \(index + 1) (the book has \(book.count) pages)"
            } else if book[index] != stored.page {
                now = "page \(index + 1) is now \(book[index])"
            } else {
                return nil
            }
            return .init(reference: "page \(index + 1) erase", reason: "the rectangles stored in the manifest are those of \(stored.page), and \(now)")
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

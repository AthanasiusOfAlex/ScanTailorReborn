import ScanTailorContracts
import ScanTailorCore

// Finds out whether the content boxes of an adjustments file changed the page size of the whole book.

extension AdjustmentResolver {
    /// The `pages` keys that name an output page, the more specific ones later.
    func pageKeys(outputIndex: Int, scanIndex: Int, side: PageSide) -> [PageReference] {
        let scan = scanNumbers[scanIndex]
        switch side {
        case .leftVerso: return [.outputPage(outputIndex + 1), .scan(scan, .whole), .scan(scan, .left)]
        case .rightRecto: return [.outputPage(outputIndex + 1), .scan(scan, .whole), .scan(scan, .right)]
        case .single: return [.outputPage(outputIndex + 1), .scan(scan, .whole)]
        }
    }

    /// The entries for an output page, the more specific ones later, each as it applies to that page. The rectangles of
    /// `erase` under the name of a whole scan (`s12`) are not those of a half: each half has a frame of its own, and a
    /// stamp's place on one is type on the other. An entry with nothing else is left out.
    func entries(outputIndex: Int, scanIndex: Int, side: PageSide) -> [(key: PageReference, entry: PageAdjustment)] {
        pageKeys(outputIndex: outputIndex, scanIndex: scanIndex, side: side).compactMap { key in
            guard var entry = adjustments.pages[key] else { return nil }
            if side != .single, case .scan(_, .whole) = key { entry.erase = nil }
            return entry.fieldNames.isEmpty ? nil : (key, entry)
        }
    }

    /// The entries that set or nudge the content box of an output page.
    func contentBoxEntries(outputIndex: Int, scanIndex: Int, side: PageSide) -> [PageReference] {
        guard isActive, scanIndex < scanNumbers.count else { return [] }
        return pageKeys(outputIndex: outputIndex, scanIndex: scanIndex, side: side).filter {
            adjustments.pages[$0].map { $0.contentBoxRect != nil || $0.contentBoxNudge != nil } ?? false
        }
    }

    /// The page's override as ``override(outputIndex:scanIndex:side:base:)`` makes it, without the content boxes of
    /// the entries in `excluded`. Records nothing as applied.
    func override(
        withoutBoxesOf excluded: Set<PageReference>, outputIndex: Int, scanIndex: Int, side: PageSide, base: PageManualOverride?
    ) -> PageManualOverride? {
        var merged: PageAdjustment? = nil
        for (key, var entry) in entries(outputIndex: outputIndex, scanIndex: scanIndex, side: side) {
            if excluded.contains(key) {
                entry.contentBoxRect = nil
                entry.contentBoxNudge = nil
            }
            merged = merged.map { $0.merged(with: entry) } ?? entry
        }
        return merged.map { makeOverride(from: $0).overlaid(on: base) } ?? base
    }
}

extension AdjustmentReport.PageSizeChange {
    /// Up to this many entries, each is left out in turn to find those that make the difference.
    static let maximumEntriesTried = 20
    /// The smallest difference in width or height that is reported, in hundredths of an inch.
    static let minimumHundredths = 1

    /// Compares the book's page with the page it would have without the hand-made boxes.
    /// - Parameters:
    ///   - page: The book's canvas in pixels, as laid out with every box.
    ///   - entries: The entries that set or nudge a content box, in the order to name them.
    ///   - canvasWithoutBoxes: The canvas with the automatic boxes in place of those of the entries given.
    /// - Returns: `nil` when the width and the height each differ by less than 0.01 in.
    static func find(
        page: Size2I, dpi: Int, entries: [PageReference], canvasWithoutBoxes: (Set<PageReference>) -> Size2I
    ) -> Self? {
        func differ(_ a: Size2I, _ b: Size2I) -> Bool {
            max(abs(a.width - b.width), abs(a.height - b.height)) * 100 >= minimumHundredths * dpi
        }
        guard !entries.isEmpty else { return nil }
        let automatic = canvasWithoutBoxes(Set(entries))
        guard differ(page, automatic) else { return nil }
        var responsible = entries
        if entries.count > 1, entries.count <= maximumEntriesTried {
            let alone = entries.filter { differ(page, canvasWithoutBoxes([$0])) }
            // Named only when they account for the whole difference; boxes can also change the page only together.
            if !alone.isEmpty, !differ(canvasWithoutBoxes(Set(alone)), automatic) { responsible = alone }
        }
        func inches(_ size: Size2I) -> Size2D {
            Size2D(width: Double(size.width) / Double(dpi), height: Double(size.height) / Double(dpi))
        }
        return Self(pageInches: inches(page), withoutBoxesInches: inches(automatic), entries: responsible.map(\.description))
    }
}

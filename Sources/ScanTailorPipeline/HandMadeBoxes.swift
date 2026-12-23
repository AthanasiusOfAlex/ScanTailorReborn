import ScanTailorContracts
import ScanTailorCore

// Finds out whether the content boxes made by hand, in the adjustments file or stored in an earlier manifest, changed the
// page size of the whole book.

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

    /// The names of the hand-made boxes in force on an output page: the entries that set or nudge its box, else, for a box
    /// stored in an earlier manifest (`base`), the page's own scan name.
    func contentBoxEntries(outputIndex: Int, scanIndex: Int, side: PageSide, base: PageManualOverride?) -> [PageReference] {
        guard scanIndex < scanNumbers.count else { return [] }
        let named = entries(outputIndex: outputIndex, scanIndex: scanIndex, side: side).filter {
            $0.entry.contentBoxRect != nil || $0.entry.contentBoxNudge != nil
        }.map(\.key)
        if !named.isEmpty { return named }
        return base?.setsContentBox == true ? [PageReference(scan: scanNumbers[scanIndex], side: side)] : []
    }

    /// The page's override as ``override(outputIndex:scanIndex:side:base:)`` makes it, without the content boxes named
    /// in `excluded` (see ``contentBoxEntries(outputIndex:scanIndex:side:base:)``). Records nothing as applied.
    ///
    /// The stored box goes with any of the page's entries: a second run with the same files has the box of the file in
    /// its manifest too, and it is the same hand-made box.
    func override(
        withoutBoxesOf excluded: Set<PageReference>, outputIndex: Int, scanIndex: Int, side: PageSide, base: PageManualOverride?
    ) -> PageManualOverride? {
        var base = base
        if !excluded.isDisjoint(with: contentBoxEntries(outputIndex: outputIndex, scanIndex: scanIndex, side: side, base: base)) {
            base?.overrideContentBox = nil
            base?.contentBoxNudge = nil
        }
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
    ///   - entries: The names of the hand-made boxes, in the order to give them.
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

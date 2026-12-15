import ScanTailorContracts

extension ContentBoxDetector {
    /// Where a book sets its marginal print on one side of the text block: the band from `fromInches` to `toInches`
    /// out from the block's edge.
    public struct MarginaliaZone: Sendable, Equatable, Codable {
        /// Inner limit of the band, in inches from the text block's edge.
        public var fromInches: Double
        /// Outer limit of the band, in inches from the text block's edge.
        public var toInches: Double
        /// Number of pages whose marginal print taught the band.
        public var pageCount: Int

        public init(fromInches: Double, toInches: Double, pageCount: Int) {
            self.fromInches = fromInches
            self.toInches = toInches
            self.pageCount = pageCount
        }
    }

    /// The book's marginalia zones, left and right of the text block (`nil` on a side where none was learned).
    /// Inner and outer margins are not told apart: on the measured books the notes stand at the same distance on
    /// both.
    public struct MarginaliaModel: Sendable, Equatable, Codable {
        public var left: MarginaliaZone?
        public var right: MarginaliaZone?

        public init(left: MarginaliaZone? = nil, right: MarginaliaZone? = nil) {
            self.left = left
            self.right = right
        }

        /// Whether a zone was learned on either side.
        public var isEmpty: Bool { left == nil && right == nil }
    }

    /// Learns the book's marginalia zones from the pass 1 results of its pages, without the bitmaps.
    ///
    /// The evidence on each side is the page's ``DetectionResult/marginaliaBoxes`` whose retained cluster is
    /// glyph-like (``isGlyphLike(_:scale:)``), of two or more pieces (``Cluster/pieceCount``), shares rows with a
    /// line of the body rather than a running header (``bodyLineRows(of:block:scale:)``), and does not stand in the column of a run down the margin (a cluster
    /// of the page, retained or carried by a rejected candidate, that is ``isRunDownTheMargin(_:scale:)``, sharing
    /// half its width): for each, the gap from the text block's edge and its far end (gap plus width), in inches.
    /// Items whose far end lies more than 1.0 in out (a contents column) are left out. Only a page whose text block is
    /// at least 0.92 of the median text-block width of the pages that have one teaches: the labels and numbers
    /// beside the narrow block of a cover, a title page, a contents page or an appendix are not side notes. A zone
    /// exists on a side when the items stand on at least 3 pages (2 in a book of fewer than 5 pages with a text
    /// block): from the 5th percentile of their gaps to the 95th percentile of their far ends, widened by 0.03 in.
    /// Vertical download stamps recur at a steady gap too, but they are runs, never glyph-like, and the pieces in
    /// their columns are left out.
    /// - Parameters:
    ///   - results: The pages' results, in their final coordinates (pages with a content box set by hand left out).
    ///   - dpi: Resolution of the coordinates.
    public static func learnMarginalia(from results: [DetectionResult], dpi: Int) -> MarginaliaModel {
        let scale = Double(max(72, dpi)) / 600.0
        let inch = 600.0 * scale
        var items: [Bool: [(page: Int, gap: Double, far: Double)]] = [true: [], false: []]
        // Only full-width pages teach (finding of session 5: anscombe.1963 learned a zone from its cover, title and
        // contents pages, flannery.2001 from three appendix pages with a narrow block).
        let blockWidths = results.compactMap(\.textBlockBox).filter { !$0.isEmpty }.map { Double($0.width) }
        let minTeachingWidth = 0.92 * (percentile(blockWidths, 0.5) ?? 0)
        let minPages = blockWidths.count < 5 ? 2 : 3
        for (page, result) in results.enumerated() {
            guard let block = result.textBlockBox, !result.marginaliaBoxes.isEmpty,
                  Double(block.width) >= minTeachingWidth else { continue }
            let runs = (result.retainedClusters + result.rejectedClusters.compactMap(\.cluster))
                .filter { isRunDownTheMargin($0, scale: scale) }
            let bodyLines = bodyLineRows(of: result.retainedClusters.map(\.exactBounds), block: block, scale: scale)
            for box in result.marginaliaBoxes {
                // Only items of two or more pieces teach: a side note, a reference, a number of two digits. Single
                // specks of show-through that the page rule kept recur beside the text of some books (vasquez.1631,
                // vasquez.1614) and would teach a zone that puts back only more of them.
                guard let cluster = result.retainedClusters.first(where: { $0.exactBounds == box }),
                      (cluster.pieceCount ?? 0) >= 2,
                      isGlyphLike(cluster, scale: scale), let left = side(of: box, beside: block) else { continue }
                let inRunColumn = runs.contains { run in
                    let r = run.exactBounds
                    return r != box && side(of: r, beside: block) == left
                        && 2 * (min(r.maxX, box.maxX) - max(r.minX, box.minX)) >= box.width
                }
                // It must share rows with a line of the body, not with a header: a folio beside the running header
                // recurs at a steady gap too (long.2015).
                guard !inRunColumn, bodyLines.contains(where: { min($0.maxY, box.maxY) > max($0.minY, box.minY) }) else { continue }
                let gap = Double(left ? block.minX - box.maxX : box.minX - block.maxX) / inch
                let far = gap + Double(box.width) / inch
                guard far <= 1.0 else { continue }
                items[left, default: []].append((page, gap, far))
            }
        }
        func zone(_ side: [(page: Int, gap: Double, far: Double)]) -> MarginaliaZone? {
            let pages = Set(side.map(\.page)).count
            guard pages >= minPages,
                  let from = percentile(side.map(\.gap), 0.05),
                  let to = percentile(side.map(\.far), 0.95) else { return nil }
            return MarginaliaZone(fromInches: max(0, from - 0.03), toInches: to + 0.03, pageCount: pages)
        }
        return MarginaliaModel(left: zone(items[true] ?? []), right: zone(items[false] ?? []))
    }

    /// Puts back on one page the marginal print that the book's zones vouch for: a rejected marginal candidate
    /// (one that carries its cluster) of two or more pieces that is glyph-like, passed the positional tests of the
    /// page rule, and lies wholly inside the zone of its side and within the body's rows (with 0.2 in of slack) is
    /// retained, level with a line or not. A candidate of one piece is not: on the test corpus the zones put back
    /// only specks of show-through and paper-edge dots, and the page rule already keeps the print of one piece. The
    /// box, ``DetectionResult/marginaliaBoxes`` and the confidence follow. A page with nothing to put back is
    /// returned unchanged.
    /// - Parameters:
    ///   - model: The book's zones (``learnMarginalia(from:dpi:)``).
    ///   - result: The page's result, in the coordinates the model was learned in.
    ///   - dpi: Resolution of the coordinates.
    public static func applyMarginalia(_ model: MarginaliaModel, to result: DetectionResult, dpi: Int) -> DetectionResult {
        guard !model.isEmpty, let block = result.textBlockBox, let contentBox = result.contentBox else { return result }
        let scale = Double(max(72, dpi)) / 600.0
        let inch = 600.0 * scale
        let slack = Int((0.2 * inch).rounded())
        var reinstated: [Cluster] = []
        var remaining: [RejectedCluster] = []
        for item in result.rejectedClusters {
            guard let cluster = item.cluster, item.passesPositionalTests == true, (cluster.pieceCount ?? 0) >= 2,
                  let left = side(of: item.box, beside: block), let zone = left ? model.left : model.right,
                  item.box.minY >= block.minY - slack, item.box.maxY <= block.maxY + slack,
                  isGlyphLike(cluster, scale: scale) else {
                remaining.append(item)
                continue
            }
            let box = item.box
            let gap = Double(left ? block.minX - box.maxX : box.minX - block.maxX) / inch
            let far = gap + Double(box.width) / inch
            if gap >= zone.fromInches && far <= zone.toInches {
                reinstated.append(cluster)
            } else {
                remaining.append(item)
            }
        }
        guard !reinstated.isEmpty else { return result }
        let retained = result.retainedClusters + reinstated
        // The confidence is the retained share of the page's clustered ink; the total is recovered from it.
        let before = result.retainedClusters.reduce(0) { $0 + $1.foregroundPixels }
        let added = reinstated.reduce(0) { $0 + $1.foregroundPixels }
        let confidence = result.confidence > 0 && before > 0
            ? Double(before + added) / (Double(before) / result.confidence)
            : result.confidence
        return DetectionResult(
            contentBox: reinstated.reduce(contentBox) { $0.union($1.exactBounds) },
            mainBodyBox: result.mainBodyBox,
            retainedClusters: retained,
            rejectedClusters: remaining,
            hangingMarks: result.hangingMarks,
            creaseJoinedPieces: result.creaseJoinedPieces,
            textBlockBox: block,
            marginaliaBoxes: marginaliaBoxes(of: retained.map(\.exactBounds), beside: block),
            confidence: confidence
        )
    }

    /// The rows of the body's lines on a page: the retained clusters inside the text block's columns (0.033 in of
    /// slack) at most 0.35 in tall, top to bottom, without the top one when it stands apart from the next by more
    /// than one and a half times the commonest gap between lines and by 0.05 in more than it (a running header).
    static func bodyLineRows(of retained: [Rect2I], block: Rect2I, scale: Double) -> [Rect2I] {
        let inch = 600.0 * scale
        let slack = Int((20.0 * scale).rounded())
        let lines = retained.filter {
            $0.minX >= block.minX - slack && $0.maxX <= block.maxX + slack && Double($0.height) <= 0.35 * inch
        }.sorted { $0.minY < $1.minY }
        guard lines.count >= 3 else { return lines }
        let gaps = (0..<(lines.count - 1)).map { Double(lines[$0 + 1].minY - lines[$0].maxY) }.sorted()
        let median = gaps[gaps.count / 2]
        let topGap = Double(lines[1].minY - lines[0].maxY)
        return topGap > max(1.5 * median, median + 0.05 * inch) ? Array(lines.dropFirst()) : lines
    }

    /// The `p` quantile of `values` with linear interpolation between the ranks (`nil` when empty).
    static func percentile(_ values: [Double], _ p: Double) -> Double? {
        let sorted = values.sorted()
        guard let first = sorted.first else { return nil }
        guard sorted.count > 1 else { return first }
        let rank = p * Double(sorted.count - 1)
        let lower = Int(rank.rounded(.down)), upper = min(sorted.count - 1, lower + 1)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (rank - Double(lower))
    }
}

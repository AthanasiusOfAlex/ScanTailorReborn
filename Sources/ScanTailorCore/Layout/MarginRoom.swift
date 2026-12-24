import ScanTailorContracts

/// Which marginal marks the fit moves the text for. Junk kept as marginal print (pencil, specks, a fringe of the
/// paper's edge, pieces of a stamp) is drawn where it stands, but it claims no room on the page: only what looks like
/// type does. The decision is made here, at the fit, and not at the drawing: every retained mark stays retained, and
/// what of it reaches past the page edge is cut there and listed in "Pages to check".
extension MarginHarmonizer {
    /// The book's type height in pixels: the median over its pages of the median ``ContentBoxDetector/Cluster/pieceHeight``
    /// of the retained clusters of five pieces or more that are not marginal print. `nil` when no page has one.
    static func typeHeight(of detections: [ContentBoxDetector.DetectionResult]) -> Double? {
        let pages = detections.compactMap { page -> Double? in
            guard page.textBlockBox != nil else { return nil }
            let marginal = Set(page.marginaliaBoxes)
            let heights = page.retainedClusters
                .filter { ($0.pieceCount ?? 0) >= 5 && !marginal.contains($0.exactBounds) }
                .compactMap { $0.pieceHeight.map(Double.init) }
            return ContentBoxDetector.percentile(heights, 0.5)
        }
        return ContentBoxDetector.percentile(pages, 0.5)
    }

    /// The marginal marks of a page that claim no room at the fit (none when the book has no `typeHeight`, as in results
    /// without piece statistics). A cluster of ``ContentBoxDetector/DetectionResult/marginaliaBoxes`` claims room when
    /// one of these holds:
    ///
    /// 1. it is too large or too little known to be called a speck: held together with the text by a printed rule
    ///    (``ContentBoxDetector/Cluster/ruleChain``), a run down the margin, more than 0.4 in long, its pieces more than
    ///    0.2 in tall, or without a recorded piece height;
    /// 2. it ends within the book's marginalia zone on its side;
    /// 3. it is glyph-like, its ink fills at least 12 % of its box, and it is a word (two pieces or more, at least 1.2
    ///    times as wide as tall, its pieces at least 0.55 of the type height) or its pieces are at least 1.15 times the
    ///    type height (a figure standing alone);
    ///    So does a figure of the body's size: one row of up to three pieces, at least 0.9 of the type height and
    ///    narrower than tall (at most 0.9), that fill at least 30 % of the box, level with a line of the body;
    /// 4. it is glyph-like and its left or right end lies within 0.05 in of that of a cluster on its side that claims
    ///    room by 1 to 3 (a small figure in a column of numbers).
    ///
    /// A smaller mark of real print that stands alone outside any zone (an asterisk, a one-letter note, a lone 1) fails
    /// all four: chips of the paper's edge have the same size, shape and ink (hofstadter.1970 p. 11, vasquez.1631 p. 7).
    static func marksWithoutRoom(
        on page: ContentBoxDetector.DetectionResult, typeHeight: Double?, zones: ContentBoxDetector.MarginaliaModel?, scale: Double
    ) -> [Rect2I] {
        guard let typeHeight, let block = page.textBlockBox, !page.marginaliaBoxes.isEmpty else { return [] }
        let inch = 600.0 * scale
        let marginal = Set(page.marginaliaBoxes)
        let lines = page.retainedClusters.filter { ($0.pieceCount ?? 0) >= 5 && !marginal.contains($0.exactBounds) }.map(\.exactBounds)
        var claiming: [(left: Bool, box: Rect2I)] = []
        var others: [(left: Bool, cluster: ContentBoxDetector.Cluster)] = []
        for cluster in page.retainedClusters where marginal.contains(cluster.exactBounds) {
            let box = cluster.exactBounds
            guard let left = ContentBoxDetector.side(of: box, beside: block) else { continue }
            let far = Double(left ? block.minX - box.minX : box.maxX - block.maxX) / inch
            let zone = left ? zones?.left : zones?.right
            let large = cluster.ruleChain == true || ContentBoxDetector.isRunDownTheMargin(cluster, scale: scale)
                || Double(max(box.width, box.height)) > 0.4 * inch
                || (cluster.pieceHeight.map { Double($0) > 0.2 * inch } ?? true)
            if large || (zone.map { far <= $0.toInches } ?? false) || looksLikeType(cluster, typeHeight: typeHeight, scale: scale)
                || looksLikeFigure(cluster, typeHeight: typeHeight, levelWith: lines, scale: scale) {
                claiming.append((left, box))
            } else {
                others.append((left, cluster))
            }
        }
        let tolerance = Int((30.0 * scale).rounded())
        return others.filter { mark in
            let box = mark.cluster.exactBounds
            return !(ContentBoxDetector.isGlyphLike(mark.cluster, scale: scale) && claiming.contains {
                $0.left == mark.left && (abs($0.box.minX - box.minX) <= tolerance || abs($0.box.maxX - box.maxX) <= tolerance)
            })
        }.map(\.cluster.exactBounds)
    }

    /// The union of `boxes` that are not in `left` (`nil` when none remains).
    static func union(of boxes: [Rect2I], without left: [Rect2I]) -> Rect2I? {
        let left = Set(left)
        let kept = boxes.filter { !left.contains($0) }
        guard let first = kept.first else { return nil }
        return kept.dropFirst().reduce(first) { $0.union($1) }
    }

    /// Condition 3 of ``marksWithoutRoom(on:typeHeight:zones:scale:)``: a word, or a figure standing alone.
    private static func looksLikeType(_ cluster: ContentBoxDetector.Cluster, typeHeight: Double, scale: Double) -> Bool {
        guard let pieceHeight = cluster.pieceHeight.map(Double.init), ContentBoxDetector.isGlyphLike(cluster, scale: scale),
              Double(cluster.foregroundPixels) >= 0.12 * Double(cluster.exactBounds.area) else { return false }
        let isWord = (cluster.pieceCount ?? 0) >= 2
            && Double(cluster.exactBounds.width) >= 1.2 * Double(cluster.exactBounds.height) && pieceHeight >= 0.55 * typeHeight
        return isWord || pieceHeight >= 1.15 * typeHeight
    }

    /// Condition 3 of ``marksWithoutRoom(on:typeHeight:zones:scale:)`` for figures of the body's size: the middle of the
    /// mark lies in the rows of a cluster of the body (`lines`). On the test corpus, with the zones switched off, five
    /// marks pass that nothing else takes for type, all printed numbers, and no junk.
    private static func looksLikeFigure(
        _ cluster: ContentBoxDetector.Cluster, typeHeight: Double, levelWith lines: [Rect2I], scale: Double
    ) -> Bool {
        guard let pieces = cluster.pieceCount, (1...3).contains(pieces),
              let pieceHeight = cluster.pieceHeight.map(Double.init), let pieceWidth = cluster.pieceWidth.map(Double.init),
              ContentBoxDetector.isGlyphLike(cluster, scale: scale) else { return false }
        let box = cluster.exactBounds, middle = (box.minY + box.maxY) / 2
        return pieceHeight >= 0.9 * typeHeight && pieceWidth <= 0.9 * pieceHeight && Double(box.height) <= 1.3 * pieceHeight
            && Double(cluster.foregroundPixels) >= 0.3 * Double(box.area)
            && lines.contains { $0.minY <= middle && middle < $0.maxY }
    }
}

extension MarginHarmonizer.PageLayoutPlan {
    /// The content box without the marks that claimed no room at the fit (``marksWithoutRoom``): the union of the other
    /// retained cluster boxes, or ``sourceContentBox`` when there are none, or nothing else.
    public var sourceContentBoxClaimingRoom: Rect2I? {
        guard let marks = marksWithoutRoom, !marks.isEmpty else { return sourceContentBox }
        return MarginHarmonizer.union(of: retainedClusterBoxes, without: marks) ?? sourceContentBox
    }
}

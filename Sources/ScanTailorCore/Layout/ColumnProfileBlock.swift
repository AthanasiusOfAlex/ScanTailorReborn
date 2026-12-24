import ScanTailorContracts

extension ContentBoxDetector {
    /// The column profile of a page: for each strip of 0.02 in from the page's left edge, on how many of the body's
    /// rows it holds ink. The columns of a tight page stand out in it where the clusters do not (whole paragraphs
    /// fused with the side notes beside them).
    public struct ColumnProfile: Sendable, Equatable, Codable {
        /// Width of a strip in pixels.
        public var strip: Int
        /// Number of rows measured (the rows of the page's main body).
        public var rows: Int
        /// Rows with ink, per strip. A last strip narrower than the others is left out.
        public var inked: [Int]

        public init(strip: Int, rows: Int, inked: [Int]) {
            self.strip = strip
            self.rows = rows
            self.inked = inked
        }

        /// Measures `bitmap` over the rows of `body` (`nil` when there are none).
        static func measure(_ bitmap: borrowing BinaryBitmap, body: Rect2I, scale: Double) -> ColumnProfile? {
            let strip = max(1, Int((12.0 * scale).rounded()))
            let first = max(0, body.minY), last = min(bitmap.height, body.maxY)
            let count = bitmap.width / strip, stride = bitmap.wordsPerRow
            guard last > first, count > 0 else { return nil }
            var inked = [Int](repeating: 0, count: count)
            bitmap.withUnsafeWords { words in
                for y in first..<last {
                    let row = y * stride
                    for k in 0..<count {
                        // Bit 63 of a word is its leftmost pixel.
                        let x0 = k * strip, x1 = x0 + strip - 1
                        let w0 = x0 >> 6, w1 = x1 >> 6
                        var ink: UInt64 = 0
                        for w in w0...w1 {
                            var word = words[row + w]
                            if w == w0 { word &= ~UInt64(0) >> UInt64(x0 & 63) }
                            if w == w1 { word &= ~UInt64(0) << UInt64(63 - (x1 & 63)) }
                            ink |= word
                        }
                        if ink != 0 { inked[k] += 1 }
                    }
                }
            }
            return ColumnProfile(strip: strip, rows: last - first, inked: inked)
        }
    }

    // MARK: - The text blocks of a book from its column profiles

    /// The pages of a book whose columns have one width although their text blocks do not get the block their column
    /// profile shows; every other book, and every other page, is returned unchanged.
    ///
    /// In a tight book with side notes (vasquez.1631, vasquez.1614) whole paragraphs fuse with the notes beside them, so
    /// ``textBlockBox(retained:body:scale:)`` finds a handful of wide clusters whose ends lie in the notes on some
    /// pages and at the columns on others. The columns stand out in the column profile on all of them.
    ///
    /// 1. **The columns of a page** (``profileColumns(of:block:)``): the outermost strips inside its text block with
    ///    ink on at least 0.6 of the median share of rows over the block's middle half.
    /// 2. **The gate.** At least 5 pages with a profile and a body at least 4 in tall; the 10th to 90th percentile
    ///    spread of their text blocks' widths at least 0.3 in, and that of their columns' widths at most 0.15 in.
    ///    The book's column width is the median of the latter.
    ///    And what makes the blocks differ must be side notes (all three, as a bibliography, an index, a dictionary or a
    ///    dialogue with outdented first lines meets the first two):
    ///    - on at least two thirds of these pages a piece of a note stands free to the left of the columns
    ///      (``hasNote(_:beside:left:strip:scale:)``), and on at least two thirds to the right of them;
    ///    - the notes stand behind a strip of little ink, which an outdented line crosses: the median of
    ///      ``whiteStripShares(in:block:columns:inch:)`` is at most 0.3.
    /// 3. **The block.** A page whose text block is more than 0.1 in wider than that gets the window of the column
    ///    width with the clearest step at both its ends (``columnWindow(in:block:width:)``) as the block's columns,
    ///    when that step is over 0.25; the rows stay. ``DetectionResult/marginaliaBoxes`` follow the new block.
    ///
    /// Camera pages carry no profile: they neither count for the gate nor change.
    /// - Parameters:
    ///   - detections: The pages' results, in their final coordinates (pages with a content box set by hand left out).
    ///   - dpi: Resolution of the coordinates.
    /// - Returns: The results in the same order.
    public static func settleTextBlocks(_ detections: [DetectionResult], dpi: Int) -> [DetectionResult] {
        settleTextBlocks(detections, gate: columnGate(of: detections, dpi: dpi), dpi: dpi)
    }

    /// What the gate of ``settleTextBlocks(_:dpi:)`` found on the pages of a book. It stands in the manifest, so that a
    /// part of the book is settled as the whole of it.
    public struct ColumnGate: Sendable, Equatable, Codable {
        /// The width of the book's columns in inches; `nil` when the gate is shut and every page keeps its block.
        public var columnWidthInches: Double?

        public init(columnWidthInches: Double?) { self.columnWidthInches = columnWidthInches }
    }

    /// Step 2 of ``settleTextBlocks(_:dpi:)``: the gate, on all pages of a book.
    public static func columnGate(of detections: [DetectionResult], dpi: Int) -> ColumnGate {
        let inch = Double(max(72, dpi))
        var released: [Double] = [], columns: [Double] = [], whiteStrips: [Double] = []
        var notesLeft = 0, notesRight = 0
        for page in detections {
            guard let profile = page.columnProfile, let block = page.textBlockBox, let body = page.mainBodyBox,
                  Double(body.height) >= 4.0 * inch, let found = profileColumns(of: profile, block: block) else { continue }
            released.append(Double(block.width) / inch)
            columns.append(Double(found.count * profile.strip) / inch)
            whiteStrips += whiteStripShares(in: profile, block: block, columns: found, inch: inch)
            if hasNote(page, beside: found, left: true, strip: profile.strip, scale: inch / 600) { notesLeft += 1 }
            if hasNote(page, beside: found, left: false, strip: profile.strip, scale: inch / 600) { notesRight += 1 }
        }
        func spread(_ widths: [Double]) -> Double { (percentile(widths, 0.9) ?? 0) - (percentile(widths, 0.1) ?? 0) }
        guard released.count >= 5, spread(released) >= 0.3, spread(columns) <= 0.15,
              3 * min(notesLeft, notesRight) >= 2 * released.count,
              let whiteStrip = percentile(whiteStrips, 0.5), whiteStrip <= 0.3 else { return ColumnGate(columnWidthInches: nil) }
        return ColumnGate(columnWidthInches: percentile(columns, 0.5))
    }

    /// Step 3 of ``settleTextBlocks(_:dpi:)``: the blocks of the pages of a book with this gate, each page by itself.
    public static func settleTextBlocks(_ detections: [DetectionResult], gate: ColumnGate, dpi: Int) -> [DetectionResult] {
        guard let columnWidth = gate.columnWidthInches else { return detections }
        let inch = Double(max(72, dpi))
        return detections.map { page in
            guard let profile = page.columnProfile, let block = page.textBlockBox,
                  Double(block.width) / inch > columnWidth + 0.1,
                  let window = columnWindow(in: profile, block: block, width: columnWidth * inch) else { return page }
            return page.withTextBlock(Rect2I(minX: window.lowerBound, minY: block.minY, maxX: window.upperBound, maxY: block.maxY))
        }
    }

    /// Whether a piece of a side note stands free beside the page's columns: a retained glyph-like cluster of at least
    /// four pieces (a word; a line or verse number has fewer), level with the body and wholly outside `columns` to
    /// within a strip. An outdented word is part of its line, and never stands so.
    ///
    /// Measured: on 13 to 15 of 16 pages of vasquez.1631 and vasquez.1614 on each side; the nearest other book is SLE.2,
    /// 11 of 15 at the left and 7 at the right.
    static func hasNote(_ page: DetectionResult, beside columns: Range<Int>, left: Bool, strip: Int, scale: Double) -> Bool {
        guard let body = page.mainBodyBox else { return false }
        return page.retainedClusters.contains { cluster in
            let box = cluster.exactBounds
            return (cluster.pieceCount ?? 0) >= 4 && box.maxY > body.minY && box.minY < body.maxY
                && (left ? box.maxX <= (columns.lowerBound + 1) * strip : box.minX >= (columns.upperBound - 1) * strip)
                && isGlyphLike(cluster, scale: scale)
        }
    }

    /// How empty the page is just beside its columns: for each side where the text block runs more than 0.1 in past
    /// them, the share of inked rows on the emptiest of the eight strips outside them, over the median share of the
    /// block's middle half. Medians per book: vasquez.1631 0.07, vasquez.1614 0.19; hanging entries 0.5.
    static func whiteStripShares(in profile: ColumnProfile, block: Rect2I, columns: Range<Int>, inch: Double) -> [Double] {
        let count = profile.inked.count, reach = 8
        let first = max(0, block.minX / profile.strip), end = min(count, block.maxX / profile.strip)
        let quarter = (end - first) / 4
        guard first + quarter < end - quarter,
              let median = percentile(profile.inked[(first + quarter)..<(end - quarter)].map(Double.init), 0.5), median > 0 else { return [] }
        func emptiest(_ strips: Range<Int>) -> Double {
            Double(profile.inked[strips.clamped(to: 0..<count)].min() ?? 0) / median
        }
        var shares: [Double] = []
        if Double(columns.lowerBound * profile.strip - block.minX) > 0.1 * inch {
            shares.append(emptiest((columns.lowerBound - reach)..<columns.lowerBound))
        }
        if Double(block.maxX - columns.upperBound * profile.strip) > 0.1 * inch {
            shares.append(emptiest(columns.upperBound..<(columns.upperBound + reach)))
        }
        return shares
    }

    /// The strips of the page's columns: from the first to the last strip inside `block` whose share of inked rows is at
    /// least 0.6 of the median over the block's middle half. `nil` when that half is under 0.2 in wide.
    static func profileColumns(of profile: ColumnProfile, block: Rect2I) -> Range<Int>? {
        let first = max(0, block.minX / profile.strip)
        let end = min(profile.inked.count, max(first + 1, block.maxX / profile.strip))
        let quarter = (end - first) / 4
        guard end - first - 2 * quarter >= 10,
              let median = percentile(profile.inked[(first + quarter)..<(end - quarter)].map(Double.init), 0.5) else { return nil }
        let inside = (first..<end).filter { Double(profile.inked[$0]) >= 0.6 * median }
        guard let low = inside.first, let high = inside.last else { return nil }
        return low..<(high + 1)
    }

    /// The window `width` pixels wide that stands best on the columns: over the text block `block` with 0.06 in of
    /// play at each end, the one whose weaker end has the largest step. The step at an end is the mean share of inked
    /// rows in the 0.2 in inside it less that in the 0.2 in outside it (without the strip at the end itself), over the
    /// median share inside the block (its outer quarters left out).
    /// - Returns: The window's columns in pixels, or `nil` when the best step is not over 0.25.
    static func columnWindow(in profile: ColumnProfile, block: Rect2I, width: Double) -> Range<Int>? {
        let strip = profile.strip, count = profile.inked.count, band = 10, play = 3
        let wide = Int((width / Double(strip)).rounded())
        let blockFirst = block.minX / strip, blockEnd = min(count, block.maxX / strip)
        let quarter = block.width / (4 * strip)
        guard wide > 0, blockFirst + quarter < blockEnd - quarter,
              let median = percentile(profile.inked[(blockFirst + quarter)..<(blockEnd - quarter)].map(Double.init), 0.5),
              median > 0 else { return nil }
        // Beyond the page's edges there is no ink.
        func mean(_ strips: Range<Int>) -> Double {
            Double(strips.clamped(to: 0..<count).reduce(0) { $0 + profile.inked[$1] }) / Double(strips.count)
        }
        let first = max(0, blockFirst - play), last = min(count - wide, blockEnd - wide + play)
        guard first <= last else { return nil }
        var best: (step: Double, first: Int)? = nil
        for a in first...last {
            let b = a + wide
            let left = mean(a..<(a + band)) - mean((a - band)..<(a - 1))
            let right = mean((b - band)..<b) - mean((b + 1)..<(b + band))
            let step = min(left, right) / median
            if best.map({ step > $0.step }) ?? true { best = (step, a) }
        }
        guard let best, best.step > 0.25 else { return nil }
        return (best.first * strip)..<((best.first + wide) * strip)
    }
}

extension ContentBoxDetector.DetectionResult {
    /// The same result with the text block `block`; the marginal boxes are those of the retained clusters beside it. A
    /// cluster that stood beside the old block without being listed (it lies under the rectangle of a rule's chain) is
    /// not listed now.
    func withTextBlock(_ block: Rect2I) -> Self {
        let retained = retainedClusters.map(\.exactBounds)
        let unlisted = Set(ContentBoxDetector.marginaliaBoxes(of: retained, beside: textBlockBox)).subtracting(marginaliaBoxes)
        return Self(
            contentBox: contentBox, mainBodyBox: mainBodyBox, retainedClusters: retainedClusters,
            rejectedClusters: rejectedClusters, hangingMarks: hangingMarks, creaseJoinedPieces: creaseJoinedPieces,
            textBlockBox: block,
            marginaliaBoxes: ContentBoxDetector.marginaliaBoxes(of: retained.filter { !unlisted.contains($0) }, beside: block),
            columnProfile: columnProfile, confidence: confidence)
    }
}

import Foundation
import ScanTailorContracts

/// The order in which a page's OCR lines are written into the PDF's hidden text layer (FINDINGS 2.2).
///
/// The OCR engines list the lines of a page from top to bottom and then from left to right, so on a page with two
/// columns the text jumped from one column to the other at every line. This rule looks for columns in the boxes alone:
///
/// 1. The rows at the head and the foot of the page that stand apart from the rest are set aside.
/// 2. A gutter is a line, slightly slanted if need be, with enough rows of text on both sides whose starts are aligned.
///    A box that crosses it (a heading, text over the full width) ends the columns: the page is read above, left column,
///    right column, below, and each part is searched again. A line that the OCR read across the gutter does not end them.
/// 3. Side notes at the outer edge of a column, and stamps set upright in the margin, go to the end of the page. Line,
///    page and Bekker numbers stay beside their line, and so does a column of labels ("Chapter 1") beside its entries.
///
/// A page without a gutter keeps the engine's order, apart from the notes and stamps. Footnotes follow their own column.
///
/// Calibrated on the 677 pages with text of the samples (run fix-s7d): of 111 pages with columns 92 come out right, 13
/// right but for a few lines, 3 are arguable and 3 wrong (SLE.2 p2, a table of signs and their meaning read as two
/// columns, with both engines; EN p16, a Greek index whose left lines the OCR lost).
public enum TextLayerReadingOrder {

    // MARK: - Parameters

    /// Lengths are in line heights (the median height of the page's boxes) unless a line says otherwise.
    enum Parameter {
        /// A box may reach this far over a gutter and still stand on one side of it.
        static let sideTolerance = 0.5
        /// The steepest gutter tried (horizontal over vertical) is `slopeSteps` times `slopeStep`.
        static let slopeStep = 0.01
        static let slopeSteps = 10
        /// Rows needed on each side of a gutter, within the height that both sides share.
        static let minimumRows = 4
        /// Least width of a column of text (80th percentile of its rows).
        static let minimumColumnWidth = 6.0
        /// Least width of the narrower column as a share of the wider.
        static let minimumWidthRatio = 0.35
        /// Share of a column's rows that must start within `alignmentTolerance` of one another.
        static let alignedShare = 0.4
        static let alignmentTolerance = 1.0
        /// Rows on both sides together that make a gutter by themselves; a shorter one must continue an accepted one.
        static let strongGutterRows = 14
        /// What such a continuation needs: this share of aligned rows, and this distance at most from the accepted gutter.
        static let continuationAlignedShare = 0.6
        static let continuationTolerance = 1.5
        /// A line read across the gutter: at most this many such rows together ...
        static let mergedRows = 3
        /// ... that fill this share of the one column and that share of the other ...
        static let mergedFill = 0.8
        static let mergedFillOther = 0.3
        /// ... where, of this many nearest lines of each column above and below, so many start this close to the column's edge.
        static let mergedNeighbours = 3
        static let mergedAlignedNeighbours = 2
        static let mergedEdgeTolerance = 2.0
        /// Below this share of boxes with words the page is one of figures (an index of passages), and all boxes count.
        static let figurePageShare = 0.4
        /// Rows on each side and width ratio asked of the columns of such a page.
        static let figurePageRows = 20
        static let figurePageWidthRatio = 0.7
        /// A box over the gutter by at most this much, and by this many times less than on its own side, belongs to its side.
        static let overhang = 2.5
        static let overhangRatio = 3.0
        /// A row at the head or foot stands apart when the rest is this many line pitches away; the second and third row need more.
        static let headGap = 1.3
        static let headGapFurtherRows = 4.0
        static let headRows = 3
        /// Line pitches above and below a possible side note in which the edges of the column are measured.
        static let noteWindow = 4.0
        /// Share of the column's width (80th percentile) from which a box is a line of the column.
        static let bodyLineShare = 0.5
        /// Lines of the column needed in the window, and the share of them that must be aligned.
        static let noteBodyLines = 3
        static let noteAlignedShare = 0.5
        /// A side note may reach this far over the column's edge.
        static let noteEdgeTolerance = 0.3
        /// Share of figures that makes a box a label, and share of labels that makes a column of labels.
        static let labelShare = 0.6
        /// Line pitches above a line that starts a block. Must stay above 1, or every line starts a block.
        static let blockGap = 1.3
        /// A label within this many heights of a side note, and in line with it, goes with the note.
        static let noteJoin = 1.6
        /// A box this many times taller than wide, with at least so many characters, is a stamp set upright.
        static let uprightRatio = 1.5
        static let uprightCharacters = 4
        /// Boxes that share more than this part of the lower one's height stand on one row.
        static let rowOverlap = 0.5
        /// A box across the gutter takes the boxes on its row along, unless it is taller than this: an ornament or a
        /// picture stands beside many lines, and they belong to the columns.
        static let tallestCrossingLine = 3.0
        /// Parts within parts; the deepest stored page needs far fewer.
        static let deepestPart = 64
    }

    // MARK: - Entry points

    /// The observations of a page in reading order.
    /// - Parameters:
    ///   - observations: The lines as the OCR engine lists them. A box is relative to the page (0 to 1) or in page units,
    ///     from the top left; which of the two is told as the PDF writer tells it.
    ///   - pageWidth: Width of the page in points.
    ///   - pageHeight: Height of the page in points.
    public static func ordered(
        _ observations: [RecognizedTextObservation],
        pageWidth: Double,
        pageHeight: Double
    ) -> [RecognizedTextObservation] {
        permutation(of: observations, pageWidth: pageWidth, pageHeight: pageHeight).map { observations[$0] }
    }

    /// The same as indices into `observations`: every index once.
    static func permutation(
        of observations: [RecognizedTextObservation],
        pageWidth: Double,
        pageHeight: Double
    ) -> [Int] {
        let boxes = observations.enumerated().map { index, observation in
            Box(index: index, observation: observation, pageWidth: pageWidth, pageHeight: pageHeight)
        }
        let isMeasurable = boxes.allSatisfy { $0.x0.isFinite && $0.x1.isFinite && $0.y0.isFinite && $0.y1.isFinite }
        let flat = boxes.filter { !$0.isUpright }
        guard isMeasurable, flat.count >= 4 else { return Array(observations.indices) }
        let lineHeight = percentile(flat.map(\.height), 0.5)
        guard lineHeight > 0 else { return Array(observations.indices) }

        var page = Page(lineHeight: lineHeight, pitch: linePitch(flat) ?? 1.2 * lineHeight)
        let head = page.outerRows(of: flat, sign: 1)
        let belowHead = flat.without(head)
        let foot = page.outerRows(of: belowHead, sign: -1)
        page.solve(belowHead.without(foot), slope: 0, freeLeft: true, freeRight: true, allowsFigures: true)

        var notes = boxes.filter(\.isUpright)
        var main: [[Box]] = []
        for leaf in page.leaves where !leaf.boxes.isEmpty {
            let moved = page.sideNotes(of: leaf)
            notes += moved
            main.append(leaf.boxes.without(moved))
        }
        if page.gutters.isEmpty {
            return (boxes.without(notes) + notes).map(\.index)
        }
        let columns = main.flatMap { rows($0).flatMap { $0.sortedStably { $0.x0 } } }
        return (head + columns + foot + notes).map(\.index)
    }

    // MARK: - Boxes

    struct Box {
        let index: Int
        let x0, y0, x1, y1: Double
        /// Mostly figures: a page, line or Bekker number, a siglum.
        let isLabel: Bool
        /// Set upright in the margin (a library's or a publisher's stamp).
        let isUpright: Bool

        var centerX: Double { (x0 + x1) / 2 }
        var centerY: Double { (y0 + y1) / 2 }
        var width: Double { x1 - x0 }
        var height: Double { y1 - y0 }

        init(index: Int, observation: RecognizedTextObservation, pageWidth: Double, pageHeight: Double) {
            let box = observation.boundingBox
            let isRelative = box.maxX <= 1.001 && box.maxY <= 1.001
            let scaleX = isRelative ? pageWidth : 1
            let scaleY = isRelative ? pageHeight : 1
            self.index = index
            x0 = box.minX * scaleX
            y0 = box.minY * scaleY
            x1 = box.maxX * scaleX
            y1 = box.maxY * scaleY
            isLabel = figureShare(observation.text) > Parameter.labelShare
            isUpright = y1 - y0 > Parameter.uprightRatio * (x1 - x0)
                && observation.text.unicodeScalars.count >= Parameter.uprightCharacters
        }

        func sharesRow(with other: Box) -> Bool {
            min(y1, other.y1) - max(y0, other.y0) > Parameter.rowOverlap * min(height, other.height)
        }
    }

    /// Share of a text's letters and digits that belong to numbers: arabic figures (with up to two letters: "12a"),
    /// roman numerals, and the column letters a and b of Bekker's Aristotle. A text without either is a label.
    static func figureShare(_ text: String) -> Double {
        var figures = 0
        var all = 0
        var token: [Unicode.Scalar] = []
        func close() {
            guard !token.isEmpty else { return }
            all += token.count
            let digits = token.count { $0.properties.numericType == .decimal || $0.properties.numericType == .digit }
            let lower = token.map(\.properties.lowercaseMapping).joined()
            if digits > 0 {
                figures += token.count - digits <= 2 ? token.count : digits
            } else if isRomanNumeral(lower), !(token.count == 1 && "LCDM".unicodeScalars.contains(token[0])) {
                figures += token.count
            } else if lower == "a" || lower == "b" {
                figures += 1
            }
            token.removeAll(keepingCapacity: true)
        }
        for scalar in text.unicodeScalars {
            if isLetterOrNumber(scalar) { token.append(scalar) } else { close() }
        }
        close()
        return all > 0 ? Double(figures) / Double(all) : 1
    }

    private static func isLetterOrNumber(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: scalar.properties.numericType != nil
        }
    }

    /// Whether a lowercase word is a well-formed roman numeral: m*(cm|cd|d?c{0,3})(xc|xl|l?x{0,3})(ix|iv|v?i{0,3}).
    static func isRomanNumeral(_ word: String) -> Bool {
        var rest = Substring(word)
        guard !rest.isEmpty else { return false }
        while rest.first == "m" { rest.removeFirst() }
        for (one, five, ten) in [("c", "d", "m"), ("x", "l", "c"), ("i", "v", "x")] as [(Character, Character, Character)] {
            if rest.hasPrefix(String([one, ten])) || rest.hasPrefix(String([one, five])) {
                rest.removeFirst(2)
                continue
            }
            if rest.first == five { rest.removeFirst() }
            var count = 0
            while count < 3, rest.first == one { rest.removeFirst(); count += 1 }
        }
        return rest.isEmpty
    }

    // MARK: - Measures

    /// The value at the nearest rank; `values` must not be empty.
    static func percentile(_ values: [Double], _ share: Double) -> Double {
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, max(0, Int(share * Double(sorted.count - 1) + 0.5)))]
    }

    /// The boxes as rows from top to bottom. A row keeps the height of its first box.
    static func rows(_ boxes: [Box]) -> [[Box]] {
        var out: [[Box]] = []
        for box in boxes.sortedStably(by: { $0.centerY }) {
            if let row = out.indices.suffix(3).last(where: { box.sharesRow(with: out[$0][0]) }) {
                out[row].append(box)
            } else {
                out.append([box])
            }
        }
        return out
    }

    /// The usual distance from a line to the next one below it.
    static func linePitch(_ boxes: [Box]) -> Double? {
        let distances = boxes.compactMap { box -> Double? in
            boxes.lazy.filter { other in
                other.centerY - box.centerY > 0.5 * box.height
                    && min(box.x1, other.x1) - max(box.x0, other.x0) > 0.5 * min(box.width, other.width)
            }.map { $0.centerY - box.centerY }.min()
        }
        return distances.isEmpty ? nil : percentile(distances, 0.5)
    }

    // MARK: - The page

    /// A part of the page that is read from top to bottom, and the sides on which it has a margin and not a gutter.
    struct Leaf {
        let boxes: [Box]
        let slope: Double
        let freeLeft: Bool
        let freeRight: Bool
    }

    /// A gutter: its x at the height `middleY`, and its slope.
    struct GutterLine {
        let x: Double
        let slope: Double
        let middleY: Double

        func x(at y: Double) -> Double { x + slope * (y - middleY) }
    }

    /// A gutter with the height over which it holds.
    struct Gutter {
        let score: Double
        let clearWidth: Double
        let line: GutterLine
        /// The boxes across the page that end the columns above and below.
        let above: Box?
        let below: Box?
        /// Lines read across the gutter; they are kept in the left column.
        let merged: Set<Int>
        let isOfFigures: Bool
    }

    /// A box seen from a possible gutter (sheared by its slope): side -1 left, 1 right, 0 across.
    private struct Placed {
        let box: Box
        let left: Double
        let right: Double
        let side: Int
        let isClean: Bool
    }

    struct Page {
        let lineHeight: Double
        let pitch: Double
        private(set) var gutters: [GutterLine] = []
        /// The parts of the page in reading order.
        private(set) var leaves: [Leaf] = []

        init(lineHeight: Double, pitch: Double) {
            self.lineHeight = lineHeight
            self.pitch = pitch
        }

        /// The rows at the top (`sign` 1) or the bottom (-1) that stand apart from the rest.
        func outerRows(of boxes: [Box], sign: Double) -> [Box] {
            var left = boxes
            var taken: [[Box]] = []
            var accepted: [[Box]] = []
            for turn in 0..<Parameter.headRows {
                guard left.count >= 4, let outermost = left.min(by: { sign * $0.centerY < sign * $1.centerY }) else { break }
                let row = left.filter { $0.index == outermost.index || $0.sharesRow(with: outermost) }
                left = left.without(row)
                guard let nearest = left.map({ sign * $0.centerY }).min(),
                      let edge = row.map({ sign * $0.centerY }).max() else { break }
                if sign > 0 { taken.append(row) } else { taken.insert(row, at: 0) }
                let gap = nearest - edge
                if gap >= Parameter.headGapFurtherRows * pitch || (turn == 0 && gap >= Parameter.headGap * pitch) {
                    accepted = taken
                }
            }
            return accepted.flatMap { $0.sorted { $0.index < $1.index } }
        }

        /// Splits the boxes at the best gutter and goes on in each part; a part without one is a leaf.
        ///
        /// It always ends: a part is searched again only if it holds fewer boxes than the whole, and only so deep.
        mutating func solve(_ boxes: [Box], slope: Double, freeLeft: Bool, freeRight: Bool, allowsFigures: Bool, depth: Int = 0) {
            guard depth < Parameter.deepestPart, let gutter = bestGutter(in: boxes, allowsFigures: allowsFigures) else {
                leaves.append(Leaf(boxes: boxes, slope: slope, freeLeft: freeLeft, freeRight: freeRight))
                return
            }
            func solvePart(_ part: [Box], slope: Double, freeLeft: Bool, freeRight: Bool, allowsFigures: Bool) {
                guard !part.isEmpty else { return }
                if part.count < boxes.count {
                    solve(part, slope: slope, freeLeft: freeLeft, freeRight: freeRight, allowsFigures: allowsFigures, depth: depth + 1)
                } else {
                    leaves.append(Leaf(boxes: part, slope: slope, freeLeft: freeLeft, freeRight: freeRight))
                }
            }
            let goesWith = { [lineHeight] (box: Box, end: Box) in
                box.index == end.index || end.height <= Parameter.tallestCrossingLine * lineHeight && box.sharesRow(with: end)
            }
            let line = gutter.line
            var above: [Box] = [], below: [Box] = [], middle: [Box] = []
            for box in boxes {
                if let end = gutter.above, box.centerY <= end.centerY || goesWith(box, end) {
                    above.append(box)
                } else if let end = gutter.below, box.centerY >= end.centerY || goesWith(box, end) {
                    below.append(box)
                } else {
                    middle.append(box)
                }
            }
            gutters.append(line)

            // A folio under or over the gutter goes after or before both columns.
            var top: [Box] = [], bottom: [Box] = []
            for box in middle where box.isLabel {
                let shift = line.slope * (box.centerY - line.middleY)
                guard min(line.x - (box.x0 - shift), box.x1 - shift - line.x) > Parameter.sideTolerance * lineHeight else { continue }
                if middle.allSatisfy({ box.centerY >= $0.centerY || $0.isLabel }) {
                    bottom.append(box)
                } else if middle.allSatisfy({ box.centerY <= $0.centerY || $0.isLabel }) {
                    top.append(box)
                }
            }
            middle = middle.without(top).without(bottom)
            let isLeft = { (box: Box) in
                box.centerX - line.slope * (box.centerY - line.middleY) < line.x || gutter.merged.contains(box.index)
            }

            solvePart(above, slope: slope, freeLeft: freeLeft, freeRight: freeRight, allowsFigures: allowsFigures)
            if !top.isEmpty { leaves.append(Leaf(boxes: top, slope: 0, freeLeft: false, freeRight: false)) }
            solvePart(middle.filter(isLeft), slope: line.slope, freeLeft: freeLeft, freeRight: false, allowsFigures: !gutter.isOfFigures)
            solvePart(middle.filter { !isLeft($0) }, slope: line.slope, freeLeft: false, freeRight: freeRight, allowsFigures: !gutter.isOfFigures)
            if !bottom.isEmpty { leaves.append(Leaf(boxes: bottom, slope: 0, freeLeft: false, freeRight: false)) }
            solvePart(below, slope: slope, freeLeft: freeLeft, freeRight: freeRight, allowsFigures: allowsFigures)
        }

        // MARK: Gutter

        /// What the columns of a page must show; a page of figures is held to more.
        private struct Demand {
            var rows = Parameter.minimumRows
            var widthRatio = Parameter.minimumWidthRatio
            var alignedShare = Parameter.alignedShare
            var isOfFigures = false
        }

        private func bestGutter(in boxes: [Box], allowsFigures: Bool) -> Gutter? {
            var text = boxes.filter { !$0.isLabel }
            var demand = Demand()
            if Double(text.count) < Parameter.figurePageShare * Double(boxes.count) {
                guard allowsFigures else { return nil }
                text = boxes
                demand = Demand(
                    rows: Parameter.figurePageRows, widthRatio: Parameter.figurePageWidthRatio,
                    alignedShare: Parameter.continuationAlignedShare, isOfFigures: true
                )
            }
            guard text.count >= 2 * demand.rows else { return nil }
            text = text.sortedStably { $0.centerY }
            let middleY = (text[0].centerY + text[text.count - 1].centerY) / 2
            var best: Gutter?
            // The upright gutter first, then the slanted ones by their slope: the first of equals is kept.
            for step in [0] + (1...Parameter.slopeSteps).flatMap({ [-$0, $0] }) {
                let slope = Double(step) * Parameter.slopeStep
                let edges = text.map { box in
                    let shift = slope * (box.centerY - middleY)
                    return (left: box.x0 - shift, right: box.x1 - shift)
                }
                var previous = -Double.infinity
                for x in edges.map({ $0.right + 0.01 * lineHeight }).sorted() where x != previous {
                    previous = x
                    let placed = zip(text, edges).map { place($0, left: $1.left, right: $1.right, gutter: x) }
                    let cleanLeft = placed.count { $0.isClean && $0.side < 0 }
                    let cleanRight = placed.count { $0.isClean && $0.side > 0 }
                    guard min(cleanLeft, cleanRight) >= demand.rows else { continue }
                    if let best, Double(cleanLeft + cleanRight) * (1 - abs(slope)) < best.score - 1e-9 { continue }
                    let merged = mergedLines(in: placed, gutter: x)
                    // The other boxes across the gutter cut the page into bands.
                    var above: Box?
                    var band: [Placed] = []
                    for item in placed {
                        if item.side != 0 || merged.contains(item.box.index) {
                            band.append(item)
                        } else {
                            improve(&best, band: band, gutter: x, slope: slope, middleY: middleY, above: above, below: item.box, merged: merged, demand: demand)
                            band.removeAll(keepingCapacity: true)
                            above = item.box
                        }
                    }
                    improve(&best, band: band, gutter: x, slope: slope, middleY: middleY, above: above, below: nil, merged: merged, demand: demand)
                }
            }
            return best
        }

        private func place(_ box: Box, left: Double, right: Double, gutter: Double) -> Placed {
            let center = (left + right) / 2
            let reachLeft = gutter - left, reachRight = right - gutter
            let tolerance = Parameter.sideTolerance * lineHeight
            var side = 0
            if reachRight <= tolerance, center < gutter { side = -1 } else if reachLeft <= tolerance, center > gutter { side = 1 }
            let isClean = side != 0
            if !isClean, min(reachLeft, reachRight) <= Parameter.overhang * lineHeight,
               max(reachLeft, reachRight) >= Parameter.overhangRatio * min(reachLeft, reachRight) {
                side = reachLeft > reachRight ? -1 : 1
            }
            return Placed(box: box, left: left, right: right, side: side, isClean: isClean)
        }

        /// The boxes across the gutter that the OCR read as one line out of a line of each column.
        private func mergedLines(in placed: [Placed], gutter: Double) -> Set<Int> {
            guard placed.contains(where: { $0.side == 0 }) else { return [] }
            let leftColumn = placed.filter { $0.side < 0 }, rightColumn = placed.filter { $0.side > 0 }
            let leftEdge = percentile(leftColumn.map(\.left), 0.2)
            let rightEdge = percentile(rightColumn.map(\.right), 0.8)
            let rightColumnStart = percentile(rightColumn.map(\.left), 0.2)
            var merged: Set<Int> = []
            var start = 0
            while start < placed.count {
                guard placed[start].side == 0 else { start += 1; continue }
                let end = placed[start...].firstIndex { $0.side != 0 } ?? placed.count
                let group = placed[start..<end]
                let fills = group.allSatisfy { item in
                    let left = (gutter - item.left) / max(1, gutter - leftEdge)
                    let right = (item.right - gutter) / max(1, rightEdge - gutter)
                    return max(left, right) >= Parameter.mergedFill && min(left, right) >= Parameter.mergedFillOther
                }
                let isBetweenColumns = [(-1, leftEdge), (1, rightColumnStart)].allSatisfy { side, edge in
                    let before = placed[..<start].reversed().lazy.filter { $0.side == side }.prefix(Parameter.mergedNeighbours)
                    let after = placed[end...].lazy.filter { $0.side == side }.prefix(Parameter.mergedNeighbours)
                    let isAligned = { (item: Placed) in abs(item.left - edge) <= Parameter.mergedEdgeTolerance * lineHeight }
                    return before.count(where: isAligned) >= Parameter.mergedAlignedNeighbours
                        && after.count(where: isAligned) >= Parameter.mergedAlignedNeighbours
                }
                if fills, isBetweenColumns, rows(group.map(\.box)).count <= Parameter.mergedRows {
                    merged.formUnion(group.map(\.box.index))
                }
                start = end
            }
            return merged
        }

        /// Keeps the gutter over one band if it divides columns and is better than the best so far.
        private func improve(
            _ best: inout Gutter?, band: [Placed], gutter: Double, slope: Double, middleY: Double,
            above: Box?, below: Box?, merged: Set<Int>, demand: Demand
        ) {
            let leftSide = band.filter { $0.side < 0 }, rightSide = band.filter { $0.side > 0 }
            guard min(leftSide.count, rightSide.count) >= demand.rows,
                  let leftTop = leftSide.map(\.box.y0).min(), let rightTop = rightSide.map(\.box.y0).min(),
                  let leftFoot = leftSide.map(\.box.y1).max(), let rightFoot = rightSide.map(\.box.y1).max() else { return }
            // The height that both sides share.
            let top = max(leftTop, rightTop), foot = min(leftFoot, rightFoot)
            let isShared = { (item: Placed) in top <= item.box.centerY && item.box.centerY <= foot }
            let left = leftSide.filter(isShared).map(\.box), right = rightSide.filter(isShared).map(\.box)
            guard min(left.count, right.count) >= demand.rows else { return }

            let clean = leftSide.count { $0.isClean && isShared($0) } + rightSide.count { $0.isClean && isShared($0) }
            let score = Double(clean) * (1 - abs(slope))
            let rightStart = rightSide.lazy.filter(\.isClean).map(\.left).min() ?? gutter
            let leftEnd = leftSide.lazy.filter(\.isClean).map(\.right).max() ?? gutter
            let clearWidth = rightStart - leftEnd
            if let best, (score, clearWidth) <= (best.score, best.clearWidth) { return }

            let leftRows = rows(left), rightRows = rows(right)
            guard min(leftRows.count, rightRows.count) >= demand.rows else { return }
            let leftWidth = percentile(leftRows.map(Self.rowWidth), 0.8), rightWidth = percentile(rightRows.map(Self.rowWidth), 0.8)
            guard min(leftWidth, rightWidth) >= Parameter.minimumColumnWidth * lineHeight,
                  min(leftWidth, rightWidth) >= demand.widthRatio * max(leftWidth, rightWidth) else { return }
            let leftAligned = alignedRows(leftRows, slope: slope), rightAligned = alignedRows(rightRows, slope: slope)
            guard Double(leftAligned) >= demand.alignedShare * Double(leftRows.count),
                  Double(rightAligned) >= demand.alignedShare * Double(rightRows.count) else { return }

            let line = GutterLine(x: (rightStart + leftEnd) / 2, slope: slope, middleY: middleY)
            if leftRows.count + rightRows.count < Parameter.strongGutterRows {
                let share = min(Double(leftAligned) / Double(leftRows.count), Double(rightAligned) / Double(rightRows.count))
                let y = (top + foot) / 2
                guard share >= Parameter.continuationAlignedShare,
                      gutters.contains(where: { abs(line.x(at: y) - $0.x - $0.slope * (y - $0.middleY)) <= Parameter.continuationTolerance * lineHeight })
                else { return }
            }
            if leftWidth < rightWidth, isLabelColumn(leftRows.map { $0[0] }, beside: right) { return }
            best = Gutter(
                score: score, clearWidth: clearWidth, line: line, above: above, below: below,
                merged: merged.intersection(band.map(\.box.index)), isOfFigures: demand.isOfFigures
            )
        }

        private static func rowWidth(_ row: [Box]) -> Double {
            (row.map(\.x1).max() ?? 0) - (row.map(\.x0).min() ?? 0)
        }

        /// The largest number of rows that start within the tolerance of one another, along the slope.
        private func alignedRows(_ rows: [[Box]], slope: Double) -> Int {
            let starts = rows.compactMap { row in row.map { $0.x0 - slope * $0.centerY }.min() }.sorted()
            var first = 0, most = 0
            for last in starts.indices {
                while starts[last] - starts[first] > Parameter.alignmentTolerance * lineHeight { first += 1 }
                most = max(most, last - first + 1)
            }
            return most
        }

        /// Whether most entries stand beside the first line of a block of the column, as the chapter numbers of a table
        /// of contents do beside the titles.
        private func isLabelColumn(_ entries: [Box], beside column: [Box]) -> Bool {
            let lines = column.sortedStably { $0.centerY }
            let gaps = zip(lines, lines.dropFirst()).map { $1.centerY - $0.centerY }.filter { $0 > 0.5 * lineHeight }
            let tight = gaps.isEmpty ? pitch : min(percentile(gaps, 0.25), 1.5 * lineHeight)
            let labels = entries.count { entry in
                guard let first = lines.first(where: { $0.sharesRow(with: entry) }) else { return false }
                guard let previous = lines.last(where: { $0.centerY < first.centerY - 0.5 * lineHeight }) else { return true }
                return first.centerY - previous.centerY >= Parameter.blockGap * tight
            }
            return Double(labels) >= Parameter.labelShare * Double(entries.count)
        }

        // MARK: Side notes

        /// The side notes of one part of the page, in the engine's order.
        func sideNotes(of leaf: Leaf) -> [Box] {
            let boxes = leaf.boxes, slope = leaf.slope
            let width = percentile(boxes.map(\.width), 0.8)
            let body = boxes.filter { $0.width >= Parameter.bodyLineShare * width && !$0.isLabel }
            var atLeft: [Box] = [], atRight: [Box] = []
            for box in boxes {
                let near = body.filter { $0.index != box.index && abs($0.centerY - box.centerY) <= Parameter.noteWindow * pitch }
                guard near.count >= Parameter.noteBodyLines,
                      Double(alignedRows(near.map { [$0] }, slope: slope)) >= Parameter.noteAlignedShare * Double(near.count) else { continue }
                let left = percentile(near.map { $0.x0 - slope * ($0.centerY - box.centerY) }, 0.2)
                let right = percentile(near.map { $0.x1 - slope * ($0.centerY - box.centerY) }, 0.8)
                if box.x1 <= left + Parameter.noteEdgeTolerance * lineHeight {
                    atLeft.append(box)
                } else if box.x0 >= right - Parameter.noteEdgeTolerance * lineHeight {
                    atRight.append(box)
                }
            }
            var moved: Set<Int> = []
            for (candidates, isFree, isLeft) in [(atLeft, leaf.freeLeft, true), (atRight, leaf.freeRight, false)] {
                guard !candidates.isEmpty, isFree,
                      Double(candidates.count(where: \.isLabel)) < Parameter.labelShare * Double(candidates.count) else { continue }
                let words = candidates.filter { !$0.isLabel }
                if isLeft, isLabelColumn(words, beside: boxes.without(candidates)) { continue }
                moved.formUnion(words.map(\.index))
                // The figures of a note ("q. 64") go with it.
                var pending = words
                while let note = pending.popLast() {
                    for box in candidates where !moved.contains(box.index)
                        && min(box.x1, note.x1) > max(box.x0, note.x0)
                        && abs(box.centerY - note.centerY) <= Parameter.noteJoin * max(box.height, note.height) {
                        moved.insert(box.index)
                        pending.append(box)
                    }
                }
            }
            return boxes.filter { moved.contains($0.index) }.sorted { $0.index < $1.index }
        }
    }
}

private extension Array {
    /// Sorted by a key; equal keys keep their order.
    func sortedStably(by key: (Element) -> Double) -> [Element] {
        enumerated()
            .map { (offset: $0.offset, key: key($0.element), element: $0.element) }
            .sorted { $0.key != $1.key ? $0.key < $1.key : $0.offset < $1.offset }
            .map(\.element)
    }
}

private extension Array where Element == TextLayerReadingOrder.Box {
    func without(_ others: [TextLayerReadingOrder.Box]) -> [TextLayerReadingOrder.Box] {
        guard !others.isEmpty else { return self }
        let indices = Set(others.map(\.index))
        return filter { !indices.contains($0.index) }
    }
}

import Foundation
import ScanTailorContracts
import ScanTailorCore

/// A light mark that recurs at the same place of the scans at the head or the foot (a library's or a scanner's
/// watermark), left out of the book.
public struct LeftOutMark: Sendable, Equatable, Codable {
    /// The end of the page a mark stands at.
    public enum Edge: String, Sendable, Codable { case head, foot }
    public var edge: Edge
    /// Width and height of the mark in pixels at the processing resolution.
    public var size: Size2I
    /// How dark the mark is as a rule: its darkest grey as a share of the paper's (0 black, 1 paper).
    public var darkness: Double
    /// The scans (1-based, of the source PDF) that carry it.
    public var scans: [Int]

    public init(edge: Edge, size: Size2I, darkness: Double, scans: [Int]) {
        self.edge = edge
        self.size = size
        self.darkness = darkness
        self.scans = scans
    }
}

/// The book-level model of the light marks that recur at one place of the scans, and their removal.
///
/// Recurrence alone would take running heads and feet; what makes the rule safe is the grey. A mark is learned only when
/// it is light in the scan by itself, and clearly lighter than the book's print. On each scan it is then looked for at
/// its place, and only ink no darker than the mark itself is there goes: a pen stroke across it, or a line of print
/// that reaches into it, stays.
enum RecurringLightMarks {
    // Lengths are in pixels at 600 dpi.
    static let minimumWidth = 300.0
    static let heights = 30.0...250.0
    /// A mark lies wholly in this share of the page's height at the head or the foot.
    static let bandShare = 0.1
    static let widthTolerance = 6.0
    static let heightTolerance = 12.0
    static let placeTolerance = 15.0
    /// The darkest pixel of a mark's pieces, as a share of the paper (their median).
    static let lightestInk = 0.40
    /// A mark is lighter than the book's print by at least this much of the paper's grey: in a book printed or scanned
    /// pale, a running head can pass the gate above.
    static let lighterThanPrint = 0.20
    /// Ink darker than the mark at its place by more than this is not the mark's.
    static let darkerThanMark = 0.08
    /// How far from its predicted place a mark is looked for.
    static let search = 24.0

    /// One page as the model reads it.
    struct Page: Sendable {
        /// The half of the scan it is.
        var side: PageSide
        var size: Size2I
        var skewDegrees: Double
        /// The boxes of its clusters, kept or not (specks left out).
        var clusters: [Rect2I]
        var cleaned: BinaryBitmap
        var grey: EdgeInkGrey

        /// Where a point of the deskewed page lies on the scan.
        func onScan(_ x: Double, _ y: Double) -> Point2D { turned(x, y, by: skewDegrees) }
        /// Where a point of the scan lies on the deskewed page.
        func onPage(_ x: Double, _ y: Double) -> Point2D { turned(x, y, by: -skewDegrees) }

        private func turned(_ x: Double, _ y: Double, by degrees: Double) -> Point2D {
            let a = degrees * .pi / 180, cx = Double(size.width) / 2, cy = Double(size.height) / 2
            return Point2D(x: cx + (x - cx) * cos(a) - (y - cy) * sin(a), y: cy + (x - cx) * sin(a) + (y - cy) * cos(a))
        }
    }

    /// What the horizontal place of a mark is measured from: scans of one book differ in width, and a mark keeps its
    /// distance from a side, from the middle, or its share of the width.
    enum Across: CaseIterable, Sendable {
        case left, right, middle, share

        func measure(_ x: Double, width: Int, typical: Double) -> Double {
            switch self {
            case .left: x
            case .right: Double(width) - x
            case .middle: x - Double(width) / 2
            case .share: x / Double(max(1, width)) * typical
            }
        }

        func place(_ value: Double, width: Int, typical: Double) -> Double {
            switch self {
            case .left: value
            case .right: Double(width) - value
            case .middle: value + Double(width) / 2
            case .share: value / max(1, typical) * Double(width)
            }
        }
    }

    /// A learned mark.
    struct Mark: Sendable {
        var edge: LeftOutMark.Edge
        var side: PageSide
        var across: Across
        /// Its centre: across as ``across`` measures it, and down from the head (or up from the foot).
        var x: Double
        var y: Double
        var typicalWidth: Double
        var size: Size2I
        var darkness: Double
        /// The mark's levels (``EdgeInkGrey``) in blocks, upright on the scan, with `reach` blocks of room on each side:
        /// the median of the pages that taught it.
        var block: Int
        var columns: Int
        var rows: Int
        var levels: [UInt8]

        /// The mark's centre on the scan of a page.
        func centre(on page: Page) -> Point2D {
            Point2D(
                x: across.place(x, width: page.size.width, typical: typicalWidth),
                y: edge == .head ? y : Double(page.size.height) - y)
        }
    }

    /// Room around a mark in the model, in blocks: ink of the page this near the mark's own can be the mark's.
    static let reach = 3

    private struct Candidate {
        var page: Int
        var box: Rect2I
        var edge: LeftOutMark.Edge
        var centre: Point2D
        var down: Double
    }

    /// Learns the book's light marks.
    static func learn(from pages: [Page], dpi: Int) -> [Mark] {
        let scale = Double(max(72, dpi)) / 600
        let prints = pages.compactMap(\.grey.typicalInk).sorted()
        guard !prints.isEmpty else { return [] }
        let print = prints[prints.count / 2]
        let gate = max(EdgeInkGrey.level(lightestInk), print + EdgeInkGrey.level(lighterThanPrint))
        var marks: [Mark] = []
        for side in [PageSide.single, .leftVerso, .rightRecto] {
            let members = pages.indices.filter { pages[$0].side == side }
            let needed = max(3, Int((0.25 * Double(members.count)).rounded(.up)))
            guard members.count >= needed else { continue }
            let widths = members.map { pages[$0].size.width }.sorted()
            let typical = Double(widths[widths.count / 2])
            var candidates: [Candidate] = []
            for k in members {
                let page = pages[k], height = Double(page.size.height)
                for box in page.clusters where Double(box.width) >= minimumWidth * scale
                    && heights.contains(Double(box.height) / scale) {
                    let atHead = Double(box.maxY) < bandShare * height
                    guard atHead || Double(box.minY) > (1 - bandShare) * height else { continue }
                    let c = page.onScan(Double(box.minX + box.maxX) / 2, Double(box.minY + box.maxY) / 2)
                    candidates.append(Candidate(page: k, box: box, edge: atHead ? .head : .foot, centre: c, down: atHead ? c.y : height - c.y))
                }
            }
            /// The candidates at the place of `seed`, one a page, measured across from `across`.
            func alike(_ seed: Candidate, _ across: Across) -> [Candidate] {
                let x = across.measure(seed.centre.x, width: pages[seed.page].size.width, typical: typical)
                var found: [Int: (candidate: Candidate, away: Double)] = [:]
                for c in candidates where c.edge == seed.edge
                    && abs(Double(c.box.width - seed.box.width)) <= widthTolerance * scale
                    && abs(Double(c.box.height - seed.box.height)) <= heightTolerance * scale
                    && abs(c.down - seed.down) <= placeTolerance * scale {
                    let away = abs(across.measure(c.centre.x, width: pages[c.page].size.width, typical: typical) - x)
                    if away <= placeTolerance * scale, away < found[c.page]?.away ?? .infinity { found[c.page] = (c, away) }
                }
                return found.values.map(\.candidate).sorted { $0.page < $1.page }
            }
            // The place that most pages share first; its candidates are then taken.
            while !candidates.isEmpty {
                var best: (group: [Candidate], across: Across, spread: Double)? = nil
                for seed in candidates {
                    for across in Across.allCases {
                        let group = alike(seed, across)
                        guard group.count >= needed, group.count >= best?.group.count ?? 0 else { continue }
                        let xs = group.map { across.measure($0.centre.x, width: pages[$0.page].size.width, typical: typical) }
                        let spread = xs.max()! - xs.min()!
                        if group.count > best?.group.count ?? 0 || spread < best!.spread { best = (group, across, spread) }
                    }
                }
                guard let best else { break }
                candidates.removeAll { c in best.group.contains { $0.page == c.page && $0.box == c.box } }
                let darkness = median(best.group.map { Self.darkness(of: $0.box, on: pages[$0.page], scale: scale) })
                guard darkness >= gate else { continue }
                let xs = best.group.map { best.across.measure($0.centre.x, width: pages[$0.page].size.width, typical: typical) }.sorted()
                let size = Size2I(width: median(best.group.map(\.box.width)), height: median(best.group.map(\.box.height)))
                let block = pages[best.group[0].page].grey.block
                let columns = (size.width + block - 1) / block + 2 * reach, rows = (size.height + block - 1) / block + 2 * reach
                var levels = [UInt8](repeating: EdgeInkGrey.noInk, count: columns * rows)
                for row in 0..<rows {
                    for column in 0..<columns {
                        levels[row * columns + column] = median(best.group.map { c in
                            sample(pages[c.page], centre: c.centre, column: column, row: row, columns: columns, rows: rows, block: block)
                        })
                    }
                }
                marks.append(Mark(
                    edge: best.group[0].edge, side: side, across: best.across,
                    x: xs[xs.count / 2], y: median(best.group.map(\.down)), typicalWidth: typical, size: size,
                    darkness: Double(darkness) / 254, block: block, columns: columns, rows: rows, levels: levels
                ))
            }
        }
        return marks
    }

    /// The level of `page` under a block of the model laid with its centre at `centre` on the scan.
    private static func sample(
        _ page: Page, centre: Point2D, column: Int, row: Int, columns: Int, rows: Int, block: Int
    ) -> UInt8 {
        let p = page.onPage(
            centre.x + (Double(column) + 0.5 - Double(columns) / 2) * Double(block),
            centre.y + (Double(row) + 0.5 - Double(rows) / 2) * Double(block))
        return page.grey.level(x: Int(p.x.rounded(.down)), y: Int(p.y.rounded(.down)))
    }

    /// How dark the pieces of ink in `box` are: the median over the pieces of the level of their darkest block.
    static func darkness(of box: Rect2I, on page: Page, scale: Double) -> Int {
        let least = max(1, Int((20 * scale * scale).rounded()))
        let pieces = ConnectedComponentAnalyzer.extractComponentsWithMasks(from: page.cleaned.cropped(to: box))
            .filter { $0.component.pixelCount >= least }
        guard !pieces.isEmpty else { return 0 }
        return median(pieces.map { piece in
            let origin = piece.component.boundingBox
            var darkest = Int(EdgeInkGrey.noInk)
            for y in 0..<piece.mask.height {
                for x in 0..<piece.mask.width where piece.mask[x, y] {
                    darkest = min(darkest, Int(page.grey.level(x: box.minX + origin.minX + x, y: box.minY + origin.minY + y)))
                }
            }
            return darkest == Int(EdgeInkGrey.noInk) ? 0 : darkest
        })
    }

    private static func median<T: Comparable>(_ values: [T]) -> T { values.sorted()[values.count / 2] }

    /// Where `mark` stands on `page` (its centre on the scan), or `nil` when it is not there: at least half of the
    /// mark's blocks must be on the page with the mark's grey, at the place where most of them are.
    static func find(_ mark: Mark, on page: Page, dpi: Int) -> Point2D? {
        guard page.side == mark.side, page.grey.block == mark.block else { return nil }
        let scale = Double(max(72, dpi)) / 600
        let centre = mark.centre(on: page)
        let inked = mark.levels.indices.filter { mark.levels[$0] != EdgeInkGrey.noInk }
        guard !inked.isEmpty else { return nil }
        let steps = Int((search * scale / Double(mark.block)).rounded())
        let near = EdgeInkGrey.level(0.15)
        var best: (hits: Int, away: Int, centre: Point2D)? = nil
        for dy in -steps...steps {
            for dx in -steps...steps {
                let c = Point2D(x: centre.x + Double(dx * mark.block), y: centre.y + Double(dy * mark.block))
                var hits = 0
                for k in inked {
                    let q = sample(page, centre: c, column: k % mark.columns, row: k / mark.columns, columns: mark.columns, rows: mark.rows, block: mark.block)
                    if q != EdgeInkGrey.noInk, abs(Int(q) - Int(mark.levels[k])) <= near { hits += 1 }
                }
                let away = dx * dx + dy * dy
                if hits > best?.hits ?? 0 || (hits == best?.hits && away < best!.away) { best = (hits, away, c) }
            }
        }
        guard let best, best.hits * 2 >= inked.count else { return nil }
        return best.centre
    }

    /// The box on the page of a mark whose centre on the scan is `centre`, with `room` pixels around it.
    static func box(of mark: Mark, at centre: Point2D, on page: Page, room: Int = 0) -> Rect2I {
        let w = Double(mark.size.width) / 2 + Double(room), h = Double(mark.size.height) / 2 + Double(room)
        let corners = [(-w, -h), (w, -h), (-w, h), (w, h)].map { page.onPage(centre.x + $0.0, centre.y + $0.1) }
        return Rect2I(
            minX: max(0, Int(corners.map(\.x).min()!.rounded(.down))), minY: max(0, Int(corners.map(\.y).min()!.rounded(.down))),
            maxX: min(page.size.width, Int(corners.map(\.x).max()!.rounded(.up))),
            maxY: min(page.size.height, Int(corners.map(\.y).max()!.rounded(.up))))
    }

    /// Whether the ink in `box` is one stroke of a pen: wider than tall, thin for its box, and met once by nearly every
    /// row and every column. No letter or figure is (an upright "1" or "l" is taller than wide, a dash fills its box,
    /// every other one is met twice somewhere); a printed rule is longer.
    static func isPenStroke(_ box: Rect2I, in cleaned: borrowing BinaryBitmap, dpi: Int) -> Bool {
        let inch = Double(max(72, dpi)), w = Double(box.width), h = Double(box.height)
        guard h >= 0.04 * inch, w >= 1.25 * h, w <= min(4 * h, 0.5 * inch) else { return false }
        let piece = cleaned.cropped(to: box)
        guard Double(piece.countBlackPixels()) < 0.5 * w * h else { return false }
        func metOnce(_ lines: Int, _ length: Int, _ ink: (Int, Int) -> Bool) -> Bool {
            let once = (0..<lines).filter { line in
                var runs = 0, before = false
                for k in 0..<length {
                    let black = ink(line, k)
                    if black && !before { runs += 1 }
                    before = black
                }
                return runs == 1
            }
            return Double(once.count) >= 0.85 * Double(lines)
        }
        return metOnce(piece.height, piece.width) { piece[$1, $0] } && metOnce(piece.width, piece.height) { piece[$0, $1] }
    }

    /// Erases `mark` at `centre` from `cleaned`: the ink within ``reach`` blocks of the mark's own ink that is light
    /// (``lightestInk``), or no darker than the mark is there. Darker ink stays, with the block of pixels around it that
    /// holds its soft edge.
    static func erase(_ mark: Mark, at centre: Point2D, on page: Page, from cleaned: inout BinaryBitmap) {
        // The darkest the mark is within `reach` blocks (``EdgeInkGrey/noInk`` where it has no ink).
        var darkest = [UInt8](repeating: EdgeInkGrey.noInk, count: mark.levels.count)
        for row in 0..<mark.rows {
            for column in 0..<mark.columns {
                var best = EdgeInkGrey.noInk
                for r in max(0, row - reach)...min(mark.rows - 1, row + reach) {
                    for c in max(0, column - reach)...min(mark.columns - 1, column + reach) { best = min(best, mark.levels[r * mark.columns + c]) }
                }
                darkest[row * mark.columns + column] = best
            }
        }
        let light = EdgeInkGrey.level(lightestInk), step = EdgeInkGrey.level(darkerThanMark), block = mark.block
        let area = box(of: mark, at: centre, on: page, room: (reach + 1) * block)
        guard !area.isEmpty else { return }
        let columns = (area.minX / block)...((area.maxX - 1) / block), rows = (area.minY / block)...((area.maxY - 1) / block)
        // For each block of the page: whether its ink is the mark's by its grey, and whether it is darker.
        var isMark = [Bool](repeating: false, count: columns.count * rows.count)
        var isDark = isMark
        for row in rows {
            for column in columns {
                let level = page.grey.level(column: column, row: row)
                guard level != EdgeInkGrey.noInk else { continue }
                let k = (row - rows.lowerBound) * columns.count + column - columns.lowerBound
                let p = page.onScan((Double(column) + 0.5) * Double(block), (Double(row) + 0.5) * Double(block))
                let u = Int(((p.x - centre.x) / Double(block) + Double(mark.columns) / 2).rounded(.down))
                let v = Int(((p.y - centre.y) / Double(block) + Double(mark.rows) / 2).rounded(.down))
                let inModel = u >= 0 && u < mark.columns && v >= 0 && v < mark.rows
                let own = inModel ? darkest[v * mark.columns + u] : EdgeInkGrey.noInk
                let limit = own == EdgeInkGrey.noInk ? light : min(light, Int(own) - step)
                isDark[k] = Int(level) < limit
                isMark[k] = own != EdgeInkGrey.noInk && !isDark[k]
            }
        }
        for row in rows {
            for column in columns {
                let r = row - rows.lowerBound, c = column - columns.lowerBound
                guard isMark[r * columns.count + c] else { continue }
                var besideDark = false
                for y in max(0, r - 1)...min(rows.count - 1, r + 1) {
                    for x in max(0, c - 1)...min(columns.count - 1, c + 1) where isDark[y * columns.count + x] { besideDark = true }
                }
                if !besideDark { cleaned.clear(Rect2I(x: column * block, y: row * block, width: block, height: block)) }
            }
        }
    }
}

extension BookPipelineCoordinator {
    /// The light marks left out of a book.
    struct LeftOutMarks {
        var marks: [LeftOutMark] = []
        /// Where they stood on each page, by scan index and half, in the page's pixels.
        var places: [PageKey: [Rect2I]] = [:]
        /// Pen strokes at those places, still on the page but in none of its measurements.
        var strokes: [PageKey: [Rect2I]] = [:]

        struct PageKey: Hashable {
            var scan: Int
            var side: PageSide
        }
    }

    /// Learns the light marks that recur at the head or the foot of the scans, erases them, and measures the pages they
    /// stood on again, as ``erasing(_:from:geometry:context:)`` does. It works on the results of the cached stage, which keep
    /// the marks. A stroke of a pen left at the place of a mark (padded by 0.2 in) does not count when the page is
    /// measured, so it neither extends the box nor claims room. A 1-bit scan has no grey to judge, and a cover drawn whole keeps all its ink.
    /// With `--keep-light-marks` nothing is looked for.
    func leaveOutLightMarks(
        of results: inout [ScanResult], scanNumbers: [Int], context: Pass1Context, jobs: Int
    ) async -> LeftOutMarks {
        if configuration.keepsLightMarks {
            // The grey of the edges has no other use.
            for s in results.indices { for n in results[s].slices.indices { results[s].slices[n].edgeGrey = nil } }
            return LeftOutMarks()
        }
        struct Task {
            var scan: Int
            var slice: Int
            var page: RecurringLightMarks.Page
        }
        var tasks: [Task] = []
        for (s, result) in results.enumerated() {
            for (n, slice) in result.slices.enumerated() {
                guard let grey = slice.edgeGrey, !slice.drawnWhole else { continue }
                tasks.append(Task(scan: s, slice: n, page: RecurringLightMarks.Page(
                    side: slice.side, size: Size2I(width: slice.cleaned.width, height: slice.cleaned.height),
                    skewDegrees: slice.appliedSkewDegrees,
                    clusters: slice.detection.retainedClusters.map(\.exactBounds)
                        + slice.detection.rejectedClusters.filter { $0.reason != .speck }.map(\.box),
                    cleaned: slice.cleaned, grey: grey)))
                results[s].slices[n].edgeGrey = nil
            }
        }
        let dpi = configuration.processingDPI
        let marks = RecurringLightMarks.learn(from: tasks.map(\.page), dpi: dpi)
        guard !marks.isEmpty else { return LeftOutMarks() }

        let inputs = tasks.map { (page: $0.page, slice: results[$0.scan].slices[$0.slice], geometry: results[$0.scan].header.geometry) }
        let done = await BoundedParallel.map(count: inputs.count, jobs: jobs) { (i: Int) async -> (slice: SliceOutcome, boxes: [Rect2I?], strokes: [Rect2I], clock: StageClock) in
            var slice = inputs[i].slice
            var clock = StageClock()
            var boxes = [Rect2I?](repeating: nil, count: marks.count)
            for (m, mark) in marks.enumerated() {
                guard let centre = RecurringLightMarks.find(mark, on: inputs[i].page, dpi: dpi) else { continue }
                RecurringLightMarks.erase(mark, at: centre, on: inputs[i].page, from: &slice.cleaned)
                boxes[m] = RecurringLightMarks.box(of: mark, at: centre, on: inputs[i].page)
            }
            guard slice.cleaned != inputs[i].slice.cleaned else { return (slice, boxes, [], clock) }
            slice.tracedLines.removeAll { line in
                boxes.contains { box in
                    guard let r = box else { return false }
                    // The trace of a line runs a little past its letters.
                    let room = 0.1 * Double(dpi)
                    let within = line.points.filter {
                        $0.x >= Double(r.minX) - room && $0.x <= Double(r.maxX) + room && $0.y >= Double(r.minY) - room && $0.y <= Double(r.maxY) + room
                    }
                    return within.count * 4 >= line.points.count * 3
                }
            }
            var measured = await self.measureCleanedPage(slice.cleaned, side: slice.side, geometry: inputs[i].geometry, context: context, clock: &clock)
            let around = Int((0.2 * Double(dpi)).rounded())
            var strokes = measured.detection.retainedClusters.map(\.exactBounds).filter { ink in
                boxes.contains { box in
                    guard let r = box else { return false }
                    return ink.minX >= r.minX - around && ink.maxX <= r.maxX + around && ink.minY >= r.minY - around && ink.maxY <= r.maxY + around
                } && RecurringLightMarks.isPenStroke(ink, in: slice.cleaned, dpi: dpi)
            }
            if !strokes.isEmpty {
                var without = slice.cleaned
                for stroke in strokes { without.clear(stroke) }
                let rest = await self.measureCleanedPage(without, side: slice.side, geometry: inputs[i].geometry, context: context, clock: &clock)
                // A page that holds nothing else keeps it as its content.
                if rest.detection.contentBox != nil { measured = rest } else { strokes = [] }
            }
            slice.detection = measured.detection
            slice.inkDensity = measured.inkDensity
            slice.isBlank = measured.isBlank
            slice.blankEvidence = measured.blankEvidence
            slice.ocrFailed = measured.ocrFailed
            return (slice, boxes, strokes, clock)
        }
        var leftOut = LeftOutMarks()
        for (task, result) in zip(tasks, done) where result.boxes.contains(where: { $0 != nil }) {
            results[task.scan].slices[task.slice] = result.slice
            results[task.scan].clock.merge(result.clock)
            leftOut.places[.init(scan: task.scan, side: task.page.side)] = result.boxes.compactMap { $0 }
            if !result.strokes.isEmpty { leftOut.strokes[.init(scan: task.scan, side: task.page.side)] = result.strokes }
        }
        leftOut.marks = marks.indices.compactMap { m in
            let scans = Set(zip(tasks, done).filter { $0.1.boxes[m] != nil }.map { scanNumbers[$0.0.scan] }).sorted()
            return scans.isEmpty ? nil : LeftOutMark(edge: marks[m].edge, size: marks[m].size, darkness: marks[m].darkness, scans: scans)
        }
        return leftOut
    }
}

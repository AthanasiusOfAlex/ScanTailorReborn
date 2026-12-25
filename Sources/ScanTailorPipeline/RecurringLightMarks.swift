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
    /// What was learned of the mark, with its picture: enough to find it on another run's scans (`nil` in manifests
    /// written before it was recorded).
    var model: RecurringLightMarks.Mark?

    public init(edge: Edge, size: Size2I, darkness: Double, scans: [Int]) {
        self.edge = edge
        self.size = size
        self.darkness = darkness
        self.scans = scans
    }
}

/// A light line at the foot of the scans that may be a watermark or print, and was kept because the run could not tell.
public struct KeptLightMark: Sendable, Equatable, Codable {
    public enum Reason: String, Sendable, Codable {
        /// The line recurs, but the page stands at the same place under it on scan after scan (a file that was never
        /// scanned, or pages cut out alike): a line set into the page and one put on afterwards look the same.
        case pageStandsStill
        /// The run has too few scans to learn from (a page range, a short file).
        case tooFewScans
        /// The mark was left out of other scans, but on these light ink that is not its own runs into it (red ink, a pencil
        /// note, pale print, a stain): nothing tells the two apart, and taking the mark would cut the print.
        case inkRunsIn
        /// The mark was left out of other scans; on these the same picture stands at another place (scans of another size),
        /// or in another grey.
        case standsElsewhere
        /// The line is a mark by every test but its grey: it is as dark as red ink or pale print can be
        /// (``RecurringLightMarks/lightestMark``).
        case tooDark
    }
    public var reason: Reason
    /// Width and height of the line in pixels at the processing resolution (of the first one where there are several).
    public var size: Size2I
    /// The scans (1-based, of the source PDF) that carry such a line.
    public var scans: [Int]
    /// The first of these scans, the half of it that holds the line, and the rectangle of `erase` that takes the line off
    /// there (pixels, in the frame of ``ManualPageOverride/eraseRects``).
    public var firstSide: PageSide
    public var firstBox: Rect2I
    /// The line on every scan that has it, in the pixels of the page as pass 1 leaves it (a camera page is not yet
    /// resampled): a run of a part of the book names it from here (`nil` in manifests written before it was recorded).
    var places: [Place]?
    /// With ``Reason/tooFewScans``: whether the run that could not tell held only a part of the book, so that a run of the
    /// whole of it may (`nil` with the other reasons, and in manifests written before it was recorded).
    public var isPart: Bool?

    struct Place: Sendable, Equatable, Codable {
        var scan: Int
        var side: PageSide
        var box: Rect2I
    }

    public init(reason: Reason, size: Size2I, scans: [Int], firstSide: PageSide, firstBox: Rect2I) {
        self.reason = reason
        self.size = size
        self.scans = scans
        self.firstSide = firstSide
        self.firstBox = firstBox
    }
}

/// The book-level model of the light marks that recur at the foot of the scans, and their removal.
///
/// A mark is learned only when everything says that a machine put it on after the scan. It is light by itself and clearly
/// lighter than the book's print; its ink is the same picture on every scan, read from the scan as it came
/// (``ScanFoot``); it stands upright and at one place of the scan to the pixel; and the page under it does not. Print lies
/// as the paper lay on the glass, so a grey line that belongs to the page moves with its text. Where the page stands still
/// too, the two cannot be told apart: the line stays, and the run says so. Marks at the head are not looked for, as
/// running heads are there.
///
/// On each scan the mark goes only where the scan shows that picture at that place, and only ink no darker than the mark
/// itself is there: a pen stroke across it, or a line of print that reaches into it, stays.
enum RecurringLightMarks {
    // Lengths are in pixels at 600 dpi.
    static let minimumWidth = 300.0
    static let heights = 30.0...250.0
    /// A mark lies wholly in this share of the page's height at the foot.
    static let bandShare = 0.1
    static let widthTolerance = 6.0
    static let heightTolerance = 12.0
    static let placeTolerance = 15.0
    /// Ink at least this light, as a share of the paper, can be the mark's.
    static let lightestInk = 0.40
    /// A mark is learned only when it is at least this light: the median, over its pieces, of their darkest pixel. The
    /// watermarks of the samples are at 0.58 to 0.65; red ink is at 0.41 to 0.53, small black type in a scan of 100 dpi
    /// near 0.50.
    static let lightestMark = 0.55
    /// A mark is lighter than the book's print by at least this much of the paper's grey: in a book printed or scanned
    /// pale, a running head can pass the gate above.
    static let lighterThanPrint = 0.20
    /// Ink darker than the mark at its place by more than this is not the mark's.
    static let darkerThanMark = 0.08
    /// The mark's own light ink lies within this many blocks of the ink of its model. A piece with more than this many pixels
    /// farther out (`most`, or `least` and a quarter of the piece) is not the mark's, or not the mark's alone. On the samples
    /// the letters of the marks have up to 147 px and a fifth there.
    static let ownReach = 1
    static let strangeInk = (least: 80.0, most: 240.0)
    /// Ink more than ``pictureEdge`` pixels from the ink of the mark's picture is not the mark's. The mark goes while a piece
    /// of it has no more than `piece` pixels, and all of it no more than `all`: dust. On the samples there are at most 72
    /// and 78, but for one speck of 133 on vasquez.1614 s7, where the mark stays; a "1" of 6 pt has 200, of which the letters
    /// it lies on hide a part.
    static let pictureEdge = 2.0
    /// Where darker print runs through the mark, light pieces of it are its hairlines, and without them a "c" reads "r":
    /// there no more than `ofDark` may go.
    static let foreignInkLimit = (piece: 100.0, all: 120.0, ofDark: 30.0)
    /// How far from its predicted place a mark is looked for on the turned and flattened page.
    static let search = 24.0

    // The picture on the scan as it came.
    /// Room around a mark in its picture.
    static let pictureRoom = 8.0
    /// How far the picture can lie from where the cluster on the flattened page puts it.
    static let pictureSearch = 14.0
    /// How far from its place on the scan a mark may stand. The samples' marks are within 1 px: a service computes the
    /// place in whole pixels of a smaller scan.
    static let fixedWithin = 3.0
    /// Two scans show one picture when the correlation of its ink is this high in half of its pieces, and in every piece
    /// ``leastPiece``, or nearly all of the mark's ink is there (``mostlyHeld``: a blot or a dark edge lies on it).
    static let likeness = 0.6
    static let leastPiece = 0.7
    static let mostlyHeld = 0.8
    /// The least constant piece of a mark, by its median over the scans. In the samples it is 0.9 or more; a page number
    /// that changes in a line that is otherwise the same falls below.
    static let leastConstantPiece = 0.8

    // Whether the page moves under a mark.
    /// Fewer pages with a text block of a common width say nothing.
    static let fewestPages = 5
    /// Text blocks are of one width when they differ by no more than this share.
    static let blockWidthTolerance = 0.015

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
        /// The foot of the scan before it was turned.
        var foot: ScanFoot
        /// The text block of the page, and the boxes of the clusters its content box holds.
        var textBlock: Rect2I?
        var content: [Rect2I]

        /// The text block, without a mark whose top lies at `top`: where the page has too few lines to tell its columns,
        /// the block is the whole body and can hold the mark.
        func textBlock(above top: Double) -> Rect2I? {
            guard let block = textBlock, Double(block.maxY) > top else { return textBlock }
            let rest = content.filter { Double($0.maxY) <= top }
            return rest.dropFirst().reduce(rest.first) { $0?.union($1) }
        }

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
    enum Across: String, CaseIterable, Sendable, Codable {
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
    struct Mark: Sendable, Equatable {
        var side: PageSide
        var across: Across
        /// Its centre on the turned page: across as ``across`` measures it, and up from the foot.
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
        /// Its picture on the scan as it came, and where the middle of the picture stands there.
        var picture: Picture

        /// The mark's centre on the scan of a page.
        func centre(on page: Page) -> Point2D {
            Point2D(
                x: across.place(x, width: page.size.width, typical: typicalWidth),
                y: Double(page.size.height) - y)
        }

        /// Whether the mark, laid with its centre at `centre`, has ink within ``ownReach`` blocks of a point of the scan.
        func hasInk(at p: Point2D, centre: Point2D) -> Bool {
            let u = Int(((p.x - centre.x) / Double(block) + Double(columns) / 2).rounded(.down))
            let v = Int(((p.y - centre.y) / Double(block) + Double(rows) / 2).rounded(.down))
            guard u >= 0, u < columns, v >= 0, v < rows else { return false }
            for r in max(0, v - ownReach)...min(rows - 1, v + ownReach) {
                for c in max(0, u - ownReach)...min(columns - 1, u + ownReach) where levels[r * columns + c] != EdgeInkGrey.noInk { return true }
            }
            return false
        }
    }

    /// Room around a mark in the model, in blocks: ink of the page this near the mark's own can be the mark's.
    static let reach = 3

    /// The ink of a mark on the scan as it came.
    struct Picture: Sendable, Equatable {
        var ink: BinaryBitmap
        var pieces: [Rect2I]
        /// The place of its middle: across as `across` measures it, and up from the foot.
        var across: Across
        var x: Double
        var up: Double
        var typicalWidth: Double

        /// Where its top left corner belongs on the scan of `page`.
        func origin(on page: Page) -> Point2I {
            Point2I(
                x: Int((across.place(x, width: page.size.width, typical: typicalWidth) - Double(ink.width) / 2).rounded()),
                y: Int((Double(page.size.height) - up - Double(ink.height) / 2).rounded()))
        }

        /// Whether `other` shows the same picture.
        func isLike(_ other: BinaryBitmap) -> Bool {
            let parts = PictureLikeness.compare(ink, other, in: pieces)
            guard !parts.isEmpty, median(parts.map(\.correlation)) >= likeness else { return false }
            return parts.allSatisfy { $0.correlation >= leastPiece || $0.held >= mostlyHeld }
        }

        /// Whether the scan of `page` shows the mark at its place.
        func shows(on page: Page, scale: Double) -> Bool {
            let within = max(1, Int((fixedWithin * scale).rounded()))
            guard let at = page.foot.place(of: ink, near: origin(on: page), within: within),
                  let there = page.foot.cut(Rect2I(x: at.x, y: at.y, width: ink.width, height: ink.height)) else { return false }
            return isLike(there)
        }
    }

    /// A light line at the foot that was kept because it may be print: the pages that have it, with its box there.
    struct Kept: Sendable {
        var reason: KeptLightMark.Reason
        var size: Size2I
        var places: [(page: Int, box: Rect2I)]
    }

    private struct Candidate {
        var page: Int
        var box: Rect2I
        var darkness: Int
        var centre: Point2D
        var up: Double
    }

    /// Learns the book's light marks. `isPart`: the run holds only some of the book's scans, so a light line it cannot
    /// judge is reported, as a run of the whole book may leave it out.
    static func learn(from pages: [Page], dpi: Int, isPart: Bool) -> (marks: [Mark], kept: [Kept]) {
        let scale = Double(max(72, dpi)) / 600
        let prints = pages.compactMap(\.grey.typicalInk).sorted()
        guard !prints.isEmpty else { return ([], []) }
        let print = prints[prints.count / 2]
        let gate = max(EdgeInkGrey.level(lightestMark), print + EdgeInkGrey.level(lighterThanPrint))
        var marks: [Mark] = [], kept: [Kept] = []
        for side in [PageSide.single, .leftVerso, .rightRecto] {
            let members = pages.indices.filter { pages[$0].side == side }
            guard !members.isEmpty else { continue }
            let needed = max(3, Int((0.25 * Double(members.count)).rounded(.up)))
            let typical = Double(median(members.map { pages[$0].size.width }))
            var candidates: [Candidate] = []
            for k in members {
                let page = pages[k], height = Double(page.size.height)
                for box in page.clusters where Double(box.width) >= minimumWidth * scale
                    && heights.contains(Double(box.height) / scale) && Double(box.minY) > (1 - bandShare) * height {
                    let darkness = Self.darkness(of: box, on: page, scale: scale)
                    guard darkness >= EdgeInkGrey.level(lightestInk) else { continue }
                    let c = page.onScan(Double(box.minX + box.maxX) / 2, Double(box.minY + box.maxY) / 2)
                    candidates.append(Candidate(page: k, box: box, darkness: darkness, centre: c, up: height - c.y))
                }
            }
            /// The candidates of `pool` at the place of `seed`, one a page, measured across from `across`.
            func alike(_ seed: Candidate, _ across: Across, in pool: [Candidate]) -> [Candidate] {
                let x = across.measure(seed.centre.x, width: pages[seed.page].size.width, typical: typical)
                var found: [Int: (candidate: Candidate, away: Double)] = [:]
                for c in pool where abs(Double(c.box.width - seed.box.width)) <= widthTolerance * scale
                    && abs(Double(c.box.height - seed.box.height)) <= heightTolerance * scale
                    && abs(c.up - seed.up) <= placeTolerance * scale {
                    let away = abs(across.measure(c.centre.x, width: pages[c.page].size.width, typical: typical) - x)
                    if away <= placeTolerance * scale, away < found[c.page]?.away ?? .infinity { found[c.page] = (c, away) }
                }
                return found.values.map(\.candidate).sorted { $0.page < $1.page }
            }
            func forget(_ group: [Candidate], in pool: inout [Candidate]) {
                pool.removeAll { c in group.contains { $0.page == c.page && $0.box == c.box } }
            }
            /// Takes from `pool` the place that most pages share, as long as there is one, until the scans show one picture there
            /// that keeps its place. (A line that does not keep its place on the scan moves with the page: print.)
            func next(in pool: inout [Candidate]) -> (group: [Candidate], picture: Picture, across: Across)? {
                while !pool.isEmpty {
                    var best: (group: [Candidate], across: Across, spread: Double)? = nil
                    for seed in pool {
                        for across in Across.allCases {
                            let group = alike(seed, across, in: pool)
                            guard group.count >= needed, group.count >= best?.group.count ?? 0 else { continue }
                            let xs = group.map { across.measure($0.centre.x, width: pages[$0.page].size.width, typical: typical) }
                            let spread = xs.max()! - xs.min()!
                            if group.count > best?.group.count ?? 0 || spread < best!.spread { best = (group, across, spread) }
                        }
                    }
                    guard let best else { return nil }
                    // Lines of one size at one place are not one mark yet: print of the full measure is so too.
                    let same = samePicture(best.group, on: pages, needed: needed, typical: typical, scale: scale)
                    forget(same?.group ?? best.group, in: &pool)
                    if let same, let picture = same.picture { return (same.group, picture, best.across) }
                }
                return nil
            }
            // One scan can be a little darker than the others.
            var light = candidates.filter { $0.darkness >= gate - EdgeInkGrey.level(0.05) }
            while let (group, picture, across) = next(in: &light) {
                let darkness = median(group.map(\.darkness))
                guard darkness >= gate else { continue }
                forget(group, in: &candidates)
                let xs = group.map { across.measure($0.centre.x, width: pages[$0.page].size.width, typical: typical) }
                let size = Size2I(width: median(group.map(\.box.width)), height: median(group.map(\.box.height)))
                let block = pages[group[0].page].grey.block
                let columns = (size.width + block - 1) / block + 2 * reach, rows = (size.height + block - 1) / block + 2 * reach
                var levels = [UInt8](repeating: EdgeInkGrey.noInk, count: columns * rows)
                for row in 0..<rows {
                    for column in 0..<columns {
                        levels[row * columns + column] = median(group.map { c in
                            sample(pages[c.page], centre: c.centre, column: column, row: row, columns: columns, rows: rows, block: block)
                        })
                    }
                }
                let mark = Mark(
                    side: side, across: across,
                    x: median(xs), y: median(group.map(\.up)), typicalWidth: typical, size: size,
                    darkness: Double(darkness) / 254, block: block, columns: columns, rows: rows, levels: levels, picture: picture
                )
                let footing = footing(of: picture, under: members.map { pages[$0] }, scale: scale)
                if footing == .moves {
                    marks.append(mark)
                    // Where the mark is found on a scan, though darker there or with something at its edge, no other line is
                    // to be made of it.
                    func isOfMark(_ c: Candidate) -> Bool {
                        guard let at = find(mark, on: pages[c.page], dpi: dpi) ?? findElsewhere(mark, on: pages[c.page], dpi: dpi) else { return false }
                        return box(of: mark, at: at, on: pages[c.page]).intersection(c.box) != nil
                    }
                    candidates.removeAll(where: isOfMark)
                    light.removeAll(where: isOfMark)
                    continue
                }
                kept.append(Kept(reason: footing == .unknown ? .tooFewScans : .pageStandsStill, size: size, places: members.compactMap { k in
                    find(mark, on: pages[k], dpi: dpi).map { (k, box(of: mark, at: $0, on: pages[k])) }
                }))
            }
            // The same picture at one place of the scans while the pages move under it is a mark however dark it is. One that
            // is darker than the gate stays, and is named. Under pages that stand still it is a line of print like any other.
            var dark = candidates.contains { $0.darkness < gate } ? candidates : []
            while let (group, picture, _) = next(in: &dark) {
                guard median(group.map(\.darkness)) < gate, footing(of: picture, under: members.map { pages[$0] }, scale: scale) == .moves else { continue }
                kept.append(Kept(
                    reason: .tooDark, size: Size2I(width: median(group.map(\.box.width)), height: median(group.map(\.box.height))),
                    places: group.map { ($0.page, $0.box) }))
            }
            // What is left recurs on too few of these scans. In the whole book that is the answer; here nobody knows.
            guard isPart || members.count < fewestPages else { continue }
            light.removeAll { $0.darkness < gate }
            while let seed = light.first {
                let group = alike(seed, .left, in: light)
                forget(group, in: &light)
                kept.append(Kept(reason: .tooFewScans, size: seed.box.size, places: group.map { ($0.page, $0.box) }))
            }
        }
        return (marks, kept)
    }

    /// The scans of a group that show one picture (`nil` when fewer than `needed` do), and the picture with its place, if
    /// it has one: where nine in ten of them have it within ``fixedWithin``, upright, however they are measured across.
    private static func samePicture(
        _ group: [Candidate], on pages: [Page], needed: Int, typical: Double, scale: Double
    ) -> (group: [Candidate], picture: Picture?)? {
        let room = 2 * Int((pictureRoom * scale).rounded())
        let width = median(group.map(\.box.width)) + room, height = median(group.map(\.box.height)) + room
        func origin(_ c: Candidate) -> Point2I {
            Point2I(x: Int((c.centre.x - Double(width) / 2).rounded()), y: Int((c.centre.y - Double(height) / 2).rounded()))
        }
        func cut(_ c: Candidate, at o: Point2I) -> BinaryBitmap? { pages[c.page].foot.cut(Rect2I(x: o.x, y: o.y, width: width, height: height)) }
        func picture(_ ink: BinaryBitmap) -> Picture {
            Picture(ink: ink, pieces: PictureLikeness.pieces(of: ink), across: .left, x: 0, up: 0, typicalWidth: typical)
        }
        // A mark that a quarter of the scans carry is met by one of twelve tries.
        let tries = min(12, group.count - needed + 1), within = Int((pictureSearch * scale).rounded())
        for k in 0..<tries {
            let seed = group[k * group.count / tries]
            guard let ink = cut(seed, at: origin(seed)) else { continue }
            let first = picture(ink)
            let found = group.compactMap { c -> (candidate: Candidate, at: Point2I, ink: BinaryBitmap)? in
                guard let at = pages[c.page].foot.place(of: ink, near: origin(c), within: within), let there = cut(c, at: at),
                      first.isLike(there) else { return nil }
                return (c, at, there)
            }
            guard found.count >= needed else { continue }
            // The picture is what most of them have; at most 31 are asked.
            let asked = (0..<min(31, found.count)).map { found[$0 * found.count / min(31, found.count)].ink }
            var votes = [Int](repeating: 0, count: width * height)
            for one in asked { for y in 0..<height { for x in 0..<width where one[x, y] { votes[y * width + x] += 1 } } }
            var common = BinaryBitmap(width: width, height: height, initialBlack: false)
            for y in 0..<height { for x in 0..<width where votes[y * width + x] * 2 > asked.count { common.setPixel(x: x, y: y, isBlack: true) } }
            var learned = picture(common)
            let parts = found.map { PictureLikeness.compare(common, $0.ink, in: learned.pieces) }
            guard let least = learned.pieces.indices.map({ p in median(parts.map { $0[p].correlation }) }).min(), least >= leastConstantPiece else { continue }

            var best: (count: Int, spread: Double, across: Across, x: Double)? = nil
            let ups = found.map { Double(pages[$0.candidate.page].size.height - $0.at.y) - Double(height) / 2 }, up = median(ups)
            let limit = max(1, fixedWithin * scale)
            for across in Across.allCases {
                let xs = found.map { across.measure(Double($0.at.x) + Double(width) / 2, width: pages[$0.candidate.page].size.width, typical: typical) }
                let x = median(xs)
                let count = zip(xs, ups).filter { abs($0 - x) <= limit && abs($1 - up) <= limit }.count, spread = xs.max()! - xs.min()!
                if count > best?.count ?? -1 || (count == best?.count && spread < best!.spread) { best = (count, spread, across, x) }
            }
            guard let best, best.count >= needed, best.count * 10 >= found.count * 9 else { return (found.map(\.candidate), nil) }
            (learned.across, learned.x, learned.up) = (best.across, best.x, up)
            return (found.map(\.candidate), learned)
        }
        return nil
    }

    enum Footing { case moves, standsStill, unknown }

    /// Whether the text of the pages lies elsewhere under a mark from scan to scan.
    ///
    /// Only text blocks of one width are compared (each with at least two others within ``blockWidthTolerance``): the left
    /// edge of a block that is narrower or wider tells of the setting, not of the paper. In a file that was never scanned
    /// the edges agree to the pixel, or fall into the few places of its odd and even pages; on the glass hardly two do. A
    /// page stands still when an eighth of its like, and at least one other, have the edge within ``fixedWithin`` of its
    /// own, measured from the mark; the book moves when no more than a third of the pages do.
    ///
    /// The same is asked of the middles and of the right edges, and one of the three that stands still is enough: under
    /// centred verse, or text set flush right (Hebrew, Arabic), the left edge differs with the longest line of each page
    /// although nothing moved. There a third of the like must agree, as chance has two more tries.
    static func footing(of picture: Picture, under pages: [Page], scale: Double) -> Footing {
        let blocks = pages.compactMap { page -> (width: Double, left: Double)? in
            let top = Double(page.size.height) - picture.up - Double(picture.ink.height) / 2
            guard let block = page.textBlock(above: top), Double(block.width) >= 900 * scale else { return nil }
            let left = page.onScan(Double(block.minX), Double(block.minY + block.maxY) / 2).x
            return (Double(block.width), left - picture.across.place(picture.x, width: page.size.width, typical: picture.typicalWidth))
        }
        var judged = 0, still = [0, 0, 0]   // by the left edge, the middle, the right edge
        for block in blocks {
            let like = blocks.filter { abs($0.width - block.width) <= blockWidthTolerance * block.width }
            guard like.count >= 3 else { continue }
            judged += 1
            for (k, share) in [0, 0.5, 1].enumerated() {
                let place = block.left + share * block.width
                let here = like.filter { abs($0.left + share * $0.width - place) <= max(1, fixedWithin * scale) }.count
                if here >= 2, here * (k == 0 ? 8 : 3) >= like.count { still[k] += 1 }
            }
        }
        guard judged >= fewestPages else { return .unknown }
        return still.max()! * 3 <= judged ? .moves : .standsStill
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

    /// Where `mark` stands on `page` (its centre on the scan), or `nil` when it is not there: the scan must show its
    /// picture at its place, and at least half of the mark's blocks must be on the page with the mark's grey, at the place
    /// where most of them are.
    static func find(_ mark: Mark, on page: Page, dpi: Int) -> Point2D? {
        guard page.side == mark.side, page.grey.block == mark.block else { return nil }
        let scale = Double(max(72, dpi)) / 600
        guard mark.picture.shows(on: page, scale: scale) else { return nil }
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

    /// Where the scan of `page` shows `mark` although ``find(_:on:dpi:)`` does not (its centre on the scan): at the place that
    /// another way of measuring across gives on a scan of this width, or in another grey.
    static func findElsewhere(_ mark: Mark, on page: Page, dpi: Int) -> Point2D? {
        guard page.side == mark.side else { return nil }
        let picture = mark.picture, typical = picture.typicalWidth, scale = Double(max(72, dpi)) / 600
        // Where it stands on a scan of the common width.
        let x = picture.across.place(picture.x, width: Int(typical), typical: typical)
        for across in Across.allCases {
            var other = picture
            (other.across, other.x) = (across, across.measure(x, width: Int(typical), typical: typical))
            guard other.shows(on: page, scale: scale) else { continue }
            let at = other.origin(on: page)
            return Point2D(x: Double(at.x) + Double(picture.ink.width) / 2, y: Double(at.y) + Double(picture.ink.height) / 2)
        }
        return nil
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

    /// The ink that the scan of `page` shows at the place of `mark` beyond the mark's own picture, piece by piece, in the
    /// pixels of the page. The mark is the same on every scan to the pixel, so this is print, a note or a stain, also
    /// where it lies wholly between or on the letters. `counts` says whether the ink at a point of the page matters.
    static func foreignInk(on page: Page, over mark: Mark, at centre: Point2D, scale: Double, counts: (Point2D) -> Bool) -> [(at: Point2D, pixels: Int)] {
        let ink = mark.picture.ink, within = max(1, Int((fixedWithin * scale).rounded())), edge = max(1, Int((pictureEdge * scale).rounded()))
        guard let at = page.foot.place(of: ink, near: mark.picture.origin(on: page), within: within),
              let there = page.foot.cut(Rect2I(x: at.x, y: at.y, width: ink.width, height: ink.height)) else { return [] }
        var wide = BinaryBitmap(width: ink.width + 2 * edge, height: ink.height + 2 * edge, initialBlack: false)
        for dy in 0...(2 * edge) { for dx in 0...(2 * edge) { wide.blit(from: ink, at: Point2I(x: dx, y: dy), blendMode: .or) } }
        var rest = there.subtracting(wide.cropped(to: Rect2I(x: edge, y: edge, width: ink.width, height: ink.height)))
        // On a flattened page the mark lies a little off the place that turning alone gives.
        let place = mark.centre(on: page), (u, v) = (centre.x - place.x, centre.y - place.y)
        func onPage(_ x: Int, _ y: Int) -> Point2D { page.onPage(Double(at.x + x) + 0.5 + u, Double(at.y + y) + 0.5 + v) }
        for y in 0..<rest.height { for x in 0..<rest.width where rest[x, y] && !counts(onPage(x, y)) { rest.setPixel(x: x, y: y, isBlack: false) } }
        return ConnectedComponentAnalyzer.extractComponents(from: rest).map {
            let box = $0.boundingBox
            return (onPage((box.minX + box.maxX) / 2, (box.minY + box.maxY) / 2), $0.pixelCount)
        }
    }

    /// Erases `mark` at `centre` from `cleaned`: the ink within ``reach`` blocks of the mark's own ink that is light
    /// (``lightestInk``), or no darker than the mark is there. Darker ink stays, with the block of pixels around it that
    /// holds its soft edge.
    ///
    /// Light ink that is not the mark's cannot be told from it by its grey: red ink, a pencil note, a pale page number or a
    /// footnote as pale as the mark. Where such ink runs into the mark, or stands close by in two pieces or more, taking the
    /// letters of the mark would cut the print, and a small letter that lies on them would go whole. Nothing is erased
    /// then, and the answer is `false`. A single piece that stands clear of the letters (a speck) stays, and the mark goes.
    /// `others`: the other marks on the page, whose ink is no stranger.
    static func erase(
        _ mark: Mark, at centre: Point2D, others: [(mark: Mark, centre: Point2D)] = [], on page: Page, from cleaned: inout BinaryBitmap
    ) -> Bool {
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
        guard !area.isEmpty else { return true }
        let columns = (area.minX / block)...((area.maxX - 1) / block), rows = (area.minY / block)...((area.maxY - 1) / block)
        // For each block of the page: whether its ink is the mark's by its grey, and whether it is darker.
        var isMark = [Bool](repeating: false, count: columns.count * rows.count)
        var isDark = isMark, isOwn = isMark
        let everyMark = [(mark: mark, centre: centre)] + others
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
                isOwn[k] = everyMark.contains { $0.mark.hasInk(at: p, centre: $0.centre) }
            }
        }
        // Darker ink, and the blocks beside it that hold its soft edge.
        var staysDark = isDark
        for r in 0..<rows.count {
            for c in 0..<columns.count where isDark[r * columns.count + c] {
                for y in max(0, r - 1)...min(rows.count - 1, r + 1) {
                    for x in max(0, c - 1)...min(columns.count - 1, c + 1) { staysDark[y * columns.count + x] = true }
                }
            }
        }
        // The light ink, piece by piece.
        let frame = Rect2I(
            minX: columns.lowerBound * block, minY: rows.lowerBound * block,
            maxX: min(cleaned.width, (columns.upperBound + 1) * block), maxY: min(cleaned.height, (rows.upperBound + 1) * block))
        var lightInk = page.cleaned.cropped(to: frame)
        for r in 0..<rows.count {
            for c in 0..<columns.count where staysDark[r * columns.count + c] {
                lightInk.clear(Rect2I(x: c * block, y: r * block, width: block, height: block))
            }
        }
        let pixel = Double(block * block) / 16
        var stranger: ConnectedComponentWithMask? = nil
        for piece in ConnectedComponentAnalyzer.extractComponentsWithMasks(from: lightInk) where Double(piece.component.pixelCount) > strangeInk.least * pixel {
            let box = piece.component.boundingBox
            var out = 0, touches = false
            for y in 0..<piece.mask.height {
                for x in 0..<piece.mask.width where piece.mask[x, y] {
                    let k = (box.minY + y) / block * columns.count + (box.minX + x) / block
                    if !isOwn[k] { out += 1 }
                    if isMark[k] { touches = true }
                }
            }
            let strange = Double(out)
            guard touches, strange > strangeInk.most * pixel || (strange > strangeInk.least * pixel && strange * 4 > Double(piece.component.pixelCount)) else { continue }
            guard out == piece.component.pixelCount, stranger == nil else { return false }
            stranger = piece
        }
        // What lies between the letters of the mark, or on them, shows only against its picture.
        let foreign = foreignInk(on: page, over: mark, at: centre, scale: Double(block) / 4) { p in
            let c = Int(p.x.rounded(.down)) / block - columns.lowerBound, r = Int(p.y.rounded(.down)) / block - rows.lowerBound
            guard c >= 0, r >= 0, c < columns.count, r < rows.count else { return false }
            guard isMark[r * columns.count + c], !staysDark[r * columns.count + c] else { return false }
            return !others.contains { $0.mark.hasInk(at: page.onScan(p.x, p.y), centre: $0.centre) }
        }.filter { piece in
            guard let clear = stranger?.component.boundingBox.offsetBy(dx: frame.minX, dy: frame.minY) else { return true }
            return clear.intersection(Rect2I(x: Int(piece.at.x), y: Int(piece.at.y), width: 1, height: 1)) == nil
        }.map { Double($0.pixels) }
        let all = isDark.contains(true) ? foreignInkLimit.ofDark : foreignInkLimit.all
        guard foreign.max() ?? 0 <= foreignInkLimit.piece * pixel, foreign.reduce(0, +) <= all * pixel else { return false }
        for r in 0..<rows.count {
            for c in 0..<columns.count where isMark[r * columns.count + c] && !staysDark[r * columns.count + c] {
                cleaned.clear(Rect2I(x: (c + columns.lowerBound) * block, y: (r + rows.lowerBound) * block, width: block, height: block))
            }
        }
        if let stranger {
            let box = stranger.component.boundingBox
            for y in 0..<stranger.mask.height {
                for x in 0..<stranger.mask.width where stranger.mask[x, y] {
                    cleaned.setPixel(x: frame.minX + box.minX + x, y: frame.minY + box.minY + y, isBlack: true)
                }
            }
        }
        return true
    }
}

/// In the manifest the levels and the picture stand as base64; the pieces are cut from the picture anew.
extension RecurringLightMarks.Mark: Codable {
    private enum CodingKeys: String, CodingKey {
        case side, across, x, y, typicalWidth, size, darkness, block, columns, rows, levels, picture
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        side = try c.decode(PageSide.self, forKey: .side)
        across = try c.decode(RecurringLightMarks.Across.self, forKey: .across)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        typicalWidth = try c.decode(Double.self, forKey: .typicalWidth)
        size = try c.decode(Size2I.self, forKey: .size)
        darkness = try c.decode(Double.self, forKey: .darkness)
        block = try c.decode(Int.self, forKey: .block)
        columns = try c.decode(Int.self, forKey: .columns)
        rows = try c.decode(Int.self, forKey: .rows)
        levels = [UInt8](try c.decode(Data.self, forKey: .levels))
        picture = try c.decode(RecurringLightMarks.Picture.self, forKey: .picture)
        guard block > 0, columns > 0, rows > 0, levels.count == columns * rows else {
            throw DecodingError.dataCorruptedError(forKey: .levels, in: c, debugDescription: "the levels do not fill the mark")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(side, forKey: .side)
        try c.encode(across, forKey: .across)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(typicalWidth, forKey: .typicalWidth)
        try c.encode(size, forKey: .size)
        try c.encode(darkness, forKey: .darkness)
        try c.encode(block, forKey: .block)
        try c.encode(columns, forKey: .columns)
        try c.encode(rows, forKey: .rows)
        try c.encode(Data(levels), forKey: .levels)
        try c.encode(picture, forKey: .picture)
    }
}

extension RecurringLightMarks.Picture: Codable {
    private enum CodingKeys: String, CodingKey { case ink, across, x, up, typicalWidth }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let bitmap = try c.decode(CachedBitmap.self, forKey: .ink).bitmap else {
            throw DecodingError.dataCorruptedError(forKey: .ink, in: c, debugDescription: "bitmap size mismatch")
        }
        ink = bitmap
        pieces = PictureLikeness.pieces(of: bitmap)
        across = try c.decode(RecurringLightMarks.Across.self, forKey: .across)
        x = try c.decode(Double.self, forKey: .x)
        up = try c.decode(Double.self, forKey: .up)
        typicalWidth = try c.decode(Double.self, forKey: .typicalWidth)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(CachedBitmap(ink), forKey: .ink)
        try c.encode(across, forKey: .across)
        try c.encode(x, forKey: .x)
        try c.encode(up, forKey: .up)
        try c.encode(typicalWidth, forKey: .typicalWidth)
    }
}

extension BookProcessingManifest {
    /// Whether the pages of the book were drawn with their light marks: the run was told to keep them, or it is from before
    /// marks were left out, as neither the setting nor a mark is recorded.
    var drewLightMarks: Bool { keepsLightMarks ?? (leftOutMarks == nil) }

    /// What the book decided on light marks: those it left out, and the lines it kept and named. `nil` when the manifest
    /// does not hold enough to do the same on another run's scans (one from before the pictures were recorded).
    var lightMarkDecision: (marks: [RecurringLightMarks.Mark], kept: [KeptLightMark])? {
        let marks = leftOutMarks ?? [], kept = keptLightMarks ?? []
        let models = marks.compactMap(\.model)
        guard keepsLightMarks == false, models.count == marks.count, kept.allSatisfy({ $0.places != nil }) else { return nil }
        return (models, kept)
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
        /// Light lines at the foot that were kept because they may be print; the boxes in the page's pixels.
        var kept: [KeptLightMark] = []

        struct PageKey: Hashable {
            var scan: Int
            var side: PageSide
        }
    }

    /// Learns the light marks that recur at the foot of the scans, erases them, and measures the pages they
    /// stood on again, as ``erasing(_:from:geometry:context:)`` does. It works on the results of the cached stage, which keep
    /// the marks. A stroke of a pen left at the place of a mark (padded by 0.2 in) does not count when the page is
    /// measured, so it neither extends the box nor claims room. A 1-bit scan has no grey to judge, and a cover drawn whole keeps all its ink.
    /// With `--keep-light-marks` nothing is looked for. `isPart`: the run holds only some of the book's scans.
    ///
    /// With `book` (``decidingBook(_:scans:)``) nothing is learned: the marks it left out go from the scans of this run by
    /// the same test, scan by scan, and the lines it kept and named are named for these scans.
    func leaveOutLightMarks(
        of results: inout [ScanResult], scanNumbers: [Int], isPart: Bool, keepsAll: Bool, book: BookProcessingManifest?,
        context: Pass1Context, jobs: Int
    ) async -> LeftOutMarks {
        if keepsAll {
            // The grey and the picture of the foot have no other use.
            for s in results.indices {
                for n in results[s].slices.indices { (results[s].slices[n].edgeGrey, results[s].slices[n].scanFoot) = (nil, nil) }
            }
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
                guard let grey = slice.edgeGrey, let foot = slice.scanFoot, !slice.drawnWhole else { continue }
                tasks.append(Task(scan: s, slice: n, page: RecurringLightMarks.Page(
                    side: slice.side, size: Size2I(width: slice.cleaned.width, height: slice.cleaned.height),
                    skewDegrees: slice.appliedSkewDegrees,
                    clusters: slice.detection.retainedClusters.map(\.exactBounds)
                        + slice.detection.rejectedClusters.filter { $0.reason != .speck }.map(\.box),
                    cleaned: slice.cleaned, grey: grey, foot: foot, textBlock: slice.detection.textBlockBox,
                    content: slice.detection.retainedClusters.map(\.exactBounds))))
                (results[s].slices[n].edgeGrey, results[s].slices[n].scanFoot) = (nil, nil)
            }
        }
        let dpi = configuration.processingDPI
        let marks: [RecurringLightMarks.Mark]
        typealias KeptLine = (reason: KeptLightMark.Reason, size: Size2I, places: [KeptLightMark.Place], isPart: Bool?)
        let kept: [KeptLine]
        if let decision = book?.lightMarkDecision {
            marks = decision.marks
            // Where the marks are at hand, each scan tells again why one stays on it.
            kept = decision.kept.filter { marks.isEmpty || ($0.reason != .inkRunsIn && $0.reason != .standsElsewhere) }.map { ($0.reason, $0.size, $0.places ?? [], $0.isPart) }
        } else {
            let learned = RecurringLightMarks.learn(from: tasks.map(\.page), dpi: dpi, isPart: isPart)
            marks = learned.marks
            kept = learned.kept.map { line in
                (line.reason, line.size, line.places.map { .init(scan: scanNumbers[tasks[$0.page].scan], side: tasks[$0.page].page.side, box: $0.box) },
                 line.reason == .tooFewScans ? isPart : nil)
            }
        }
        var leftOut = LeftOutMarks()
        let room = Int((0.03 * Double(dpi)).rounded())
        /// The line as the manifest names it, for the scans of this run.
        func named(_ line: KeptLine) -> KeptLightMark? {
            func page(of place: KeptLightMark.Place) -> RecurringLightMarks.Page? {
                tasks.first { scanNumbers[$0.scan] == place.scan && $0.page.side == place.side }?.page
            }
            let places = line.places.filter { page(of: $0) != nil }
            guard let first = places.first, let page = page(of: first) else { return nil }
            let box = first.box
            var named = KeptLightMark(
                reason: line.reason, size: line.size, scans: Set(places.map(\.scan)).sorted(), firstSide: first.side,
                firstBox: Rect2I(
                    minX: max(0, box.minX - room), minY: max(0, box.minY - room),
                    maxX: min(page.size.width, box.maxX + room), maxY: min(page.size.height, box.maxY + room)))
            (named.places, named.isPart) = (places, line.isPart)
            return named
        }
        leftOut.kept = kept.compactMap(named)
        guard !marks.isEmpty else { return leftOut }

        let inputs = tasks.map { (page: $0.page, slice: results[$0.scan].slices[$0.slice], geometry: results[$0.scan].header.geometry) }
        let done = await BoundedParallel.map(count: inputs.count, jobs: jobs) { (i: Int) async -> (slice: SliceOutcome, boxes: [Rect2I?], crossed: [Rect2I?], elsewhere: [Rect2I?], strokes: [Rect2I], clock: StageClock) in
            var slice = inputs[i].slice
            var clock = StageClock()
            var boxes = [Rect2I?](repeating: nil, count: marks.count), crossed = boxes, elsewhere = boxes
            let centres = marks.map { RecurringLightMarks.find($0, on: inputs[i].page, dpi: dpi) }
            for (m, mark) in marks.enumerated() {
                guard let centre = centres[m] else {
                    elsewhere[m] = RecurringLightMarks.findElsewhere(mark, on: inputs[i].page, dpi: dpi).map { RecurringLightMarks.box(of: mark, at: $0, on: inputs[i].page) }
                    continue
                }
                let others = marks.indices.compactMap { n in n == m ? nil : centres[n].map { (mark: marks[n], centre: $0) } }
                let box = RecurringLightMarks.box(of: mark, at: centre, on: inputs[i].page)
                if RecurringLightMarks.erase(mark, at: centre, others: others, on: inputs[i].page, from: &slice.cleaned) {
                    boxes[m] = box
                } else {
                    crossed[m] = box
                }
            }
            guard slice.cleaned != inputs[i].slice.cleaned else { return (slice, boxes, crossed, elsewhere, [], clock) }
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
            var measured = await self.measureCleanedPage(slice.cleaned, tint: slice.tint, side: slice.side, geometry: inputs[i].geometry, context: context, clock: &clock)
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
                let rest = await self.measureCleanedPage(without, tint: slice.tint, side: slice.side, geometry: inputs[i].geometry, context: context, clock: &clock)
                // A page that holds nothing else, or nothing but specks, keeps it as its content.
                if rest.detection.contentBox != nil, rest.isBlank != true { measured = rest } else { strokes = [] }
            }
            slice.detection = measured.detection
            slice.inkDensity = measured.inkDensity
            slice.isBlank = measured.isBlank
            slice.blankEvidence = measured.blankEvidence
            slice.ocrFailed = measured.ocrFailed
            return (slice, boxes, crossed, elsewhere, strokes, clock)
        }
        for (task, result) in zip(tasks, done) where result.boxes.contains(where: { $0 != nil }) {
            results[task.scan].slices[task.slice] = result.slice
            results[task.scan].clock.merge(result.clock)
            leftOut.places[.init(scan: task.scan, side: task.page.side)] = result.boxes.compactMap { $0 }
            if !result.strokes.isEmpty { leftOut.strokes[.init(scan: task.scan, side: task.page.side)] = result.strokes }
        }
        leftOut.marks = marks.indices.compactMap { m in
            let scans = Set(zip(tasks, done).filter { $0.1.boxes[m] != nil }.map { scanNumbers[$0.0.scan] }).sorted()
            guard !scans.isEmpty else { return nil }
            var mark = LeftOutMark(edge: .foot, size: marks[m].size, darkness: marks[m].darkness, scans: scans)
            mark.model = marks[m]
            return mark
        }
        for m in marks.indices {
            func stays(_ reason: KeptLightMark.Reason, _ boxes: [Rect2I?]) -> KeptLightMark? {
                named((reason, marks[m].size, zip(tasks, boxes).compactMap { task, box in
                    box.map { .init(scan: scanNumbers[task.scan], side: task.page.side, box: $0) }
                }, nil))
            }
            leftOut.kept += [stays(.inkRunsIn, done.map { $0.crossed[m] }), stays(.standsElsewhere, done.map { $0.elsewhere[m] })].compactMap { $0 }
        }
        return leftOut
    }
}

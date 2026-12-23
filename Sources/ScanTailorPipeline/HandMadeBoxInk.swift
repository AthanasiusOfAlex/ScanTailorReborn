import Foundation
import ScanTailorContracts
import ScanTailorCore

// Measures what a content box made by hand leaves out. The detector's rejected clusters are measured against its own box, so
// on such a page the loss guard has nothing else to go by.

/// The size of print, in units of the body's core height (the height of a lower-case letter).
public enum PrintSize {
    /// Print is from this height...
    public static let minHeight = 0.6
    /// ...to this height...
    public static let maxHeight = 6.0
    /// ...and from this width.
    public static let minWidth = 0.4
    /// Something taller is a block of print from this width.
    public static let blockMinWidth = 2.5
    /// A piece of type (a letter, a figure, letters run together) is at most this tall: 99 % of the print-sized pieces
    /// drawn on torrell.2015, anscombe.1963 and long.2015, where capitals and ascenders reach 1.8.
    public static let lineHeight = 1.9

    /// The body's core height for a page side, in pixels: that side's, else the median of the sides; a value outside
    /// 0.03 to 0.12 in (or none) gives 0.06 in.
    public static func coreHeight(of model: RunningHeaderModel?, side: MarginHarmonizer.PageSide, dpi: Int) -> Double {
        let dpi = Double(dpi)
        let sides = model?.sides ?? []
        let known = sides.compactMap(\.bodyCoreHeightPixels).filter { $0 != 0 }
        var value = sides.first { $0.side == side && ($0.bodyCoreHeightPixels ?? 0) != 0 }?.bodyCoreHeightPixels
        if value == nil, !known.isEmpty { value = known.sorted()[known.count / 2] }
        guard let value, 0.03 * dpi <= value, value <= 0.12 * dpi else { return 0.06 * dpi }
        return value
    }

    /// Whether a box has the size of print for a core height `core`: a line's worth of type, or a block taller than that
    /// and wide enough to be more than a rule.
    public static func contains(_ r: Rect2I, core: Double) -> Bool {
        let w = Double(r.width), h = Double(r.height)
        return (minHeight * core <= h && h <= maxHeight * core && w >= minWidth * core)
            || (h > maxHeight * core && w >= blockMinWidth * core)
    }

    /// Whether a box is that of one stroke of print, narrower than ``contains(_:core:)`` asks for: a lone "l" or "1".
    public static func isLoneStroke(_ r: Rect2I, core: Double, dpi: Double) -> Bool {
        let h = Double(r.height)
        return r.height > 4 * r.width && Double(r.width) >= 0.015 * dpi && minHeight * core <= h && h <= maxHeight * core
    }
}

/// The ink of a cleaned page that its hand-made content box cuts or leaves out, and so is not drawn.
public struct HandMadeBoxInk: Sendable, Equatable, Codable {
    /// Pieces of ink at one side of the box.
    public struct Pieces: Sendable, Equatable, Codable {
        public var count: Int
        /// Bounding box of the largest piece (the whole piece, also what of it lies in the box), in the frame of the box.
        public var largest: Rect2I

        public init(count: Int, largest: Rect2I) {
            self.count = count
            self.largest = largest
        }
    }

    /// The pieces by the side of the box; a side without any is `nil`.
    public struct Sides: Sendable, Equatable, Codable {
        public var top: Pieces?
        public var bottom: Pieces?
        public var left: Pieces?
        public var right: Pieces?

        public init(top: Pieces? = nil, bottom: Pieces? = nil, left: Pieces? = nil, right: Pieces? = nil) {
            self.top = top
            self.bottom = bottom
            self.left = left
            self.right = right
        }

        /// The sides that have pieces, in the order top, bottom, left, right.
        public var all: [(side: Side, pieces: Pieces)] {
            Side.allCases.compactMap { side in self[side].map { (side, $0) } }
        }

        /// The side with the largest piece of all (`nil` when there are no pieces).
        public var largest: (side: Side, box: Rect2I)? {
            let all = all.map { (side: $0.side, box: $0.pieces.largest) }
            guard let first = all.first else { return nil }
            return all.dropFirst().reduce(first) { $1.box.area > $0.box.area ? $1 : $0 }
        }

        subscript(side: Side) -> Pieces? {
            get {
                switch side {
                case .top: top
                case .bottom: bottom
                case .left: left
                case .right: right
                }
            }
            set {
                switch side {
                case .top: top = newValue
                case .bottom: bottom = newValue
                case .left: left = newValue
                case .right: right = newValue
                }
            }
        }

        mutating func add(_ box: Rect2I, at side: Side) {
            guard let old = self[side] else {
                self[side] = Pieces(count: 1, largest: box)
                return
            }
            self[side] = Pieces(count: old.count + 1, largest: box.area > old.largest.area ? box : old.largest)
        }
    }

    public enum Side: String, Sendable, CaseIterable {
        case top, bottom, left, right

        /// The side of `box` that a piece not wholly inside it lies on: left or right when it lies wholly beside the box
        /// and shares rows with it, else the side it sticks out of most (ties in the order of the cases).
        public init(of r: Rect2I, from box: Rect2I) {
            if r.maxY > box.minY && r.minY < box.maxY {
                if r.maxX <= box.minX { self = .left; return }
                if r.minX >= box.maxX { self = .right; return }
            }
            let overhangs: [(side: Side, pixels: Int)] = [
                (.top, box.minY - r.minY), (.bottom, r.maxY - box.maxY), (.left, box.minX - r.minX), (.right, r.maxX - box.maxX),
            ]
            self = overhangs.dropFirst().reduce(overhangs[0]) { $1.pixels > $0.pixels ? $1 : $0 }.side
        }

        /// Where a piece outside the box lies, in words: "above", "below", "left", "right".
        public var place: String {
            switch self {
            case .top: "above"
            case .bottom: "below"
            case .left, .right: rawValue
            }
        }
    }

    /// Connected pieces with ink inside and outside the box (`nil` when there are none), each counted once, at the side
    /// where most of its ink outside lies.
    public var cut: Sides?
    /// Connected pieces of print size wholly outside the box (`nil` when there are none).
    public var outside: Sides?
    /// The box widened to hold the cut pieces, those taller than print left aside (`nil` when nothing is to be widened).
    public var widenedBox: Rect2I?
    /// Of the pieces in ``outside``, the largest no taller than a line of text (``PrintSize/lineHeight``): the one to look
    /// at first, as the largest of all is most often a shadow (`nil` when none is that low).
    public var largestOutsideOfLineHeight: Rect2I?

    public init(cut: Sides? = nil, outside: Sides? = nil, widenedBox: Rect2I? = nil, largestOutsideOfLineHeight: Rect2I? = nil) {
        self.cut = cut
        self.outside = outside
        self.widenedBox = widenedBox
        self.largestOutsideOfLineHeight = largestOutsideOfLineHeight
    }
}

extension HandMadeBoxInk {
    /// A piece counts as cut when it has at least this much ink outside the box: pixels at 600 DPI, the size under which
    /// the detector calls a component a dither crumb...
    static let minimumCutInk = 20
    /// ...and reaches at least this far past the edge: pixels at 600 DPI, one pixel of a 300 DPI page. The tail of a
    /// semicolon that crosses the edge by one row (4 px of ink, torrell.2015 p7) is not missed on the page; the foot of
    /// the "p" beside it (13 rows, 195 px) and the tail of a comma (3 rows, 21 px, p11) are.
    static let minimumCutDepth = 2

    /// Measures the ink of a cleaned page against its hand-made box.
    /// - Parameters:
    ///   - bitmap: The cleaned page, in the frame of the box, without the ink erased by hand.
    ///   - core: The body's core height in pixels (``PrintSize/coreHeight(of:side:dpi:)``).
    ///   - rejected: The clusters the detector left out on the page. A long piece outside the box in one that a rule
    ///     named a crease, a border line or leaf edges is not counted.
    static func measure(
        _ bitmap: borrowing BinaryBitmap, box: Rect2I, core: Double, dpi: Int, rejected: [ContentBoxDetector.RejectedCluster] = []
    ) -> HandMadeBoxInk {
        let scale = Double(dpi) / 600
        let streaks = rejected.filter { [.creaseSliver, .borderLine, .edgeStack].contains($0.reason) }.map(\.box)
        var cut = Sides(), outside = Sides()
        var widened = box
        var low: Rect2I?
        for piece in InkPieces.reachingOutside(box, of: bitmap) {
            let r = piece.box
            guard piece.inside > 0 else {
                let isStreak = r.height >= 3 * r.width && streaks.contains { $0.intersection(r) == r }
                if !isStreak, PrintSize.contains(r, core: core) || PrintSize.isLoneStroke(r, core: core, dpi: Double(dpi)) {
                    outside.add(r, at: Side(of: r, from: box))
                    if Double(r.height) <= PrintSize.lineHeight * core, r.area > low?.area ?? 0 { low = r }
                }
                continue
            }
            if Double(r.height) <= PrintSize.maxHeight * core { widened = widened.union(r) }
            let sides: [(side: Side, ink: Int, depth: Int)] = [
                (.top, piece.above, box.minY - r.minY), (.bottom, piece.below, r.maxY - box.maxY),
                (.left, piece.left, box.minX - r.minX), (.right, piece.right, r.maxX - box.maxX),
            ]
            let most = sides.dropFirst().reduce(sides[0]) { $1.ink > $0.ink ? $1 : $0 }
            if Double(piece.outside) >= Double(minimumCutInk) * scale * scale, Double(most.depth) >= Double(minimumCutDepth) * scale {
                cut.add(r, at: most.side)
            }
        }
        let isCut = !cut.all.isEmpty
        return HandMadeBoxInk(
            cut: isCut ? cut : nil, outside: outside.all.isEmpty ? nil : outside, widenedBox: isCut && widened != box ? widened : nil,
            largestOutsideOfLineHeight: low
        )
    }
}

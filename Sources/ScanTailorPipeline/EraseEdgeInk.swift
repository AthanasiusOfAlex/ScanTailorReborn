import ScanTailorContracts
import ScanTailorCore

/// The pieces of ink that the edges of a page's `erase` rectangles cut: a part of each is erased, the rest is drawn.
public struct EraseEdgeInk: Sendable, Equatable, Codable {
    /// How many connected pieces are cut.
    public var count: Int
    /// Bounding box of the largest of them (the whole piece, as it was before the erasure), in the frame of the rectangles
    /// (`nil` when none is cut).
    public var largest: Rect2I?
    /// The largest no taller than a line of text (``PrintSize/lineHeight``; `nil` when none is that low).
    public var largestOfLineHeight: Rect2I?

    public init(count: Int = 0, largest: Rect2I? = nil, largestOfLineHeight: Rect2I? = nil) {
        self.count = count
        self.largest = largest
        self.largestOfLineHeight = largestOfLineHeight
    }

    /// The measure of the cut pieces `boxes` for a core height of `core` pixels (``PrintSize/coreHeight(of:side:dpi:)``),
    /// which the pipeline knows only after the erasure.
    init(cutting boxes: [Rect2I], core: Double) {
        func largest(_ boxes: [Rect2I]) -> Rect2I? {
            boxes.reduce(nil) { best, box in best.map { box.area > $0.area ? box : $0 } ?? box }
        }
        self.init(
            count: boxes.count, largest: largest(boxes),
            largestOfLineHeight: largest(boxes.filter { Double($0.height) <= PrintSize.lineHeight * core })
        )
    }

    /// The boxes of the connected pieces of `bitmap` (the page before the erasure) that the edge of the union of `rects`
    /// cuts. As for the edge of a hand-made box, stray pixels are no cut: the smaller of the two parts must hold at least
    /// ``HandMadeBoxInk/minimumCutInk`` px and measure ``HandMadeBoxInk/minimumCutDepth`` px both ways.
    static func pieces(cutBy rects: [Rect2I], of bitmap: borrowing BinaryBitmap, dpi: Int) -> [Rect2I] {
        let scale = Double(dpi) / 600
        return InkPieces.divided(by: rects, of: bitmap).filter { piece in
            let part = piece.inside.ink <= piece.outside.ink ? piece.inside : piece.outside
            return Double(part.ink) >= Double(HandMadeBoxInk.minimumCutInk) * scale * scale
                && Double(min(part.box.width, part.box.height)) >= Double(HandMadeBoxInk.minimumCutDepth) * scale
        }.map(\.box)
    }
}

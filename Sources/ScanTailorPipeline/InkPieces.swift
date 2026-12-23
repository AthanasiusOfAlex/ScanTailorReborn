import ScanTailorContracts

/// What is added up over the runs of black pixels of a connected piece of ink.
protocol InkMeasure {
    mutating func add(_ other: Self)
}

/// The connected pieces of ink of a page (8-connected), measured against a box or against rectangles in one pass over the
/// rows.
struct InkPieces {
    /// A piece measured against a box.
    struct Piece: InkMeasure {
        var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
        /// Black pixels inside the box, and outside it by side: above and below its rows, else left and right of it.
        var inside = 0, above = 0, below = 0, left = 0, right = 0
        var box: Rect2I { Rect2I(minX: minX, minY: minY, maxX: maxX, maxY: maxY) }
        var outside: Int { above + below + left + right }

        mutating func add(_ other: Piece) {
            minX = min(minX, other.minX); minY = min(minY, other.minY)
            maxX = max(maxX, other.maxX); maxY = max(maxY, other.maxY)
            inside += other.inside; above += other.above; below += other.below
            left += other.left; right += other.right
        }
    }

    /// Ink with its bounds; without ink the bounds mean nothing.
    struct Part: InkMeasure {
        var ink = 0
        var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
        var box: Rect2I { Rect2I(minX: minX, minY: minY, maxX: maxX, maxY: maxY) }

        /// Black pixels from `start` up to `end` in row `y`.
        mutating func add(row y: Int, from start: Int, to end: Int) {
            guard end > start else { return }
            add(Part(ink: end - start, minX: start, minY: y, maxX: end, maxY: y + 1))
        }

        mutating func add(_ other: Part) {
            ink += other.ink
            minX = min(minX, other.minX); minY = min(minY, other.minY)
            maxX = max(maxX, other.maxX); maxY = max(maxY, other.maxY)
        }
    }

    /// A piece divided by the edges of rectangles.
    struct Divided: InkMeasure {
        var inside = Part(), outside = Part()
        var box: Rect2I { inside.ink == 0 ? outside.box : outside.ink == 0 ? inside.box : inside.box.union(outside.box) }

        mutating func add(_ other: Divided) {
            inside.add(other.inside)
            outside.add(other.outside)
        }
    }

    /// The pieces that have ink outside `box`, in the order of their first row.
    static func reachingOutside(_ box: Rect2I, of bitmap: borrowing BinaryBitmap) -> [Piece] {
        pieces(of: bitmap) { y, x, end in
            var piece = Piece(minX: x, minY: y, maxX: end, maxY: y + 1)
            if y < box.minY {
                piece.above = end - x
            } else if y >= box.maxY {
                piece.below = end - x
            } else {
                piece.left = max(0, min(end, box.minX) - x)
                piece.right = max(0, end - max(x, box.maxX))
                piece.inside = end - x - piece.left - piece.right
            }
            return piece
        }.filter { $0.outside > 0 }
    }

    /// The pieces that have ink inside the union of `rects` and outside it, in the order of their first row.
    static func divided(by rects: [Rect2I], of bitmap: borrowing BinaryBitmap) -> [Divided] {
        measured(against: rects, of: bitmap).filter { $0.inside.ink > 0 && $0.outside.ink > 0 }
    }

    /// Every piece, its ink inside the union of `rects` and outside it told apart, in the order of their first row.
    static func measured(against rects: [Rect2I], of bitmap: borrowing BinaryBitmap) -> [Divided] {
        let rects = rects.filter { !$0.isEmpty }.sorted { $0.minX < $1.minX }
        return pieces(of: bitmap) { y, start, end in
            var piece = Divided()
            var x = start   // The pixels before it are counted.
            for r in rects where r.minY <= y && y < r.maxY && r.minX < end && r.maxX > x {
                piece.outside.add(row: y, from: x, to: r.minX)
                piece.inside.add(row: y, from: max(x, r.minX), to: min(end, r.maxX))
                x = min(end, r.maxX)
            }
            piece.outside.add(row: y, from: x, to: end)
            return piece
        }
    }

    /// Every connected piece, in the order of its first row: the sum of what `measure` gives for its runs of black pixels
    /// (the row, the first pixel, the one after the last).
    private static func pieces<Measure: InkMeasure>(
        of bitmap: borrowing BinaryBitmap, measure: (_ y: Int, _ start: Int, _ end: Int) -> Measure
    ) -> [Measure] {
        let width = bitmap.width, height = bitmap.height, wordsPerRow = bitmap.wordsPerRow
        // Runs of black pixels, joined to those they touch in the row above (union-find; the root has the lowest index).
        var parent: [Int32] = []
        var pieces: [Measure] = []
        func root(_ i: Int, _ parent: inout [Int32]) -> Int {
            var i = i
            while Int(parent[i]) != i {
                parent[i] = parent[Int(parent[i])]
                i = Int(parent[i])
            }
            return i
        }
        var above: [(start: Int, end: Int, id: Int)] = [], row: [(start: Int, end: Int, id: Int)] = []
        bitmap.withUnsafeWords { words in
            for y in 0..<height {
                row.removeAll(keepingCapacity: true)
                let base = y * wordsPerRow
                /// The first pixel from `x` on that is black (or white), `width` when there is none.
                func next(black: Bool, from x: Int) -> Int {
                    var column = x >> 6
                    guard column < wordsPerRow else { return width }
                    var word = (black ? words[base + column] : ~words[base + column]) & (~UInt64(0) >> UInt64(x & 63))
                    while word == 0 {
                        column += 1
                        guard column < wordsPerRow else { return width }
                        word = black ? words[base + column] : ~words[base + column]
                    }
                    return min(width, column << 6 + word.leadingZeroBitCount)
                }
                var x = next(black: true, from: 0)
                var first = 0
                while x < width {
                    let end = next(black: false, from: x)
                    let piece = measure(y, x, end)
                    var id = -1
                    while first < above.count, above[first].end < x { first += 1 }
                    var k = first
                    while k < above.count, above[k].start <= end {
                        let other = root(above[k].id, &parent)
                        if id < 0 {
                            id = other
                            pieces[id].add(piece)
                        } else if other != id {
                            let (low, high) = (min(id, other), max(id, other))
                            pieces[low].add(pieces[high])
                            parent[high] = Int32(low)
                            id = low
                        }
                        k += 1
                    }
                    if id < 0 {
                        id = pieces.count
                        parent.append(Int32(id))
                        pieces.append(piece)
                    }
                    row.append((x, end, id))
                    x = next(black: true, from: end)
                }
                swap(&above, &row)
            }
        }
        return pieces.indices.filter { Int(parent[$0]) == $0 }.map { pieces[$0] }
    }
}

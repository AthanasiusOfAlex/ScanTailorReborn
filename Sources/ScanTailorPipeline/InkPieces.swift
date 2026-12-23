import ScanTailorContracts

/// The connected pieces of ink of a page (8-connected), measured against a box in one pass over the rows.
struct InkPieces {
    struct Piece {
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

    /// The pieces that have ink outside `box`, in the order of their first row.
    static func reachingOutside(_ box: Rect2I, of bitmap: borrowing BinaryBitmap) -> [Piece] {
        let width = bitmap.width, height = bitmap.height, wordsPerRow = bitmap.wordsPerRow
        // Runs of black pixels, joined to those they touch in the row above (union-find; the root has the lowest index).
        var parent: [Int32] = []
        var pieces: [Piece] = []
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
        return pieces.indices.filter { Int(parent[$0]) == $0 && pieces[$0].outside > 0 }.map { pieces[$0] }
    }
}

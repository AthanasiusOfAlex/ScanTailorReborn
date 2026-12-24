import ScanTailorContracts

/// The connected pieces of ink of a bitmap, kept as runs of black pixels that know their piece.
struct InkRuns {
    /// Black pixels `start..<end` of row `y`.
    struct Run {
        var y: Int32
        var start: Int32
        var end: Int32
        var piece: Int32
    }

    struct Piece {
        var minX: Int, minY: Int, maxX: Int, maxY: Int
        /// Black pixels.
        var ink: Int
        /// Runs of black pixels, one row each.
        var runs = 1
        /// Black pixels that stand right under a black pixel.
        var covered = 0

        var width: Int { maxX - minX }
        var height: Int { maxY - minY }

        /// Mean width of the strokes: twice the ink over the length of the contour (π/4 of its pixel edges).
        var strokeWidth: Double {
            let edges = 2 * runs + 2 * (ink - covered)
            return 2 * Double(ink) / (Double(edges) * .pi / 4)
        }

        fileprivate mutating func add(_ other: Piece) {
            minX = min(minX, other.minX); minY = min(minY, other.minY)
            maxX = max(maxX, other.maxX); maxY = max(maxY, other.maxY)
            ink += other.ink; runs += other.runs; covered += other.covered
        }
    }

    /// The runs, row by row from left to right.
    private(set) var runs: [Run] = []
    private(set) var pieces: [Piece] = []
    /// Index of the first run of every row, and the number of runs at the end.
    private var firstRun: [Int] = []

    /// - Parameter diagonal: Whether pixels that touch at a corner belong together. That is so for ink; the paper around it,
    ///   the ink of the inverted page, holds together over the sides of its pixels only.
    init(_ bitmap: borrowing BinaryBitmap, diagonal: Bool = true) {
        let reach = diagonal ? 0 : 1
        let width = bitmap.width, height = bitmap.height, wordsPerRow = bitmap.wordsPerRow
        var parent: [Int32] = []
        func root(_ i: Int32) -> Int32 {
            var i = i
            while parent[Int(i)] != i {
                parent[Int(i)] = parent[Int(parent[Int(i)])]
                i = parent[Int(i)]
            }
            return i
        }
        firstRun.reserveCapacity(height + 1)
        bitmap.withUnsafeWords { words in
            var above = 0..<0
            for y in 0..<height {
                let rowStart = runs.count
                firstRun.append(rowStart)
                let base = y * wordsPerRow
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
                var first = above.lowerBound
                while x < width {
                    let end = next(black: false, from: x)
                    var piece = Piece(minX: x, minY: y, maxX: end, maxY: y + 1, ink: end - x)
                    var id: Int32 = -1
                    while first < above.upperBound, Int(runs[first].end) < x + reach { first += 1 }
                    var k = first
                    while k < above.upperBound, Int(runs[k].start) <= end - reach {
                        piece.covered += max(0, min(end, Int(runs[k].end)) - max(x, Int(runs[k].start)))
                        let other = root(runs[k].piece)
                        if id < 0 {
                            id = other
                        } else if other != id {
                            let low = min(id, other), high = max(id, other)
                            pieces[Int(low)].add(pieces[Int(high)])
                            parent[Int(high)] = low
                            id = low
                        }
                        k += 1
                    }
                    if id < 0 {
                        id = Int32(pieces.count)
                        parent.append(id)
                        pieces.append(piece)
                    } else {
                        pieces[Int(id)].add(piece)
                    }
                    runs.append(Run(y: Int32(y), start: Int32(x), end: Int32(end), piece: id))
                    x = next(black: true, from: end)
                }
                above = rowStart..<runs.count
            }
        }
        firstRun.append(runs.count)

        // Number the pieces without gaps, in the order of their first run.
        var number = [Int32](repeating: -1, count: pieces.count)
        var kept: [Piece] = []
        for i in pieces.indices where parent[i] == Int32(i) {
            number[i] = Int32(kept.count)
            kept.append(pieces[i])
        }
        for i in runs.indices { runs[i].piece = number[Int(root(runs[i].piece))] }
        pieces = kept
    }

    /// The runs of row `y`.
    func runs(inRow y: Int) -> ArraySlice<Run> { runs[firstRun[y]..<firstRun[y + 1]] }

    /// The piece that has the pixel, `nil` on paper.
    func piece(atX x: Int, y: Int) -> Int? {
        var low = firstRun[y], high = firstRun[y + 1]
        while low < high {
            let middle = (low + high) / 2
            if Int(runs[middle].end) <= x { low = middle + 1 } else { high = middle }
        }
        guard low < firstRun[y + 1], Int(runs[low].start) <= x else { return nil }
        return Int(runs[low].piece)
    }
}

extension BinaryBitmap {
    /// Calls `body` with every word that holds pixels of `run`, and the mask of those pixels in it.
    static func forEachWord(of run: InkRuns.Run, wordsPerRow: Int, _ body: (_ index: Int, _ mask: UInt64) -> Void) {
        let start = Int(run.start), last = Int(run.end) - 1, base = Int(run.y) * wordsPerRow
        for column in (start >> 6)...(last >> 6) {
            var mask = ~UInt64(0)
            if column == start >> 6 { mask &= ~UInt64(0) >> UInt64(start & 63) }
            if column == last >> 6 { mask &= ~UInt64(0) << UInt64(63 - (last & 63)) }
            body(base + column, mask)
        }
    }
}

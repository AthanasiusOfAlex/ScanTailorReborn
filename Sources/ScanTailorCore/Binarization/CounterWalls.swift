import ScanTailorContracts

extension CounterOpener {
    /// How much lighter than its rim (of 255 between ink and paper) the middle of an opening has to be to count as one of
    /// its own: a pit in the noise is not walled off.
    private static let leastDepth = 2

    /// The ink of `lost` that has to stay so that the opening breaks no wall: with it, every piece of ink of `page` stays
    /// in one piece, and no opening of `page` runs into another (the eye of an "e" into the paper beside it).
    ///
    /// The pixels of `lost` are opened from the lightest to the darkest, each only as long as it cuts no ink off and joins
    /// no two openings. What cannot go at the end is a line one pixel wide along the darkest ink between two openings,
    /// which is where the stroke is: a filled eye comes out with its wall around it. The line is widened to three pixels
    /// where it may be.
    /// - Parameters:
    ///   - lost: Ink of `page` that is to be taken away.
    ///   - tone: How light every pixel is between the ink around it (0) and white (255).
    static func walls(in lost: borrowing BinaryBitmap, of page: borrowing BinaryBitmap, tone: [UInt8]) -> BinaryBitmap {
        let width = lost.width, height = lost.height
        var result = BinaryBitmap(width: width, height: height)
        let pieces = InkRuns(lost), paper = InkRuns(page.inverted(), diagonal: false)
        var runs = [[Int32]](repeating: [], count: pieces.pieces.count)
        for (i, run) in pieces.runs.enumerated() { runs[Int(run.piece)].append(Int32(i)) }

        // The piece in hand with a rim around it: 0 is ink that stays, -1 ink of the piece, else the number of an opening.
        var cells: [Int32] = [], light: [UInt8] = []
        var openings = Openings()
        var numbers: [Int32: Int32] = [:]
        var queue = [[Int32]](repeating: [], count: 256)
        for (k, piece) in pieces.pieces.enumerated() {
            let x0 = piece.minX - 2, y0 = piece.minY - 2, w = piece.width + 4, h = piece.height + 4
            cells.removeAll(keepingCapacity: true); cells.append(contentsOf: repeatElement(0, count: w * h))
            light.removeAll(keepingCapacity: true); light.append(contentsOf: repeatElement(0, count: w * h))
            openings.removeAll()
            numbers.removeAll(keepingCapacity: true)
            var top = 0
            for i in runs[k] {
                let run = pieces.runs[Int(i)]
                for x in Int(run.start)..<Int(run.end) {
                    let c = (Int(run.y) - y0) * w + x - x0, t = tone[Int(run.y) * width + x]
                    cells[c] = -1
                    light[c] = t
                    queue[Int(t)].append(Int32(c))
                    top = max(top, Int(t))
                }
            }
            for i in runs[k] {
                let run = pieces.runs[Int(i)]
                for y in (Int(run.y) - 1)...(Int(run.y) + 1) {
                    for x in (Int(run.start) - 1)...Int(run.end) {
                        let c = (y - y0) * w + x - x0
                        guard cells[c] == 0 else { continue }
                        var opening: Int32 = -1    // beyond the page
                        if x >= 0, y >= 0, x < width, y < height {
                            guard let p = paper.piece(atX: x, y: y) else { continue }
                            opening = Int32(p)
                        }
                        if numbers[opening] == nil { numbers[opening] = openings.add(peak: 255, isOfPage: true) }
                        cells[c] = numbers[opening] ?? 0
                    }
                }
            }

            // Once around a pixel; those at the odd places share a side with it.
            let ring = [-w - 1, -w, -w + 1, 1, w + 1, w, w - 1, -1]
            while top >= 0 {
                guard let next = queue[top].popLast() else { top -= 1; continue }
                let c = Int(next)
                guard cells[c] == -1, let opening = openings.opening(for: c, tone: light[c], ring: ring, in: cells) else { continue }
                cells[c] = opening
                // What the ink around it held back may go now.
                for step in ring where cells[c + step] == -1 {
                    let t = Int(light[c + step])
                    queue[t].append(Int32(c + step))
                    top = max(top, t)
                }
            }
            for i in runs[k] {
                let run = pieces.runs[Int(i)]
                for x in Int(run.start)..<Int(run.end) where cells[(Int(run.y) - y0) * w + x - x0] == -1 {
                    for v in max(0, Int(run.y) - 1)...min(height - 1, Int(run.y) + 1) {
                        for u in max(0, x - 1)...min(width - 1, x + 1) where lost[u, v] { result[u, v] = true }
                    }
                }
            }
        }
        return result
    }

    /// The openings around and in a piece of ink that is being taken away, and which of them have run into one.
    private struct Openings {
        private var parent: [Int32] = [0]
        /// The lightest tone of an opening.
        private var peak: [UInt8] = [0]
        /// Whether it was open on the page before.
        private var isOfPage = [false]

        mutating func removeAll() {
            parent.removeSubrange(1...)
            peak.removeSubrange(1...)
            isOfPage.removeSubrange(1...)
        }

        mutating func add(peak tone: UInt8, isOfPage flag: Bool) -> Int32 {
            parent.append(Int32(parent.count))
            peak.append(tone)
            isOfPage.append(flag)
            return Int32(parent.count - 1)
        }

        private mutating func root(_ i: Int32) -> Int32 {
            var i = i
            while parent[Int(i)] != i {
                parent[Int(i)] = parent[Int(parent[Int(i)])]
                i = parent[Int(i)]
            }
            return i
        }

        /// The opening that pixel `c` becomes a part of, `nil` when it has to stay ink: it would part the ink around it,
        /// join two openings, or it is all that is left of a piece.
        mutating func opening(for c: Int, tone: UInt8, ring: [Int], in cells: [Int32]) -> Int32? {
            guard let start = ring.indices.first(where: { cells[c + ring[$0]] <= 0 }) else { return nil }
            // The stretches of paper around the pixel that share a side with it, at most four.
            var found: (Int32, Int32, Int32, Int32) = (0, 0, 0, 0)
            var count = 0, isInStretch = false, touchesPaper = false
            for j in 1...8 {
                let place = (start + j) & 7, cell = cells[c + ring[place]]
                if cell <= 0 { isInStretch = false; continue }
                touchesPaper = true
                guard place & 1 == 1, !isInStretch else { continue }
                isInStretch = true
                let opening = root(cell)
                switch count {
                case 0: found.0 = opening
                case 1: found.1 = opening
                case 2: found.2 = opening
                default: found.3 = opening
                }
                count += 1
            }
            if !touchesPaper { return add(peak: tone, isOfPage: false) }
            if count == 0 { return nil }      // paper at a corner only
            if count == 1 { return found.0 }
            // Two stretches of one opening: the ink between them would be cut off. Two openings: they stay apart, but for a
            // pit in the noise.
            guard count == 2, found.0 != found.1 else { return nil }
            let a = Int(found.0), b = Int(found.1)
            guard !(isOfPage[a] && isOfPage[b]) else { return nil }
            let shallower = min(isOfPage[a] ? 255 : Int(peak[a]), isOfPage[b] ? 255 : Int(peak[b]))
            guard shallower - Int(tone) < leastDepth else { return nil }
            parent[b] = found.0
            peak[a] = max(peak[a], peak[b])
            isOfPage[a] = isOfPage[a] || isOfPage[b]
            return found.0
        }
    }
}

import ScanTailorContracts

/// Eyes and bays: which of the openings that filled in are closed off in the letter itself, and which ran shut.
///
/// An eye (of an "e", a "6") has ink all round. A bay (the two of an "s", the top of a "6", the gap between two letters)
/// is open to the paper, and on a soft scan its mouth is dark: opened up to there, it would come out as an eye, and the
/// "6" would read "8". The gray page tells the one from the other by the lightest way from the opening to the paper: out
/// of an eye it leads through a stroke, out of a bay through the mouth, which is lighter.
struct CounterBays {
    /// An opening is an eye when the darkest tone on its lightest way out, on the sharpened page, is below this much plus
    /// half the lightest tone of the opening (both of 255, between the ink around and white). On made-up letters of 6 to
    /// 12 pt this leaves a closed eye in 1 bay of 38, most of them in letters whose sharp form is all but closed, and
    /// takes 1 filled eye of 6 for a bay, which stays filled.
    static let eyeBase = 30.0
    static let eyeShare = 0.5
    /// A bay is opened to the paper where the darkest tone on its lightest way out is at least this light...
    static let mouthTone = 150
    /// ...and at most this much darker than the lightest tone of the bay: no stroke stands across it. Else it stays filled.
    static let mouthDepth = 20
    /// How far around an opening its way out is looked for, in strokes.
    static let reach = 4.0
    /// Paper of more square strokes than this is no opening of a letter, but the paper between letters that run together.
    static let largestOpening = 40.0

    let page: BinaryBitmap
    /// How light every pixel is between the ink around it (0) and white (255): as scanned, and on the sharpened page.
    let tone: [UInt8], sharpTone: [UInt8]
    let strokeWidth: Double
    /// The least size of an opening in pixels.
    let leastOpening: Int

    /// `taken` (ink of the page that is to be taken away) without the ink that fills a bay, or with that of its mouth.
    func settle(_ taken: consuming BinaryBitmap) -> BinaryBitmap {
        var taken = taken
        guard !taken.isEmpty else { return taken }
        let paper = InkRuns(page.subtracting(taken).inverted(), diagonal: false)
        var runs = [[Int32]](repeating: [], count: paper.pieces.count)
        var wasInk = [Int](repeating: 0, count: paper.pieces.count)
        var isOpen = paper.pieces.map {
            $0.minX == 0 || $0.minY == 0 || $0.maxX == page.width || $0.maxY == page.height
                || Double($0.ink) >= Self.largestOpening * strokeWidth * strokeWidth
        }
        taken.withUnsafeWords { words in
            for (i, run) in paper.runs.enumerated() where !isOpen[Int(run.piece)] {
                runs[Int(run.piece)].append(Int32(i))
                BinaryBitmap.forEachWord(of: run, wordsPerRow: page.wordsPerRow) { wasInk[Int(run.piece)] += (words[$0] & $1).nonzeroBitCount }
            }
        }
        var search = Search()
        for k in paper.pieces.indices where wasInk[k] > 0 {
            let isPit = wasInk[k] == paper.pieces[k].ink && paper.pieces[k].ink < leastOpening
            var peak = 0
            for i in runs[k] {
                let run = paper.runs[Int(i)]
                for x in Int(run.start)..<Int(run.end) { peak = max(peak, page[x, Int(run.y)] ? Int(tone[Int(run.y) * page.width + x]) : 254) }
            }
            peak = min(peak, 254)
            if !isPit {
                let limit = Int((Self.eyeBase + Self.eyeShare * Double(peak)).rounded(.up))
                guard search.wayOut(of: k, in: paper, runs: runs[k], isOpen: isOpen, page: page, light: sharpTone, least: limit, reach: reachPixels) != nil else { continue }
                let mouth = max(Self.mouthTone, peak - Self.mouthDepth)
                // An opening that shows on the page keeps its wall, whatever it is: an "e" whose eye was cut would read "c".
                if wasInk[k] == paper.pieces[k].ink, let way = search.wayOut(of: k, in: paper, runs: runs[k], isOpen: isOpen, page: page, light: tone, least: mouth, passes: false, reach: reachPixels) {
                    cut(way, least: mouth, into: &taken)
                    isOpen[k] = true
                    continue
                }
            }
            for i in runs[k] {
                BinaryBitmap.forEachWord(of: paper.runs[Int(i)], wordsPerRow: page.wordsPerRow) { taken.words[$0] &= ~$1 }
            }
        }
        return taken
    }

    private var reachPixels: Int { Int((Self.reach * strokeWidth).rounded(.up)) }

    /// Adds a way out to `taken`, widened to three pixels, so that it is still open at half the resolution, and to five
    /// where the ink beside it is light. Nothing comes apart by it.
    private func cut(_ way: [(x: Int, y: Int)], least: Int, into taken: inout BinaryBitmap) {
        for (x, y) in way { taken[x, y] = true }
        func isInk(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < page.width && y < page.height && page[x, y] && !taken[x, y] }
        let ring = [(-1, -1), (0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0)]
        for radius in 1...2 {
            for (x, y) in way {
                for v in (y - radius)...(y + radius) {
                    for u in (x - radius)...(x + radius) where isInk(u, v) && (radius == 1 || Int(tone[v * page.width + u]) >= least) {
                        // One stretch of paper around the pixel, and one of ink: taking it parts and joins nothing.
                        var changes = 0, sides = 0
                        for (i, step) in ring.enumerated() {
                            let here = isInk(u + step.0, v + step.1), next = ring[(i + 1) & 7]
                            if here != isInk(u + next.0, v + next.1) { changes += 1 }
                            if i & 1 == 1, !here { sides += 1 }
                        }
                        if changes == 2, sides > 0 { taken[u, v] = true }
                    }
                }
            }
        }
    }

    /// Looks for the lightest way from an opening to the paper.
    private struct Search {
        private var cells: [Int32] = []
        private var queue = [[Int32]](repeating: [], count: 256)

        /// The ink on the lightest way from opening `k` to open paper, from the paper inwards; `nil` when every way leads
        /// through ink darker than `least`.
        /// - Parameter passes: Whether the way may lead through another opening, or take its wall.
        mutating func wayOut(
            of k: Int, in paper: InkRuns, runs: [Int32], isOpen: [Bool], page: borrowing BinaryBitmap, light: [UInt8], least: Int,
            passes: Bool = true, reach: Int
        ) -> [(x: Int, y: Int)]? {
            let piece = paper.pieces[k], width = page.width
            let x0 = max(0, piece.minX - reach), x1 = min(width, piece.maxX + reach)
            let y0 = max(0, piece.minY - reach), y1 = min(page.height, piece.maxY + reach), w = x1 - x0
            // Where a pixel was reached from; -1: not yet, -2: it is of the opening.
            cells.removeAll(keepingCapacity: true)
            cells.append(contentsOf: repeatElement(-1, count: w * (y1 - y0)))
            var top = 255, done = [Int](repeating: 0, count: 256)
            defer { for t in queue.indices where !queue[t].isEmpty { queue[t].removeAll(keepingCapacity: true) } }
            for i in runs {
                let run = paper.runs[Int(i)]
                for x in Int(run.start)..<Int(run.end) {
                    let c = (Int(run.y) - y0) * w + x - x0
                    cells[c] = -2
                    queue[255].append(Int32(c))
                }
            }
            while top >= least {
                guard done[top] < queue[top].count else { top -= 1; continue }
                let c = Int(queue[top][done[top]])
                done[top] += 1
                let x = x0 + c % w, y = y0 + c / w
                for (u, v) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where u >= x0 && v >= y0 && u < x1 && v < y1 {
                    let d = (v - y0) * w + u - x0
                    guard cells[d] == -1 else { continue }
                    if let p = paper.piece(atX: u, y: v) {
                        if isOpen[p] {
                            var way: [(x: Int, y: Int)] = [], at = c
                            while cells[at] >= 0 {
                                way.append((x0 + at % w, y0 + at / w))
                                at = Int(cells[at])
                            }
                            return way
                        }
                        if !passes { continue }
                    } else if !passes, [(u + 1, v), (u - 1, v), (u, v + 1), (u, v - 1)].contains(where: { x, y in
                        paper.piece(atX: x, y: y).map { $0 != k && !isOpen[$0] } ?? false
                    }) {
                        continue    // the wall of another opening
                    }
                    cells[d] = Int32(c)
                    let t = page[u, v] ? Int(light[v * width + u]) : 255
                    queue[t].append(Int32(d))
                    top = max(top, t)
                }
            }
            return nil
        }
    }
}

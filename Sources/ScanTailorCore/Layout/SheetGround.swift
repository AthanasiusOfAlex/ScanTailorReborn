import ScanTailorContracts

/// How bright the ground of a scanned sheet is, measured on the source scan for the cover test (finding C5,
/// rulings R5 and R6).
///
/// The sheet is cut into a grid of about 40 blocks across its shorter side. A block's level is the 90th percentile of
/// its gray: on a page of text that is the paper, since type never fills a block, while on a cover with a dark,
/// coloured or cloth ground it is the ground itself (white type is too thin to reach the 90th percentile). The
/// levels are kept as histograms (64 bins of four gray levels) for the blocks inside a 12 % inset ("inner") and for
/// the ring between 3 % and 12 % from the edges, so that the cover test can compare them later with the book's own
/// paper brightness, which is known only once every scan is measured.
public struct SheetGround: Sendable, Equatable, Codable {
    /// The measure of one part of the sheet.
    public struct Region: Sendable, Equatable, Codable {
        /// Median of the inner blocks' levels.
        public var innerMedian: Double
        /// Histogram of the inner blocks' levels (64 bins of four gray levels).
        public var innerHistogram: [Int]
        /// Histogram of the ring's block levels.
        public var ringHistogram: [Int]

        public init(innerMedian: Double, innerHistogram: [Int], ringHistogram: [Int]) {
            self.innerMedian = innerMedian
            self.innerHistogram = innerHistogram
            self.ringHistogram = ringHistogram
        }

        /// Fraction of the inner blocks (or of the ring's, with `ring`) whose level is below `level`, in `[0, 1]`.
        public func fraction(below level: Double, ring: Bool) -> Double {
            let histogram = ring ? ringHistogram : innerHistogram
            let total = histogram.reduce(0, +)
            guard total > 0 else { return 0 }
            var count = 0.0
            for (bin, n) in histogram.enumerated() {
                let low = Double(bin * 4), high = Double(bin * 4 + 4)
                if high <= level {
                    count += Double(n)
                } else if low < level {
                    count += Double(n) * (level - low) / 4
                }
            }
            return count / Double(total)
        }
    }

    /// The whole sheet.
    public var whole: Region
    /// The left and right halves of a landscape scan (a spread); `nil` for a portrait scan.
    public var left: Region?
    public var right: Region?

    public init(whole: Region, left: Region? = nil, right: Region? = nil) {
        self.whole = whole
        self.left = left
        self.right = right
    }

    /// Measures `buffer`. A scan wider than 1.15 times its height is also measured half by half.
    public static func measure(_ buffer: borrowing GrayscaleBuffer) -> SheetGround {
        let w = buffer.width, h = buffer.height
        let whole = region(buffer, x0: 0, x1: w)
        guard w > h * 115 / 100 else { return SheetGround(whole: whole) }
        return SheetGround(whole: whole, left: region(buffer, x0: 0, x1: w / 2), right: region(buffer, x0: w / 2, x1: w))
    }

    /// The measure of the columns `x0 ..< x1` of `buffer`.
    static func region(_ buffer: borrowing GrayscaleBuffer, x0: Int, x1: Int) -> Region {
        let w = max(0, x1 - x0), h = buffer.height
        let side = max(2, min(w, h) / 40)
        let cols = w / side, rows = h / side
        var inner = [Int](repeating: 0, count: 64)
        var ring = [Int](repeating: 0, count: 64)
        guard cols > 0, rows > 0 else { return Region(innerMedian: 0, innerHistogram: inner, ringHistogram: ring) }
        // Within a block every pixel of a sparse grid is read: about 24 by 24 samples are enough for a percentile.
        let stride = max(1, side / 24)
        var levels: [Int] = []
        levels.reserveCapacity(cols * rows)
        var blockHistogram = [Int](repeating: 0, count: 64)
        buffer.withUnsafeBytes { raw in
            let px = raw.bindMemory(to: UInt8.self)
            for by in 0..<rows {
                for bx in 0..<cols {
                    for i in 0..<64 { blockHistogram[i] = 0 }
                    var samples = 0
                    var y = by * side
                    while y < (by + 1) * side {
                        let row = y * buffer.rowBytes + x0
                        var x = bx * side
                        while x < (bx + 1) * side {
                            blockHistogram[Int(px[row + x]) >> 2] += 1
                            samples += 1
                            x += stride
                        }
                        y += stride
                    }
                    // The 90th percentile: the bin where the count from the dark end passes 90 % of the samples.
                    let target = (samples * 9 + 9) / 10
                    var seen = 0
                    var level = 63
                    for bin in 0..<64 {
                        seen += blockHistogram[bin]
                        if seen >= target { level = bin; break }
                    }
                    levels.append(level)
                    let fy = min(Double(by) + 0.5, Double(rows - by) - 0.5) / Double(rows)
                    let fx = min(Double(bx) + 0.5, Double(cols - bx) - 0.5) / Double(cols)
                    let f = min(fx, fy)
                    if f >= 0.12 {
                        inner[level] += 1
                    } else if f >= 0.03 {
                        ring[level] += 1
                    }
                }
            }
        }
        // The median of the inner levels, at the middle of its bin.
        let total = inner.reduce(0, +)
        var median = 0.0
        if total > 0 {
            var seen = 0
            for bin in 0..<64 {
                seen += inner[bin]
                if seen * 2 >= total { median = Double(bin * 4) + 2; break }
            }
        }
        return Region(innerMedian: median, innerHistogram: inner, ringHistogram: ring)
    }
}

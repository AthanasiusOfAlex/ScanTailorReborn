import Foundation
import ScanTailorContracts

/// How dark the ink of a cleaned page is in the scan, near the head and the foot of the page: what the book-level
/// model of light marks (``RecurringLightMarks``) needs once the grey page is gone.
///
/// The page is divided into blocks of ``block`` pixels. A block's level is the darkest grey of its ink, as a share of
/// the paper around it: 0 is black, 254 is as light as the paper, ``noInk`` marks a block without ink.
struct EdgeInkGrey: Sendable, Equatable, Codable {
    /// The level of a block without ink.
    static let noInk: UInt8 = 255
    /// Share of the page's height recorded at the head and at the foot.
    static let bandShare = 0.12

    /// Side of a block in pixels (4 at 600 dpi).
    var block: Int
    /// Blocks in a row, and rows on the whole page.
    var columns: Int
    var rows: Int
    /// Rows recorded at the head, and as many at the foot.
    var bandRows: Int
    /// The levels of the two bands, row by row.
    var head: Data
    var foot: Data
    /// How dark the page's ink is as a rule: the median, over the squares of 32 px (at 600 dpi) that hold ink, of the
    /// darkest level in the square (`nil` on a page without ink).
    var typicalInk: Int?

    /// The level of a share of the paper's grey.
    static func level(_ share: Double) -> Int { Int((share * 254).rounded()) }

    /// The level of the block that holds the pixel (`x`, `y`); ``noInk`` outside the bands.
    func level(x: Int, y: Int) -> UInt8 {
        guard x >= 0, y >= 0 else { return Self.noInk }
        return level(column: x / block, row: y / block)
    }

    func level(column: Int, row: Int) -> UInt8 {
        guard column >= 0, column < columns, row >= 0, row < rows else { return Self.noInk }
        if row < bandRows { return head[head.startIndex + row * columns + column] }
        let footRow = row - (rows - bandRows)
        return footRow >= 0 ? foot[foot.startIndex + footRow * columns + column] : Self.noInk
    }

    /// Measures the ink of `cleaned` on `gray`, the page it was thresholded from.
    static func measure(_ cleaned: borrowing BinaryBitmap, gray: borrowing GrayscaleBuffer, dpi: Int) -> EdgeInkGrey? {
        guard cleaned.width == gray.width, cleaned.height == gray.height else { return nil }
        let width = gray.width, height = gray.height
        let scale = Double(max(72, dpi)) / 600
        let block = max(1, Int((4 * scale).rounded()))
        let columns = (width + block - 1) / block, rows = (height + block - 1) / block
        let bandRows = min(rows / 2, Int((Double(rows) * bandShare).rounded(.up)))
        guard bandRows > 0 else { return nil }

        // The page's paper: the commonest grey is the paper's on any page, the median of a sample tells it well enough.
        var histogram = [Int](repeating: 0, count: 256)
        for y in stride(from: 0, to: height, by: 8) {
            for x in stride(from: 0, to: width, by: 8) { histogram[Int(gray.pixels[y * width + x])] += 1 }
        }
        var paper = 255, seen = 0
        let half = histogram.reduce(0, +) / 2
        for (value, count) in histogram.enumerated() {
            seen += count
            if seen > half { paper = max(1, value); break }
        }

        /// The levels of the rows from `firstRow` on.
        func band(from firstRow: Int) -> Data {
            var darkest = [UInt8](repeating: 255, count: bandRows * columns)   // of the ink
            var hasInk = [Bool](repeating: false, count: bandRows * columns)
            var lightest = [UInt8](repeating: 0, count: bandRows * columns)    // of every pixel
            for y in (firstRow * block)..<min(height, (firstRow + bandRows) * block) {
                let line = (y / block - firstRow) * columns
                for x in 0..<width {
                    let value = gray.pixels[y * width + x], k = line + x / block
                    if value > lightest[k] { lightest[k] = value }
                    if cleaned[x, y] {
                        hasInk[k] = true
                        if value < darkest[k] { darkest[k] = value }
                    }
                }
            }
            // The paper around a block: the lightest pixel within 8 blocks, but not darker than 0.6 of the page's paper
            // (the middle of a wide black band is no paper).
            let reach = 8
            var across = lightest
            for row in 0..<bandRows {
                for column in 0..<columns {
                    var best: UInt8 = 0
                    for c in max(0, column - reach)...min(columns - 1, column + reach) { best = max(best, lightest[row * columns + c]) }
                    across[row * columns + column] = best
                }
            }
            var levels = Data(repeating: noInk, count: bandRows * columns)
            for row in 0..<bandRows {
                for column in 0..<columns where hasInk[row * columns + column] {
                    var best: UInt8 = 0
                    for r in max(0, row - reach)...min(bandRows - 1, row + reach) { best = max(best, across[r * columns + column]) }
                    let around = max(Double(best), 0.6 * Double(paper))
                    levels[row * columns + column] = UInt8(min(254, level(Double(darkest[row * columns + column]) / around)))
                }
            }
            return levels
        }

        // How dark the page's ink is as a rule.
        let side = max(1, Int((32 * scale).rounded()))
        var typical: [Int] = []
        let across = (width + side - 1) / side
        for top in stride(from: 0, to: height, by: side) {
            var darkest = [Int](repeating: 256, count: across), count = [Int](repeating: 0, count: across)
            for y in top..<min(height, top + side) {
                for x in 0..<width where cleaned[x, y] {
                    count[x / side] += 1
                    darkest[x / side] = min(darkest[x / side], Int(gray.pixels[y * width + x]))
                }
            }
            for k in 0..<across where count[k] * 50 >= side * side {
                typical.append(min(254, level(Double(darkest[k]) / Double(paper))))
            }
        }
        typical.sort()
        return EdgeInkGrey(
            block: block, columns: columns, rows: rows, bandRows: bandRows,
            head: band(from: 0), foot: band(from: rows - bandRows),
            typicalInk: typical.isEmpty ? nil : typical[typical.count / 2]
        )
    }
}

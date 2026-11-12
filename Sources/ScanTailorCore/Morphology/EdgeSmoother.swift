import Foundation
import ScanTailorContracts

extension BinaryMorphology {

    /// One cell of an edge rule, relative to the rule's origin: the colour the pixel must have for the rule to
    /// match, and whether a match flips it to the other colour.
    private struct RuleCell {
        let dx: Int
        let dy: Int
        let mustBeBlack: Bool
        let flips: Bool
    }

    /// Removes one-pixel bumps and fills one-pixel notches along straight edges of a thresholded page.
    ///
    /// A **bump** is a run of 1 to `maxRunLength` black pixels standing one pixel proud of a straight black edge,
    /// with white beside it and beyond it; it is erased. A **notch** is the same shape in white, cut one pixel
    /// into a straight black edge; it is filled. Both are tested in all four orientations. Bumps go first,
    /// shortest first, then notches, longest first, so that removing noise never creates a shape a later rule
    /// would misread.
    ///
    /// The straight edge must run on for the length of the run on each side, so a line one pixel thick, a serif
    /// tip or a dot is not a bump and is kept. Pixels outside the bitmap count as white.
    /// - Parameters:
    ///   - bitmap: Thresholded page (`1` = black ink).
    ///   - maxRunLength: Longest bump or notch that is repaired (default 3).
    /// - Returns: The smoothed bitmap.
    public static func smoothEdges(_ bitmap: borrowing BinaryBitmap, maxRunLength: Int = 3) -> BinaryBitmap {
        var result = copy bitmap
        let longest = max(1, maxRunLength)
        var match = ContiguousArray<UInt64>(repeating: 0, count: result.words.count)
        var rowHasMatch = [Bool](repeating: false, count: result.height)

        var rules: [[RuleCell]] = []
        for length in 1...longest { rules.append(bumpRule(length: length)) }
        for length in stride(from: longest, through: 1, by: -1) { rules.append(notchRule(length: length)) }

        for rule in rules {
            for quarterTurns in 0..<4 {
                apply(rotated(rule, quarterTurns: quarterTurns), to: &result, match: &match, rowHasMatch: &rowHasMatch)
            }
        }
        return result
    }

    // MARK: - Rules

    /// A bump of `length` pixels hanging below a horizontal edge: the edge row is black over the bump and over
    /// `length` pixels on each side, the bump's row is white on both sides, and the row below is white under the
    /// bump and one pixel beyond each end.
    private static func bumpRule(length: Int) -> [RuleCell] {
        let flank = length
        let span = length + 2 * flank
        var cells: [RuleCell] = []
        for x in 0..<span {
            cells.append(RuleCell(dx: x - flank, dy: -1, mustBeBlack: true, flips: false))
            let inBump = x >= flank && x < flank + length
            cells.append(RuleCell(dx: x - flank, dy: 0, mustBeBlack: inBump, flips: inBump))
        }
        for x in (flank - 1)..<(flank + length + 1) {
            cells.append(RuleCell(dx: x - flank, dy: 1, mustBeBlack: false, flips: false))
        }
        return cells
    }

    /// A notch of `length` pixels cut into the top of a horizontal edge: the face row is black for `length`
    /// pixels on each side of the notch, the row behind it is black throughout, and the row in front is white
    /// over the notch and one pixel beyond each end.
    private static func notchRule(length: Int) -> [RuleCell] {
        let flank = length
        let span = length + 2 * flank
        var cells: [RuleCell] = []
        for x in (flank - 1)..<(flank + length + 1) {
            cells.append(RuleCell(dx: x - flank, dy: -1, mustBeBlack: false, flips: false))
        }
        for x in 0..<span {
            let inNotch = x >= flank && x < flank + length
            cells.append(RuleCell(dx: x - flank, dy: 0, mustBeBlack: !inNotch, flips: inNotch))
            cells.append(RuleCell(dx: x - flank, dy: 1, mustBeBlack: true, flips: false))
        }
        return cells
    }

    /// Turns a rule clockwise by a number of quarter turns.
    private static func rotated(_ cells: [RuleCell], quarterTurns: Int) -> [RuleCell] {
        cells.map { cell in
            let (dx, dy): (Int, Int)
            switch quarterTurns & 3 {
            case 1: (dx, dy) = (-cell.dy, cell.dx)
            case 2: (dx, dy) = (-cell.dx, -cell.dy)
            case 3: (dx, dy) = (cell.dy, -cell.dx)
            default: (dx, dy) = (cell.dx, cell.dy)
            }
            return RuleCell(dx: dx, dy: dy, mustBeBlack: cell.mustBeBlack, flips: cell.flips)
        }
    }

    // MARK: - Shifting

    /// A copy of `bitmap` moved so that output pixel `(x, y)` is input pixel `(x + dx, y + dy)`; pixels that come
    /// from beyond the bitmap are white. `dx` must lie within ±63.
    static func shifted(_ bitmap: borrowing BinaryBitmap, dx: Int, dy: Int) -> BinaryBitmap {
        precondition(abs(dx) < 64, "Horizontal shifts are limited to one word")
        let height = bitmap.height
        let wordsPerRow = bitmap.wordsPerRow
        let trailingMask = bitmap.trailingWordMask
        var result = BinaryBitmap(width: bitmap.width, height: height)
        bitmap.withUnsafeWords { source in
            result.withUnsafeMutableWords { target in
                for y in 0..<height {
                    let sourceY = y + dy
                    guard sourceY >= 0 && sourceY < height else { continue }
                    let sourceBase = sourceY * wordsPerRow
                    let targetBase = y * wordsPerRow
                    for column in 0..<wordsPerRow {
                        target[targetBase + column] = shiftedWord(source, rowBase: sourceBase, wordsPerRow: wordsPerRow, column: column, dx: dx)
                    }
                    target[targetBase + wordsPerRow - 1] &= trailingMask
                }
            }
        }
        return result
    }

    // MARK: - Word-parallel matching

    /// Word `column` of a row shifted so that output pixel `x` is input pixel `x + dx` (white beyond the row).
    @inline(__always)
    private static func shiftedWord(
        _ words: UnsafeBufferPointer<UInt64>,
        rowBase: Int,
        wordsPerRow: Int,
        column: Int,
        dx: Int
    ) -> UInt64 {
        if dx == 0 { return words[rowBase + column] }
        if dx > 0 {
            let carry: UInt64 = column + 1 < wordsPerRow ? words[rowBase + column + 1] >> UInt64(64 - dx) : 0
            return (words[rowBase + column] << UInt64(dx)) | carry
        }
        let shift = UInt64(-dx)
        let carry: UInt64 = column > 0 ? words[rowBase + column - 1] << (64 - shift) : 0
        return (words[rowBase + column] >> shift) | carry
    }

    /// Finds every position where `cells` match the bitmap as it stands, then flips the marked pixels.
    private static func apply(
        _ cells: [RuleCell],
        to bitmap: inout BinaryBitmap,
        match: inout ContiguousArray<UInt64>,
        rowHasMatch: inout [Bool]
    ) {
        let height = bitmap.height
        let wordsPerRow = bitmap.wordsPerRow
        let trailingMask = bitmap.trailingWordMask
        var anyMatch = false

        bitmap.words.withUnsafeBufferPointer { words in
            match.withUnsafeMutableBufferPointer { m in
                for y in 0..<height {
                    let base = y * wordsPerRow
                    for column in 0..<wordsPerRow { m[base + column] = ~UInt64(0) }
                    var possible = true
                    for cell in cells {
                        let sourceY = y + cell.dy
                        if sourceY < 0 || sourceY >= height {
                            // Beyond the bitmap is white: a black cell cannot match, a white one always does.
                            if cell.mustBeBlack {
                                possible = false
                                break
                            }
                            continue
                        }
                        let sourceBase = sourceY * wordsPerRow
                        var alive: UInt64 = 0
                        if cell.mustBeBlack {
                            for column in 0..<wordsPerRow {
                                let value = m[base + column]
                                    & shiftedWord(words, rowBase: sourceBase, wordsPerRow: wordsPerRow, column: column, dx: cell.dx)
                                m[base + column] = value
                                alive |= value
                            }
                        } else {
                            for column in 0..<wordsPerRow {
                                let value = m[base + column]
                                    & ~shiftedWord(words, rowBase: sourceBase, wordsPerRow: wordsPerRow, column: column, dx: cell.dx)
                                m[base + column] = value
                                alive |= value
                            }
                        }
                        if alive == 0 {
                            possible = false
                            break
                        }
                    }
                    if possible {
                        m[base + wordsPerRow - 1] &= trailingMask
                        var alive: UInt64 = 0
                        for column in 0..<wordsPerRow { alive |= m[base + column] }
                        possible = alive != 0
                    }
                    if !possible {
                        for column in 0..<wordsPerRow { m[base + column] = 0 }
                    }
                    rowHasMatch[y] = possible
                    anyMatch = anyMatch || possible
                }
            }
        }
        guard anyMatch else { return }

        bitmap.words.withUnsafeMutableBufferPointer { words in
            match.withUnsafeBufferPointer { m in
                for cell in cells where cell.flips {
                    for y in 0..<height where rowHasMatch[y] {
                        let targetY = y + cell.dy
                        guard targetY >= 0 && targetY < height else { continue }
                        let matchBase = y * wordsPerRow
                        let targetBase = targetY * wordsPerRow
                        for column in 0..<wordsPerRow {
                            // The flipped pixel sits at `x + dx` for a match at `x`.
                            let bits = shiftedWord(m, rowBase: matchBase, wordsPerRow: wordsPerRow, column: column, dx: -cell.dx)
                            guard bits != 0 else { continue }
                            if cell.mustBeBlack {
                                words[targetBase + column] &= ~bits
                            } else {
                                words[targetBase + column] |= bits
                            }
                        }
                        words[targetBase + wordsPerRow - 1] &= trailingMask
                    }
                }
            }
        }
    }
}

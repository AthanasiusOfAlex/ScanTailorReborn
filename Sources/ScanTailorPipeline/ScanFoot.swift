import Foundation
import ScanTailorContracts

/// The ink at the foot of a scan as it came, before it is turned, flattened or cleaned: the picture that tells a mark put
/// on by a machine after the scan (``RecurringLightMarks``) from print. The first stands upright and at one place of the
/// scan to the pixel; print lies as the paper lay on the glass.
struct ScanFoot: Sendable, Equatable, Codable {
    /// Share of the height recorded, as in ``EdgeInkGrey``.
    static let bandShare = EdgeInkGrey.bandShare
    /// Ink is what is darker than this share of the paper around it: light marks are at 0.58 to 0.65 in their strokes.
    static let inkShare = 0.8

    /// Size of the scan (or of the half of it that is the page).
    var size: Size2I
    /// The first row of the band; ``ink`` holds the rows from there to the foot.
    var top: Int
    var ink: BinaryBitmap

    init(size: Size2I, top: Int, ink: BinaryBitmap) {
        self.size = size
        self.top = top
        self.ink = ink
    }

    private enum CodingKeys: String, CodingKey { case size, top, ink }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        size = try c.decode(Size2I.self, forKey: .size)
        top = try c.decode(Int.self, forKey: .top)
        guard let bitmap = try c.decode(CachedBitmap.self, forKey: .ink).bitmap else {
            throw DecodingError.dataCorruptedError(forKey: .ink, in: c, debugDescription: "bitmap size mismatch")
        }
        ink = bitmap
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(size, forKey: .size)
        try c.encode(top, forKey: .top)
        try c.encode(CachedBitmap(ink), forKey: .ink)
    }

    static func measure(_ gray: borrowing GrayscaleBuffer, dpi: Int) -> ScanFoot? {
        let width = gray.width, height = gray.height
        let rows = Int((Double(height) * bandShare).rounded(.up))
        guard width > 0, rows > 0, rows < height else { return nil }
        let top = height - rows
        let paper = EdgeInkGrey.paper(of: gray)
        // The paper around a block of 4 px (at 600 dpi): the lightest pixel within 8 blocks, but not darker than 0.6 of the page's.
        let block = max(1, Int((4 * Double(max(72, dpi)) / 600).rounded())), reach = 8
        let columns = (width + block - 1) / block, lines = (rows + block - 1) / block
        var lightest = [UInt8](repeating: 0, count: columns * lines)
        for y in 0..<rows {
            let line = y / block * columns, row = (top + y) * width
            for x in 0..<width { lightest[line + x / block] = max(lightest[line + x / block], gray.pixels[row + x]) }
        }
        var across = lightest
        for r in 0..<lines {
            for c in 0..<columns {
                var best: UInt8 = 0
                for k in max(0, c - reach)...min(columns - 1, c + reach) { best = max(best, lightest[r * columns + k]) }
                across[r * columns + c] = best
            }
        }
        var limit = [UInt8](repeating: 0, count: columns * lines)
        for r in 0..<lines {
            for c in 0..<columns {
                var best: UInt8 = 0
                for k in max(0, r - reach)...min(lines - 1, r + reach) { best = max(best, across[k * columns + c]) }
                limit[r * columns + c] = UInt8(min(255, inkShare * max(Double(best), 0.6 * Double(paper))))
            }
        }
        var ink = BinaryBitmap(width: width, height: rows, initialBlack: false)
        for y in 0..<rows {
            let line = y / block * columns, row = (top + y) * width
            for x in 0..<width where gray.pixels[row + x] < limit[line + x / block] { ink.setPixel(x: x, y: y, isBlack: true) }
        }
        return ScanFoot(size: Size2I(width: width, height: height), top: top, ink: ink)
    }

    /// The ink in a rectangle of the scan, or `nil` where it reaches past the band.
    func cut(_ rect: Rect2I) -> BinaryBitmap? {
        guard rect.minX >= 0, rect.maxX <= size.width, rect.minY >= top, rect.maxY <= size.height, rect.width > 0, rect.height > 0 else { return nil }
        return ink.cropped(to: rect.offsetBy(dx: 0, dy: -top))
    }

    /// Where `picture` lies best within `reach` pixels of `origin` (the scan's place of its top left corner): where the two
    /// share most of their ink. `nil` when it would reach past the band everywhere, or shares nothing.
    func place(of picture: BinaryBitmap, near origin: Point2I, within reach: Int) -> Point2I? {
        let own = picture.countBlackPixels()
        guard own > 0 else { return nil }
        var best: (share: Double, away: Int, at: Point2I)? = nil
        let wide = picture.wordsPerRow, bandWide = ink.wordsPerRow
        picture.withUnsafeWords { p in
            ink.withUnsafeWords { b in
                for dy in -reach...reach {
                    let y = origin.y - top + dy
                    guard y >= 0, y + picture.height <= ink.height else { continue }
                    for dx in -reach...reach {
                        let x = origin.x + dx
                        guard x >= 0, x + picture.width <= ink.width else { continue }
                        let shift = UInt64(x % 64), first = x / 64
                        var both = 0, there = 0
                        for row in 0..<picture.height {
                            let from = (y + row) * bandWide + first, end = (y + row + 1) * bandWide, mine = row * wide
                            for k in 0..<wide {
                                var word = from + k < end ? b[from + k] << shift : 0
                                if shift > 0, from + k + 1 < end { word |= b[from + k + 1] >> (64 - shift) }
                                if k == wide - 1 { word &= picture.trailingWordMask }
                                both += (word & p[mine + k]).nonzeroBitCount
                                there += word.nonzeroBitCount
                            }
                        }
                        let share = 2 * Double(both) / Double(own + there), away = dx * dx + dy * dy
                        if both > 0, share > best?.share ?? 0 || (share == best?.share && away < best!.away) {
                            best = (share, away, Point2I(x: x, y: origin.y + dy))
                        }
                    }
                }
            }
        }
        return best?.at
    }
}

/// How alike two pictures of one size are, piece by piece.
///
/// They are cut into pieces half as wide as they are high, half overlapping, so that a page number or a word that changes
/// in a line that is otherwise the same has pieces of its own.
enum PictureLikeness {
    struct Piece { var correlation: Double; var held: Double }

    static func pieces(of picture: borrowing BinaryBitmap) -> [Rect2I] {
        let width = max(8, picture.height / 2), step = max(4, width / 2)
        let least = max(4, width * picture.height / 50)
        return stride(from: 0, to: max(1, picture.width - width + step), by: step).compactMap { x in
            let r = Rect2I(x: min(x, max(0, picture.width - width)), y: 0, width: min(width, picture.width), height: picture.height)
            return picture.cropped(to: r).countBlackPixels() >= least ? r : nil
        }
    }

    /// For each piece, the correlation of the ink of the two (1 the same, 0 as alike as chance), and the share of the
    /// picture's ink that `other` has.
    static func compare(_ picture: borrowing BinaryBitmap, _ other: borrowing BinaryBitmap, in pieces: [Rect2I]) -> [Piece] {
        pieces.map { r in
            let mine = picture.cropped(to: r), its = other.cropped(to: r)
            let n = Double(r.width * r.height), a = Double(mine.countBlackPixels()), b = Double(its.countBlackPixels())
            let both = Double(mine.bitwiseAnd(its).countBlackPixels())
            let spread = (a * (n - a) * b * (n - b)).squareRoot()
            return Piece(correlation: spread > 0 ? (n * both - a * b) / spread : (a == b ? 1 : 0), held: a > 0 ? both / a : 1)
        }
    }
}

import ScanTailorContracts
import ScanTailorCore

/// The print of a page that no box of an OCR result covers: rows of glyph-sized pieces of ink, gathered into blocks, and
/// lone figures. Lengths are in inches of the page.
///
/// The limits were set on 26 samples of the corpus at 600 and 300 DPI (session 8 of the remediation of v1.1.0).
struct UncoveredPrint {
    /// A place to read again.
    struct Region: Equatable {
        enum Kind: Equatable {
            /// Rows one under the other.
            case block
            /// One row.
            case line
            /// One to a few pieces standing by themselves: a folio, a signature letter.
            case figure
        }
        var kind: Kind
        /// Bounding box of its glyph-sized pieces, in pixels of the page.
        var box: Rect2I
    }

    /// A piece of type is this tall...
    static let glyphHeight = 0.04...0.4
    /// ...and this wide (letters run together, a word in italics).
    static let glyphWidth = 0.013...0.6
    /// A piece is left out when less than this part of its ink lies in the boxes.
    static let coveredPart = 0.4
    /// The boxes are taken this much wider at each end and taller at each side: engines draw them tight.
    static let boxSlackX = 0.027, boxSlackY = 0.007
    /// Pieces this far apart or less stand in one row.
    static let rowGap = 0.2
    /// Pieces of a row that make a line of print whatever stands beside it.
    static let linePieces = 6
    /// Print that shows through from the other side and stains come in smaller pieces than the page's type: the median
    /// piece of a row holds at least this part of the ink of the median piece that was read...
    static let rowInk = 0.33
    /// ...and a lone figure has a piece with this part of it.
    static let figureInk = 0.45
    /// Pieces read that the measure takes.
    static let typeSample = 50
    /// A stain has company: this many specks within this distance make a mark one of theirs. Marks of print have at most
    /// ten round them, also on foxed pages; the streaks and stains Tesseract takes for a letter have thirteen or more.
    static let stainSpecks = 12, stainReach = 0.25
    /// A speck is this long, and has less than ``figureInk`` of the ink of the largest piece of the mark.
    static let speck = 0.008...0.12
    /// More lone figures than this are the dots of a picture or the dirt of a page: none is read.
    static let maxFigures = 100
    /// The places to read, from top to bottom.
    let regions: [Region]
    /// The boxes of the result, with their slack, in pixels.
    private let covers: [Rect2I]
    private let dpi: Double
    /// The glyph-sized pieces that were left out.
    private let glyphs: [InkPieces.Divided]
    /// The ink of a piece of type that was read; 0 without enough of them: nothing is measured by it then.
    private let typeInk: Double

    init(in bitmap: borrowing BinaryBitmap, dpi: Int, observations: [RecognizedTextObservation]) {
        let d = Double(max(72, dpi))
        let w = Double(bitmap.width), h = Double(bitmap.height)
        let covers = observations.map { o in
            Rect2I(
                minX: Int(o.boundingBox.minX * w - Self.boxSlackX * d), minY: Int(o.boundingBox.minY * h - Self.boxSlackY * d),
                maxX: Int((o.boundingBox.maxX * w + Self.boxSlackX * d).rounded(.up)),
                maxY: Int((o.boundingBox.maxY * h + Self.boxSlackY * d).rounded(.up))
            )
        }
        self.covers = covers
        self.dpi = d
        var glyphs: [InkPieces.Divided] = [], covered: [Int] = [], bars: [Rect2I] = [], specks: [InkPieces.Divided] = []
        for piece in InkPieces.measured(against: covers, of: bitmap) {
            if Self.speck.contains(Double(max(piece.box.width, piece.box.height)) / d), Self.isLeftOut(piece) { specks.append(piece) }
            guard Self.isGlyph(piece, dpi: d) else {
                if Double(piece.box.height) > Self.glyphHeight.upperBound * d, piece.box.height > 6 * piece.box.width { bars.append(piece.box) }
                continue
            }
            if Self.isLeftOut(piece) { glyphs.append(piece) } else { covered.append(piece.inside.ink + piece.outside.ink) }
        }
        let typeInk = covered.count >= Self.typeSample ? Double(covered.sorted()[covered.count / 2]) : 0
        let rows = Self.rows(of: glyphs, between: bars, dpi: d).filter { Self.isType($0.pieces, typeInk: typeInk) }
        self.glyphs = glyphs
        self.typeInk = typeInk
        var regions: [Region] = []
        for rows in Self.blocks(of: rows) {
            let long = rows.filter { $0.pieces.count >= Self.linePieces }
            if long.count > 1 {
                regions.append(Region(kind: .block, box: rows.dropFirst().reduce(rows[0].box) { $0.union($1.box) }))
                continue
            }
            regions += long.map { Region(kind: .line, box: $0.box) }
            regions += rows.filter { $0.pieces.count < Self.linePieces && Self.isLoneFigure($0, covers: covers, typeInk: typeInk, dpi: d) && !Self.isStain($0, among: specks, dpi: d) }
                .map { Region(kind: .figure, box: $0.box) }
        }
        if regions.count(where: { $0.kind == .figure }) > Self.maxFigures { regions.removeAll { $0.kind == .figure } }
        self.regions = regions.sorted { ($0.box.minY, $0.box.minX) < ($1.box.minY, $1.box.minX) }
    }

    /// The ink round a region that the result leaves out, without the ink it covers and without rules and pictures, and
    /// where the crop lies on the page (it can reach over the edge of the page: the reader needs white round the print).
    func crop(_ region: Region, from bitmap: borrowing BinaryBitmap) -> (image: BinaryBitmap, frame: Rect2I) {
        let margin = Int(0.05 * dpi), white = Int(0.05 * dpi)
        let page = Rect2I(x: 0, y: 0, width: bitmap.width, height: bitmap.height)
        let inner = region.box.insetBy(dx: -margin, dy: -margin).clamped(to: page) ?? region.box
        let frame = inner.insetBy(dx: -white, dy: -white)
        let ink = bitmap.cropped(to: inner)
        let local = covers.map { $0.offsetBy(dx: -inner.minX, dy: -inner.minY) }
        let dropped = Set(InkPieces.measured(against: local, of: ink).filter { piece in
            let w = Double(piece.box.width), h = Double(piece.box.height)
            // What the crop cuts is not of the region, which has a margin all round: a rule cut short, a letter of a neighbour.
            let isCut = piece.box.minX == 0 && inner.minX > 0 || piece.box.minY == 0 && inner.minY > 0
                || piece.box.maxX == inner.width && inner.maxX < page.maxX || piece.box.maxY == inner.height && inner.maxY < page.maxY
            return isCut || !Self.isLeftOut(piece) || w > Self.glyphWidth.upperBound * dpi && h < Self.glyphHeight.lowerBound * dpi
                || h > 0.6 * dpi
        }.map(\.box))
        let kept = dropped.isEmpty ? ink : ConnectedComponentAnalyzer.filterComponents(in: ink) { !dropped.contains($0.boundingBox) }
        var image = BinaryBitmap(width: frame.width, height: frame.height)
        image.blit(from: kept, at: Point2I(x: inner.minX - frame.minX, y: inner.minY - frame.minY))
        return (image, frame)
    }

    /// Whether a box (in pixels of the page) holds left-out pieces of the page's type. A block is read whole, and with it
    /// what shows through between its lines; Tesseract also reads words where there is only the edge of a rule.
    func holdsType(_ box: Rect2D) -> Bool {
        Self.isType(glyphs.filter { piece in
            let x = Double(piece.box.minX + piece.box.maxX) / 2, y = Double(piece.box.minY + piece.box.maxY) / 2
            return x >= box.minX && x <= box.maxX && y >= box.minY && y <= box.maxY
        }, typeInk: typeInk)
    }

    // MARK: - Pieces

    private static func isType(_ pieces: [InkPieces.Divided], typeInk: Double) -> Bool {
        let inks = pieces.map { $0.inside.ink + $0.outside.ink }.sorted()
        return !inks.isEmpty && Double(inks[inks.count / 2]) >= rowInk * typeInk
    }

    private static func isLeftOut(_ piece: InkPieces.Divided) -> Bool {
        Double(piece.inside.ink) < coveredPart * Double(piece.inside.ink + piece.outside.ink)
    }

    private static func isGlyph(_ piece: InkPieces.Divided, dpi: Double) -> Bool {
        glyphHeight.contains(Double(piece.box.height) / dpi) && glyphWidth.contains(Double(piece.box.width) / dpi)
    }

    // MARK: - Rows and blocks

    struct Row {
        var pieces: [InkPieces.Divided]
        var box: Rect2I
        /// The box of the last pieces: a slanted row is followed by its end.
        var tail: Rect2I
    }

    /// Pieces chained from left to right, each overlapping the end of its row by at least 0.4 of the smaller height, and
    /// with no upright rule between them (`bars`: the rule between two columns).
    private static func rows(of glyphs: [InkPieces.Divided], between bars: [Rect2I], dpi: Double) -> [Row] {
        var rows: [Row] = []
        /// The rows whose end can still be reached.
        var open: [Int] = []
        for glyph in glyphs.sorted(by: { ($0.box.minX, $0.box.minY) < ($1.box.minX, $1.box.minY) }) {
            let box = glyph.box
            open.removeAll { Double(box.minX - rows[$0].box.maxX) > rowGap * dpi }
            var best: (row: Int, overlap: Double)? = nil
            for i in open {
                let tail = rows[i].tail
                let overlap = Double(min(tail.maxY, box.maxY) - max(tail.minY, box.minY)) / Double(min(tail.height, box.height))
                guard overlap >= 0.4, overlap > best?.overlap ?? 0 else { continue }
                let middle = (box.minY + box.maxY) / 2
                if bars.contains(where: { $0.minX >= tail.minX && $0.maxX <= box.maxX && $0.minY <= middle && middle < $0.maxY }) { continue }
                best = (i, overlap)
            }
            if let i = best?.row {
                rows[i].pieces.append(glyph)
                rows[i].box = rows[i].box.union(box)
                rows[i].tail = rows[i].pieces.suffix(3).dropFirst().reduce(rows[i].pieces.suffix(3).first!.box) { $0.union($1.box) }
            } else {
                open.append(rows.count)
                rows.append(Row(pieces: [glyph], box: box, tail: box))
            }
        }
        return rows
    }

    /// Rows one under the other, less than a row's height apart, that share at least a third of the narrower one's width.
    static func blocks(of rows: [Row]) -> [[Row]] {
        var blocks: [[Row]] = []
        for row in rows.sorted(by: { ($0.box.minY, $0.box.minX) < ($1.box.minY, $1.box.minX) }) {
            func follows(_ other: Row) -> Bool {
                let shared = min(row.box.maxX, other.box.maxX) - max(row.box.minX, other.box.minX)
                return row.box.minY - other.box.maxY <= max(row.box.height, other.box.height)
                    && 3 * shared >= min(row.box.width, other.box.width)
            }
            let joined = blocks.indices.filter { blocks[$0].contains(where: follows) }
            guard let first = joined.first else {
                blocks.append([row])
                continue
            }
            blocks[first].append(row)
            for i in joined.dropFirst().reversed() { blocks[first] += blocks.remove(at: i) }
        }
        return blocks
    }

    /// A short row that can be a folio or a signature: of type size, not a blot or a streak, and nothing of the result
    /// on its line within a word space or two (the end of a word sticks out of many a box).
    private static func isLoneFigure(_ row: Row, covers: [Rect2I], typeInk: Double, dpi: Double) -> Bool {
        let heights = 0.045 * dpi...0.25 * dpi
        guard heights.contains(Double(row.box.height)) else { return false }
        let glyphs = row.pieces.filter { piece in
            let w = Double(piece.box.width), h = Double(piece.box.height)
            let density = Double(piece.inside.ink + piece.outside.ink) / (w * h)
            return heights.contains(h) && Double(piece.inside.ink + piece.outside.ink) >= figureInk * typeInk && w <= 1.5 * h && !(w > 0.5 * h && density > 0.85) && h <= 8 * w
        }
        guard !glyphs.isEmpty else { return false }
        let near = row.box.insetBy(dx: -Int(0.12 * dpi), dy: 0)
        return !covers.contains { cover in
            guard let shared = cover.intersection(near) else { return false }
            return 5 * shared.height > row.box.height
        }
    }

    /// Whether a mark stands in a chain or a cloud of specks: a streak at the edge of the sheet, foxing, print that shows
    /// through.
    private static func isStain(_ row: Row, among specks: [InkPieces.Divided], dpi: Double) -> Bool {
        let near = row.box.insetBy(dx: -Int(stainReach * dpi), dy: -Int(stainReach * dpi))
        let limit = figureInk * Double(row.pieces.map { $0.inside.ink + $0.outside.ink }.max() ?? 0)
        func has(_ box: Rect2I, _ x: Int, _ y: Int) -> Bool { x >= box.minX && x < box.maxX && y >= box.minY && y < box.maxY }
        return specks.count { speck in
            let x = (speck.box.minX + speck.box.maxX) / 2, y = (speck.box.minY + speck.box.maxY) / 2
            return has(near, x, y) && !has(row.box, x, y) && Double(speck.inside.ink + speck.outside.ink) < limit
        } >= stainSpecks
    }
}

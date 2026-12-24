import Foundation
import ScanTailorContracts

/// What ``AdaptiveBinarizer`` looked at when it thresholded a page, for a step that goes back to the gray levels.
public final class ThresholdTrace {
    /// The page the threshold was taken on: its paper evened out, at the page's own resolution.
    private(set) var gray: GrayscaleBuffer?
    /// Its threshold margin (``AdaptiveBinarizer/marginValue(threshold:pixel:)``; `nil` where none was computed).
    var margin: GrayscaleBuffer?
    private(set) var smoothing = EdgeSmoothing.both
    private var measuredStrokeWidth: Double?

    public init() {}

    func record(_ gray: borrowing GrayscaleBuffer, strokeWidth: Double?, smoothing: EdgeSmoothing) {
        self.gray = copy gray
        margin = nil
        measuredStrokeWidth = strokeWidth
        self.smoothing = smoothing
    }

    /// Width of the strokes of the page's type in pixels: as measured, else that of ordinary body type (10 px at 600 DPI).
    public var strokeWidth: Double {
        let usual = 10 * Double(gray?.dpi ?? 600) / 600
        guard let measured = measuredStrokeWidth, measured.isFinite else { return usual }
        return min(2.5 * usual, max(0.4 * usual, measured))
    }
}

/// Opens the small shapes that fill in when a soft gray page is thresholded: the eyes of "e" and "a", the insides of
/// figures and ornaments, the gaps between the letters of a word.
///
/// On a soft source (a blurred scan, or one of low resolution) these openings are darker than the paper and lighter than
/// the letters. The threshold stands close to the paper's tone, so as to keep faint strokes, and counts them as ink. The
/// opener looks at the sharpened page and asks of every pixel whether it is nearer to the paper than to the ink around it.
/// **It only takes ink away**, and it leaves alone:
/// - strokes thinner than the type's own (hairlines, the bar of an "e"), where taking the ink would break or shorten them;
/// - the wall between two openings and the ink that holds a piece together (``walls(in:of:tone:)``): no letter comes apart,
///   and an eye that is open on the page stays closed off from the paper beside it;
/// - pieces of ink that are not of the size of text (large letters, rules, pictures);
/// - pieces that would lose more than ``leastInkKept`` allows, so that no piece of the first result vanishes.
///
/// It thins every stroke a little, so it is meant for books that need it: see ``Census``.
public enum CounterOpener {
    /// The height of a piece of type in units of the body's core height, up to which it is opened (2.6 x-heights).
    public static let textHeight = 2.8
    /// Lines of text run together are opened up to twice that height when their strokes are at most this many times as wide
    /// as those of the page's type (joined lines: 0.9 to 1.3; running heads, drop capitals: 1.4 to 3).
    static let textStroke = 1.3
    /// A piece keeps its first form when less than this share of its ink would be left (on the soft samples a piece
    /// keeps 0.8 of its ink, and one in some thousands less than 0.6).
    static let leastInkKept = 0.6

    // MARK: - The gray page

    /// What a second look at the gray page finds: ink of the page that fills openings.
    public struct Fillings: Sendable, Equatable {
        /// The ink that is taken away when the page is opened.
        public var ink: BinaryBitmap
        /// The ink of every opening that was found, with those that are left filled because they are not seen to be eyes
        /// (``CounterBays``): the measure of how much is filled in (``Census``).
        public var found: BinaryBitmap
    }

    /// The ink of `page` that fills openings: what a second look at the gray page takes away.
    /// - Parameters:
    ///   - page: The page as thresholded with `trace` and cleaned.
    ///   - trace: What the binarizer recorded.
    /// - Returns: Parts of the ink of `page`, for ``open(_:removing:coreHeight:strokeWidth:)``; `nil` without a trace of
    ///   the size of the page.
    public static func fillings(
        of page: borrowing BinaryBitmap, trace: ThresholdTrace, accelerator: any ComputeAccelerator
    ) -> Fillings? {
        guard let gray = trace.gray, gray.width == page.width, gray.height == page.height else { return nil }
        let strokeWidth = trace.strokeWidth
        var margin = trace.margin ?? ContourSmoother.margin(of: page, dpi: gray.dpi)
        let (tone, sharpTone) = raise(&margin, gray: gray, strokeWidth: strokeWidth, accelerator: accelerator)
        var opened = ContourSmoother.smoothed(margin: margin, filtering: trace.smoothing.smoothsGray, halving: false)
        if trace.smoothing.smoothsBinary { opened = BinaryMorphology.smoothEdges(opened) }
        opened.formBitwiseAnd(page)
        let lost = page.subtracting(keepingThinStrokes(of: page, in: opened, strokeWidth: strokeWidth))
        var taken = lost.subtracting(walls(in: lost, of: page, tone: tone))
        // No stroke is left thinner than the output can hold: one that would be gets a pixel back on either side.
        let left = page.subtracting(taken)
        let thin = left.subtracting(BinaryMorphology.openBrick(left, width: 3, height: 3))
        taken = taken.subtracting(BinaryMorphology.dilateBrick(thin, width: 3, height: 3))
        let scale = Double(gray.dpi) / 600
        let bays = CounterBays(
            page: copy page, tone: tone, sharpTone: sharpTone, strokeWidth: strokeWidth, leastOpening: max(1, Int((12 * scale * scale).rounded())))
        return Fillings(ink: bays.settle(taken), found: taken)
    }

    /// Raises the margin of every pixel that is nearer to the paper than to the ink around it on the sharpened page.
    private static func raise(
        _ margin: inout GrayscaleBuffer, gray: borrowing GrayscaleBuffer, strokeWidth: Double, accelerator: any ComputeAccelerator
    ) -> (tone: [UInt8], sharp: [UInt8]) {
        /// How far the sharpening goes, how far from the ink's level to white the border lies, the level of paper.
        let sharpening = 2.0, share = 0.6, white = 250.0
        /// A pixel this much darker than its surroundings is the middle of a stroke and keeps its margin.
        let ridge = 12.0
        let blurred = accelerator.gaussianBlur(gray, sigma: max(0.8, 0.45 * strokeWidth))
        // The level of the ink around a pixel: the darkest tone within a stroke and a half, evened out.
        var ink = accelerator.gaussianBlur(gray, sigma: 1)
        ink.pixels.withUnsafeMutableBufferPointer { p in for i in p.indices { p[i] = 255 - p[i] } }
        let radius = max(2, Int((1.5 * strokeWidth).rounded()))
        ink = accelerator.gaussianBlur(BackgroundNormalizer.grayscaleDilateSeparable(ink, radius: radius), sigma: Double(radius) / 2)

        let count = gray.width * gray.height
        var tone = [UInt8](repeating: 0, count: count), sharpTone = tone
        gray.pixels.withUnsafeBufferPointer { g in
            blurred.pixels.withUnsafeBufferPointer { b in
                ink.pixels.withUnsafeBufferPointer { d in
                    margin.pixels.withUnsafeMutableBufferPointer { m in
                        for i in 0..<count where m[i] < 255 {
                            let pixel = Double(g[i]), around = Double(b[i]), dark = 255 - Double(d[i])
                            tone[i] = UInt8(min(255, max(0, 255 * (pixel - dark) / max(1, white - dark))))
                            let sharp = min(255, max(0, pixel + sharpening * (pixel - around)))
                            sharpTone[i] = UInt8(min(255, max(0, 255 * (sharp - dark) / max(1, white - dark))))
                            let second = Double(AdaptiveBinarizer.marginValue(threshold: dark + share * (white - dark), pixel: sharp))
                            let first = Double(m[i])
                            let onRidge = min(1, max(0, (around - pixel) / ridge))
                            m[i] = UInt8(max(first, second + onRidge * (first - second)))
                        }
                    }
                }
            }
        }
        return (tone, sharpTone)
    }

    // MARK: - Thin strokes

    /// `opened` with the thin strokes of `page` that it broke or cut short: the parts thinner than 0.9 of the type's
    /// strokes whose loss parts the ink on two sides of them, or that reach out from the ink that is left.
    static func keepingThinStrokes(
        of page: borrowing BinaryBitmap, in opened: consuming BinaryBitmap, strokeWidth: Double
    ) -> BinaryBitmap {
        var opened = opened
        let radius = max(1, Int(0.45 * strokeWidth))
        let thick = dilated(eroded(page, radius: radius), radius: radius)
        let lost = page.subtracting(thick).subtracting(opened)
        guard !lost.isEmpty else { return opened }
        let far = lost.subtracting(dilated(opened, radius: max(1, Int((0.5 * strokeWidth).rounded()))))
        let ends = SeedFill.reconstruct(seed: far, mask: lost)
        let bridges = parting(lost.subtracting(ends), ink: opened)
        opened.formBitwiseOr(ends)
        opened.formBitwiseOr(bridges)
        return opened
    }

    /// The pieces of `lost` that touch `ink` at two places or more.
    private static func parting(_ lost: borrowing BinaryBitmap, ink: borrowing BinaryBitmap) -> BinaryBitmap {
        var result = BinaryBitmap(width: lost.width, height: lost.height)
        let pieces = InkRuns(lost)
        var runs = [[Int32]](repeating: [], count: pieces.pieces.count)
        for (i, run) in pieces.runs.enumerated() { runs[Int(run.piece)].append(Int32(i)) }
        var cells: [UInt8] = []
        var stack: [Int] = []
        for (k, piece) in pieces.pieces.enumerated() {
            // The piece and a rim around it: 1 = the piece, 2 = ink beside it.
            let x0 = piece.minX - 2, y0 = piece.minY - 2, w = piece.width + 4, h = piece.height + 4
            cells.removeAll(keepingCapacity: true)
            cells.append(contentsOf: repeatElement(0, count: w * h))
            for i in runs[k] {
                let run = pieces.runs[Int(i)]
                for x in Int(run.start)..<Int(run.end) { cells[(Int(run.y) - y0) * w + x - x0] = 1 }
            }
            for i in runs[k] {
                let run = pieces.runs[Int(i)]
                for y in max(0, Int(run.y) - 1)...min(ink.height - 1, Int(run.y) + 1) {
                    for x in max(0, Int(run.start) - 1)..<min(ink.width, Int(run.end) + 1) where ink[x, y] {
                        cells[(y - y0) * w + x - x0] = 2
                    }
                }
            }
            var places = 0
            for start in cells.indices where cells[start] == 2 {
                places += 1
                if places == 2 { break }
                cells[start] = 0
                stack.append(start)
                while let c = stack.popLast() {
                    for dy in -1...1 {
                        for dx in -1...1 where cells[c + dy * w + dx] == 2 {
                            cells[c + dy * w + dx] = 0
                            stack.append(c + dy * w + dx)
                        }
                    }
                }
            }
            guard places == 2 else { continue }
            for i in runs[k] {
                BinaryBitmap.forEachWord(of: pieces.runs[Int(i)], wordsPerRow: result.wordsPerRow) { result.words[$0] |= $1 }
            }
        }
        return result
    }

    // MARK: - Eyes alone

    /// `taken` (ink of `page` that is to be taken away) without the ink that is reached from the paper outside the letters.
    ///
    /// A hairline can be too faint to leave a ridge of its own in the gray: the bar of an "e", the slanting stroke of a "4".
    /// Eye and paper are then one light place, and taking the ink there makes a clean "c" of the "e" and a "1" of the "4".
    /// What is left here is enclosed by ink on all sides; a rim of one pixel may go everywhere.
    public static func eyes(in taken: borrowing BinaryBitmap, of page: borrowing BinaryBitmap, strokeWidth: Double) -> BinaryBitmap {
        guard !taken.isEmpty else { return copy taken }
        var result = copy taken
        let paper = InkRuns(page.subtracting(taken).inverted(), diagonal: false)
        let isOutside = paper.pieces.map {
            $0.minX == 0 || $0.minY == 0 || $0.maxX == page.width || $0.maxY == page.height
                || Double($0.ink) >= CounterBays.largestOpening * strokeWidth * strokeWidth
        }
        let rim = dilated(page.inverted(), radius: 1)
        for run in paper.runs where isOutside[Int(run.piece)] {
            BinaryBitmap.forEachWord(of: run, wordsPerRow: page.wordsPerRow) { result.words[$0] &= ~($1 & ~rim.words[$0]) }
        }
        return result
    }

    /// Erosion by an octagon of the given radius; what lies beyond the page counts as ink.
    private static func eroded(_ bitmap: borrowing BinaryBitmap, radius: Int) -> BinaryBitmap {
        var paper = dilated(bitmap.inverted(), radius: radius)
        paper.invert()
        return paper
    }

    /// Dilation by an octagon of the given radius.
    private static func dilated(_ bitmap: borrowing BinaryBitmap, radius: Int) -> BinaryBitmap {
        let square = Int((0.414 * Double(radius)).rounded())
        var result = BinaryMorphology.dilateBrick(bitmap, width: 2 * square + 1, height: 2 * square + 1)
        for _ in 0..<(radius - square) {
            var cross = BinaryMorphology.dilateBrick(result, width: 3, height: 1)
            cross.formBitwiseOr(BinaryMorphology.dilateBrick(result, width: 1, height: 3))
            result = cross
        }
        return result
    }

    // MARK: - The page as drawn

    /// `page` without `fillings`, in the pieces of ink that are of the size of text.
    /// - Parameters:
    ///   - page: The cleaned page.
    ///   - fillings: From ``fillings(of:trace:accelerator:)``, on the raster of `page`.
    ///   - coreHeight: Height of a lower-case letter of the body, in pixels.
    ///   - strokeWidth: Width of the strokes of the page's type, in pixels.
    public static func open(
        _ page: borrowing BinaryBitmap, removing fillings: borrowing BinaryBitmap, coreHeight: Double, strokeWidth: Double
    ) -> BinaryBitmap {
        precondition(page.width == fillings.width && page.height == fillings.height, "The fillings are those of another page")
        var result = copy page
        let ink = InkRuns(page)
        open(ink, in: &result, removing: fillings, coreHeight: coreHeight, strokeWidth: strokeWidth)

        // Print joined to a vertical rule or to a dark strip at the edge of the scan is one tall piece with it: it is
        // looked at without the rule. (No letter of a title is that tall.)
        let isRule = ink.pieces.map {
            Double($0.height) >= 15 * coreHeight && Double($0.ink) <= 2 * coreHeight * Double($0.height)
        }
        if isRule.contains(true) {
            var joined = BinaryBitmap(width: page.width, height: page.height)
            for run in ink.runs where isRule[Int(run.piece)] {
                BinaryBitmap.forEachWord(of: run, wordsPerRow: page.wordsPerRow) { joined.words[$0] |= $1 }
            }
            // The rule: ink that stands higher than a line of text, and the unevenness of its edge.
            let height = Int((textHeight * coreHeight).rounded()), edge = max(1, Int((0.3 * strokeWidth).rounded()))
            let rule = BinaryMorphology.dilateBrick(
                BinaryMorphology.openBrick(joined, width: 1, height: height), width: 2 * edge + 1, height: 1)
            open(InkRuns(joined.subtracting(rule)), in: &result, removing: fillings, coreHeight: coreHeight, strokeWidth: strokeWidth)
        }
        return result
    }

    /// Takes `fillings` away from those of the pieces of `ink`, a part of `result`, that are of the size of text.
    private static func open(
        _ ink: InkRuns, in result: inout BinaryBitmap, removing fillings: borrowing BinaryBitmap, coreHeight: Double, strokeWidth: Double
    ) {
        let wordsPerRow = result.wordsPerRow
        var filled = [Int](repeating: 0, count: ink.pieces.count)
        fillings.withUnsafeWords { words in
            for run in ink.runs {
                BinaryBitmap.forEachWord(of: run, wordsPerRow: wordsPerRow) { filled[Int(run.piece)] += (words[$0] & $1).nonzeroBitCount }
            }
        }
        let opens = ink.pieces.indices.map { i in
            let piece = ink.pieces[i]
            return filled[i] > 0 && Double(piece.ink - filled[i]) >= leastInkKept * Double(piece.ink)
                && isText(piece, coreHeight: coreHeight, strokeWidth: strokeWidth)
        }
        fillings.withUnsafeWords { words in
            result.withUnsafeMutableWords { target in
                for run in ink.runs where opens[Int(run.piece)] {
                    BinaryBitmap.forEachWord(of: run, wordsPerRow: wordsPerRow) { target[$0] &= ~(words[$0] & $1) }
                }
            }
        }
    }

    /// Whether a piece of ink is of the size of text: a letter, letters run together, or two lines of them; no large
    /// letter, no rule, no picture.
    static func isText(_ piece: InkRuns.Piece, coreHeight: Double, strokeWidth: Double) -> Bool {
        let width = Double(piece.width) / coreHeight, height = Double(piece.height) / coreHeight
        if height <= textHeight { return !(height < 0.5 && width > 4) }
        return height <= 2 * textHeight && width >= 0.5 && piece.strokeWidth <= textStroke * strokeWidth
    }

    // MARK: - Measures

    /// How many eyes of a page's type are filled in, against the number of its pieces of type.
    ///
    /// Only what is truly filled counts: an enclosed opening of the page as ``open(_:removing:coreHeight:strokeWidth:)``
    /// draws it that is solid ink on the page before. Ink taken from corners and from between two letters does not: small
    /// and bold type in focus has plenty of it and no eye that is filled.
    public struct Census: Sendable, Equatable, Codable {
        /// Enclosed openings that are ink on the page.
        public var filledOpenings: Int
        /// Pieces of ink of the height of text.
        public var pieces: Int

        public init(filledOpenings: Int, pieces: Int) {
            self.filledOpenings = filledOpenings
            self.pieces = pieces
        }

        /// Filled openings per 1000 pieces.
        public var perThousand: Double { 1000 * Double(filledOpenings) / Double(max(1, pieces)) }
    }

    /// Counts the filled eyes of the part of `page` in `box`.
    /// - Parameters:
    ///   - fillings: ``Fillings/found``.
    ///   - drawn: The page as it is drawn: given, only the eyes that are still filled on it are counted.
    public static func census(
        of page: borrowing BinaryBitmap, fillings: borrowing BinaryBitmap, in box: Rect2I, coreHeight: Double, strokeWidth: Double, dpi: Int,
        drawn: BinaryBitmap? = nil
    ) -> Census {
        let before = page.cropped(to: box), filled = fillings.cropped(to: box)
        // The least size of a piece (48 px) and of an opening (12 px) at 600 DPI.
        let scale = Double(dpi) / 600
        let leastPiece = max(1, Int((48 * scale * scale).rounded())), leastOpening = max(1, Int((12 * scale * scale).rounded()))
        let ink = InkRuns(before)
        let isType = ink.pieces.map { isText($0, coreHeight: coreHeight, strokeWidth: strokeWidth) }
        let count = ink.pieces.indices.filter { isType[$0] && ink.pieces[$0].ink >= leastPiece }.count
        guard !filled.isEmpty else { return Census(filledOpenings: 0, pieces: count) }

        let paper = InkRuns(before.subtracting(filled).inverted(), diagonal: false)
        var wasInk = [Int](repeating: 0, count: paper.pieces.count), isInk = wasInk
        var isInType = [Bool](repeating: false, count: paper.pieces.count)
        before.withUnsafeWords { words in
            for run in paper.runs {
                let p = Int(run.piece)
                BinaryBitmap.forEachWord(of: run, wordsPerRow: before.wordsPerRow) { wasInk[p] += (words[$0] & $1).nonzeroBitCount }
                if !isInType[p], before[Int(run.start), Int(run.y)], let piece = ink.piece(atX: Int(run.start), y: Int(run.y)) {
                    isInType[p] = isType[piece]
                }
            }
        }
        if let now = drawn?.cropped(to: box) {
            now.withUnsafeWords { words in
                for run in paper.runs {
                    BinaryBitmap.forEachWord(of: run, wordsPerRow: now.wordsPerRow) { isInk[Int(run.piece)] += (words[$0] & $1).nonzeroBitCount }
                }
            }
        } else {
            isInk = wasInk
        }
        let filledOpenings = paper.pieces.indices.filter { i in
            let piece = paper.pieces[i]
            return isInType[i] && piece.ink >= leastOpening && 10 * wasInk[i] >= 9 * piece.ink && 10 * isInk[i] >= 9 * piece.ink
                && piece.minX > 0 && piece.minY > 0 && piece.maxX < before.width && piece.maxY < before.height
        }.count
        return Census(filledOpenings: filledOpenings, pieces: count)
    }

    /// The pieces of type in `box` that are one piece in `page` and two or more in `opened`, at the resolution of the output
    /// (300 DPI for a page at 600), where a wall that is too thin is lost.
    public static func piecesApart(
        from page: borrowing BinaryBitmap, to opened: borrowing BinaryBitmap, in box: Rect2I, coreHeight: Double, strokeWidth: Double, dpi: Int
    ) -> Int {
        let before = page.cropped(to: box), after = opened.cropped(to: box)
        let halves = dpi >= 450 && before.width >= 2 && before.height >= 2
        let first = InkRuns(halves ? BinaryDownsampler.downsample2xPreservingWeight(before) : before)
        let second = InkRuns(halves ? BinaryDownsampler.downsample2xPreservingWeight(after) : after)
        let factor = halves ? 0.5 : 1.0, scale = Double(dpi) * factor / 300
        let leastPart = max(1, Int((12 * scale * scale).rounded()))    // specks that come off a letter do not count
        var part = [Int32](repeating: -1, count: first.pieces.count)
        var isApart = [Bool](repeating: false, count: first.pieces.count)
        for run in second.runs where second.pieces[Int(run.piece)].ink >= leastPart {
            for x in Int(run.start)..<Int(run.end) {
                guard let p = first.piece(atX: x, y: Int(run.y)) else { continue }
                if part[p] < 0 { part[p] = run.piece } else if part[p] != run.piece { isApart[p] = true }
                break
            }
        }
        return first.pieces.indices.filter {
            isApart[$0] && isText(first.pieces[$0], coreHeight: factor * coreHeight, strokeWidth: factor * strokeWidth)
        }.count
    }

    /// The words of the part of `page` in `box` that are solid bars of ink, or hold such a bar.
    ///
    /// Either the whole piece is one: of the height of a line of text, longer than high, with at least 87 % ink over a band
    /// of 0.6 of the core height. Or a stretch of the piece is: 2.5 core heights long, with at least 95 % ink over such a
    /// band. The stretch finds a word that hangs together with a neighbour, with the line below or with a strip at the edge
    /// of the scan; it is not looked for in larger type, whose strokes are as thick (a piece with strokes of more than 0.65
    /// of the core height: the words of vasquez.1631 have up to 0.56, the title of vermeersch.1932 0.72 to 0.81).
    /// - Returns: The box of each such piece, or of the solid part of it.
    public static func solidWords(in page: borrowing BinaryBitmap, box: Rect2I, coreHeight: Double, dpi: Int) -> [Rect2I] {
        let part = page.cropped(to: box)
        let halves = dpi >= 450 && part.width >= 2 && part.height >= 2
        let ink = InkRuns(halves ? BinaryDownsampler.downsample2xPreservingWeight(part) : part)
        let core = halves ? coreHeight / 2 : coreHeight
        let band = max(3, Int((0.6 * core).rounded())), length = max(3, Int((2.5 * core).rounded()))
        var runs = [Int: [Int32]]()     // of the pieces that may be a word, or hold one
        for (i, piece) in ink.pieces.enumerated() where piece.height >= band {
            let width = Double(piece.width), height = Double(piece.height)
            guard height >= 0.65 * core, height <= 2 * textHeight * core, width >= 1.6 * core, width <= 30 * core,
                  20 * piece.ink >= 19 * band * min(length, Int(1.6 * core)) || 100 * piece.ink >= 87 * band * piece.width else { continue }
            runs[i] = []
        }
        guard !runs.isEmpty else { return [] }
        for (k, run) in ink.runs.enumerated() { runs[Int(run.piece)]?.append(Int32(k)) }
        let factor = halves ? 2 : 1
        return runs.keys.sorted().compactMap { i in
            guard let own = runs[i] else { return nil }
            let piece = ink.pieces[i], width = Double(piece.width), height = Double(piece.height)
            func rect(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Rect2I {
                Rect2I(minX: box.minX + factor * x0, minY: box.minY + factor * y0, maxX: box.minX + factor * x1, maxY: box.minY + factor * y1)
            }
            if height <= 1.9 * core, width >= 1.3 * height, width <= 16 * core {
                var rows = [Int](repeating: 0, count: piece.height)
                for k in own { rows[Int(ink.runs[Int(k)].y) - piece.minY] += Int(ink.runs[Int(k)].end - ink.runs[Int(k)].start) }
                var sum = rows[..<band].reduce(0, +), most = sum
                for y in band..<max(band, rows.count) {
                    sum += rows[y] - rows[y - band]
                    most = max(most, sum)
                }
                if Double(most) >= 0.87 * Double(band * piece.width) { return rect(piece.minX, piece.minY, piece.maxX, piece.maxY) }
            }
            guard piece.width >= length, height >= 0.8 * core, piece.strokeWidth <= 0.65 * core else { return nil }
            // The ink above and to the left of every pixel of the piece.
            let w = piece.width + 1
            var sums = [Int32](repeating: 0, count: w * (piece.height + 1))
            for k in own {
                let run = ink.runs[Int(k)], row = (Int(run.y) - piece.minY + 1) * w
                for x in Int(run.start)..<Int(run.end) { sums[row + x - piece.minX + 1] = 1 }
            }
            for y in 1...piece.height {
                var line: Int32 = 0
                for x in 1..<w {
                    line += sums[y * w + x]
                    sums[y * w + x] = line + sums[(y - 1) * w + x]
                }
            }
            var solid: (x0: Int, y0: Int, x1: Int, y1: Int)?
            for y in 0...(piece.height - band) {
                for x in 0...(piece.width - length) {
                    let black = sums[(y + band) * w + x + length] - sums[y * w + x + length] - sums[(y + band) * w + x] + sums[y * w + x]
                    guard 20 * Int(black) >= 19 * band * length else { continue }
                    let found = solid ?? (x, y, x, y)
                    solid = (min(found.x0, x), min(found.y0, y), max(found.x1, x + length), max(found.y1, y + band))
                }
            }
            return solid.map { rect(piece.minX + $0.x0, piece.minY + $0.y0, piece.minX + $0.x1, piece.minY + $0.y1) }
        }
    }
}

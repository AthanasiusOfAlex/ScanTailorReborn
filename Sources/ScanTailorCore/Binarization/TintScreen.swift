import ScanTailorContracts

/// Draws tints as a regular screen of dots.
///
/// The dots stand on a lattice at 45°, two to a square cell of `cell` × `cell` output pixels, and grow from their
/// centres, so that every share of ink the cell can express is an even grey. The screen is drawn on the raster that
/// goes into the PDF, after every step that measures, scales, cleans or reduces the page: none of them can eat a dot
/// or beat against the lattice.
public enum TintScreen {
    /// The dots of a cell in the order in which they turn black: the rank of every pixel, 0 first.
    static func ranks(cell: Int) -> [Int] {
        // The distance to the nearer of the two dot centres, (0, 0) and (cell/2, cell/2), on the torus of the cell.
        func wrapped(_ d: Double) -> Double { let c = Double(cell); let m = abs(d.truncatingRemainder(dividingBy: c)); return min(m, c - m) }
        func distance(_ x: Int, _ y: Int, _ cx: Double, _ cy: Double) -> Double {
            let dx = wrapped(Double(x) - cx), dy = wrapped(Double(y) - cy)
            return dx * dx + dy * dy
        }
        let half = Double(cell) / 2
        // The two dots grow in step: pixels at the same place in either dot are neighbours in the order.
        let keyed = (0..<cell * cell).map { i -> (key: Double, angle: Int, dot: Int, index: Int) in
            let x = i % cell, y = i / cell
            let a = distance(x, y, 0.25, 0.25), b = distance(x, y, half + 0.25, half + 0.25)
            return (min(a, b), a <= b ? i : ((y + cell / 2) % cell) * cell + (x + cell / 2) % cell, a <= b ? 0 : 1, i)
        }.sorted { ($0.key, $0.angle, $0.dot) < ($1.key, $1.angle, $1.dot) }
        var ranks = [Int](repeating: 0, count: cell * cell)
        for (rank, pixel) in keyed.enumerated() { ranks[pixel.index] = rank }
        return ranks
    }

    /// The side of the cell in output pixels: 0.02 in, which is 71 dots to the inch along the diagonal.
    static func cell(dpi: Int) -> Int { max(4, Int((Double(dpi) * 0.02 / 2).rounded()) * 2) }

    // MARK: - A whole picture

    /// A grey page drawn as dots: every output pixel is black when its grey is darker than its place in the cell. The
    /// lightest ground stays paper, so that only what lies between turns into dots.
    ///
    /// Type stays type. A stroke of `ink`, the page's thresholded bitmap, that is clearly darker than a lighter ground is
    /// solid, and a nearly white stroke on a darker ground is white, each up to its edge: the grey of the blurred edge
    /// becomes the ground's, not a fringe of dots. See ``strokes(levels:ink:width:height:dpi:)``.
    ///
    /// The bitmap has the size of `gray`. For an output of half its resolution it is made of blocks of 2×2 pixels, which
    /// ``halvingBlocks(of:)`` reads back exactly wherever the page was placed on its canvas.
    public static func picture(of gray: borrowing GrayscaleBuffer, ink: borrowing BinaryBitmap, outputDPI: Int) -> BinaryBitmap {
        precondition(ink.width == gray.width && ink.height == gray.height, "the bitmap must be the page's own")
        let block = max(1, gray.dpi / max(1, outputDPI))
        let width = (gray.width + block - 1) / block, height = (gray.height + block - 1) / block
        var levels = [UInt8](repeating: 255, count: width * height)
        var histogram = [Int](repeating: 0, count: 256)
        for y in 0..<height {
            for x in 0..<width {
                var sum = 0, count = 0
                for py in (y * block)..<min(gray.height, (y + 1) * block) {
                    for px in (x * block)..<min(gray.width, (x + 1) * block) { sum += Int(gray.pixels[py * gray.width + px]); count += 1 }
                }
                let level = sum / max(1, count)
                levels[y * width + x] = UInt8(level)
                histogram[level] += 1
            }
        }
        // White is the lightest hundredth of the page, but never darker than a mid grey: a black cover stays black.
        var white = 255, seen = 0
        while white > 110, seen + histogram[white] < width * height / 100 { seen += histogram[white]; white -= 1 }
        for i in levels.indices { levels[i] = UInt8(min(255, Int(levels[i]) * 255 / white)) }

        // The ink as an output without dots would show it.
        var reduced = BinaryBitmap(width: width, height: height, initialBlack: false)
        reduced.blit(from: block == 2 ? BinaryDownsampler.downsample2xPreservingWeight(ink) : copy ink, at: Point2I(x: 0, y: 0))
        let (solid, open) = strokes(levels: &levels, ink: reduced, width: width, height: height, dpi: outputDPI)

        let paper = 0.90, black = 0.12
        let cell = cell(dpi: outputDPI)
        let ranks = ranks(cell: cell)
        var picture = BinaryBitmap(width: gray.width, height: gray.height, initialBlack: false)
        for y in 0..<gray.height {
            let by = y / block
            for x in 0..<gray.width {
                let bx = x / block
                if solid[bx, by] { picture[x, y] = true; continue }
                if open[bx, by] { continue }
                let light = (Double(levels[by * width + bx]) / 255 - black) / (paper - black)
                if (Double(ranks[by % cell * cell + bx % cell]) + 0.5) / Double(cell * cell) < 1 - light { picture[x, y] = true }
            }
        }
        return picture
    }

    /// The strokes of print on a cover: `solid` are black, `open` white. In `levels` (255 is white) the blurred edge
    /// beside them takes the level of the ground.
    ///
    /// The ground of a pixel is the page without what is darker (or lighter) and narrower than 0.15 in, by a closing (an
    /// opening). A pixel darker than that ground is print only where the ground is what fills the half inch round it (its
    /// median lies nearer to the ground than to the pixel); otherwise it is the dark ground between white letters.
    /// - `solid`: black in `ink`, and darker than the ground by a quarter of the white level, or by an eighth in a
    ///   hairline (narrower than 0.03 in), or within 0.007 in of such a pixel (its blurred edge). The blots that the
    ///   threshold makes of a dark ground are not: they are as dark as their surroundings, or wider than 0.15 in.
    /// - `open`: nearer to the lightest level within 0.02 in than to the ground, where that level is at least 0.75 of white
    ///   and a quarter lighter than the ground. Fainter letters stay grey, as they are, but on a black ground (a median of
    ///   0.14 of white or less, most of which the dots draw black) they would break up and lose their stops: there what is
    ///   white in `ink`, narrower than 0.083 in and a tenth lighter than the ground is white where it stands in a row of
    ///   type. Creases and scuffs of a black cover do not stand in rows; they stay as dark as they are.
    private static func strokes(
        levels: inout [UInt8], ink: borrowing BinaryBitmap, width: Int, height: Int, dpi: Int
    ) -> (solid: BinaryBitmap, open: BinaryBitmap) {
        func odd(_ inches: Double) -> Int { max(3, 2 * Int((inches * Double(dpi) / 2).rounded(.down)) + 1) }
        let wide = odd(0.15)
        let above = GreyMorphology.close(levels, width: width, height: height, side: wide)
        let narrow = GreyMorphology.close(levels, width: width, height: height, side: odd(0.03))
        let below = GreyMorphology.open(levels, width: width, height: height, side: wide)
        let lightest = GreyMorphology.dilate(levels, width: width, height: height, side: odd(0.04))
        let faintGround = GreyMorphology.open(levels, width: width, height: height, side: odd(0.083))
        let tile = max(1, dpi / 75)
        let median = medians(of: levels, width: width, height: height, tile: tile, reach: 19)
        let across = (width + tile - 1) / tile

        var core = BinaryBitmap(width: width, height: height, initialBlack: false), open = core, onLight = core, onDark = core, faint = core
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let v = Int(levels[i]), a = Int(above[i]), b = Int(below[i]), m = Int(median[y / tile * across + x / tile])
                if 2 * m >= a + v {
                    onLight[x, y] = true
                    if a - v >= 64 || Int(narrow[i]) - v >= 31, ink[x, y] { core[x, y] = true }
                }
                if 2 * m <= b + v {
                    onDark[x, y] = true
                    if lightest[i] >= 191, v - b >= 64, 2 * v >= Int(lightest[i]) + b { open[x, y] = true }
                }
                let g = Int(faintGround[i])
                if m <= 36, !ink[x, y], Int(lightest[i]) - g >= 26, v - g >= 13, 2 * v >= Int(lightest[i]) + g { faint[x, y] = true }
            }
        }
        faint = rowsOfType(in: faint, dpi: dpi)
        open.formBitwiseOr(faint)
        onDark.formBitwiseOr(faint)
        let rim = odd(0.017)
        let solid = BinaryMorphology.dilateBrick(core, width: rim, height: rim).bitwiseAnd(ink)
        let besideSolid = BinaryMorphology.dilateBrick(solid, width: rim, height: rim).bitwiseAnd(onLight).subtracting(solid)
        let besideOpen = BinaryMorphology.dilateBrick(open, width: rim, height: rim).bitwiseAnd(onDark).subtracting(open)
        for y in 0..<height {
            for x in 0..<width {
                if besideSolid[x, y] { levels[y * width + x] = above[y * width + x] }
                if besideOpen[x, y] { levels[y * width + x] = below[y * width + x] }
            }
        }
        return (solid, open)
    }

    /// The pieces of `marks` that stand in a row of type: five or more letters 0.04 to 0.25 in tall, at most 0.1 in apart
    /// and of about one height, and what is smaller and lies beside one of them (a stop, the dot of an i).
    private static func rowsOfType(in marks: borrowing BinaryBitmap, dpi: Int) -> BinaryBitmap {
        let inch = Double(dpi)
        func px(_ inches: Double) -> Int { Int((inches * inch).rounded()) }
        let pieces = ConnectedComponentAnalyzer.extractComponentsWithMasks(from: marks).sorted { $0.component.boundingBox.minX < $1.component.boundingBox.minX }
        let boxes = pieces.map(\.component.boundingBox)
        let letters = boxes.indices.filter { i in
            (px(0.04)...px(0.25)).contains(boxes[i].height) && boxes[i].width <= px(0.4)
                && Double(pieces[i].component.pixelCount) >= 0.00033 * inch * inch
        }
        var parent = Array(boxes.indices)
        func root(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
        for (k, i) in letters.enumerated() {
            for j in letters[(k + 1)...] {
                if boxes[j].minX - boxes[i].maxX > px(0.1) { break }
                let tall = max(boxes[i].height, boxes[j].height), short = min(boxes[i].height, boxes[j].height)
                let overlap = min(boxes[i].maxY, boxes[j].maxY) - max(boxes[i].minY, boxes[j].minY)
                if 5 * overlap >= 3 * tall, tall <= 2 * short { parent[root(j)] = root(i) }
            }
        }
        var count: [Int: Int] = [:]
        for i in letters { count[root(i), default: 0] += 1 }
        let inRows = letters.filter { count[root($0), default: 0] >= 5 }
        var isKept = [Bool](repeating: false, count: boxes.count)
        for i in inRows { isKept[i] = true }
        let gap = px(0.05)
        for i in inRows {
            let b = boxes[i], h = b.height
            // The first piece that can reach the letter: none that is kept is wider than the letter is tall.
            var low = 0, high = boxes.count
            while low < high { let mid = (low + high) / 2; if boxes[mid].minX < b.minX - gap - h { low = mid + 1 } else { high = mid } }
            while low < boxes.count, boxes[low].minX <= b.maxX + gap {
                let c = boxes[low]
                if c.maxX >= b.minX - gap, c.minY >= b.minY - h / 2, c.maxY <= b.maxY + h / 2, c.width <= h, c.height <= h { isKept[low] = true }
                low += 1
            }
        }
        var kept = BinaryBitmap(width: marks.width, height: marks.height, initialBlack: false)
        for i in boxes.indices where isKept[i] { kept.blit(from: pieces[i].mask, at: Point2I(x: boxes[i].minX, y: boxes[i].minY), blendMode: .or) }
        return kept
    }

    /// The median level of the tiles of `tile` × `tile` pixels within `reach` tiles of each tile.
    private static func medians(of levels: [UInt8], width: Int, height: Int, tile: Int, reach: Int) -> [UInt8] {
        let across = (width + tile - 1) / tile, down = (height + tile - 1) / tile
        // One pixel for a tile, from its middle.
        var small = [UInt8](repeating: 0, count: across * down)
        for ty in 0..<down { for tx in 0..<across {
            small[ty * across + tx] = levels[min(height - 1, ty * tile + tile / 2) * width + min(width - 1, tx * tile + tile / 2)]
        } }
        var out = small
        for ty in 0..<down {
            var bins = [Int](repeating: 0, count: 256), count = 0
            let rows = max(0, ty - reach)...min(down - 1, ty + reach)
            func change(_ tx: Int, by n: Int) { for y in rows { bins[Int(small[y * across + tx])] += n; count += n } }
            for tx in 0...min(across - 1, reach) { change(tx, by: 1) }
            for tx in 0..<across {
                var sum = 0, level = 0
                while level < 255 { sum += bins[level]; if 2 * sum >= count { break }; level += 1 }
                out[ty * across + tx] = UInt8(level)
                if tx + reach + 1 < across { change(tx + reach + 1, by: 1) }
                if tx - reach >= 0 { change(tx - reach, by: -1) }
            }
        }
        return out
    }

    /// Half the size of `picture`, by one pixel of every 2×2 block. Counting the pixels of a block instead would blur
    /// the dots wherever the page stands at an odd place.
    public static func halvingBlocks(of picture: borrowing BinaryBitmap) -> BinaryBitmap {
        var half = BinaryBitmap(width: max(1, picture.width / 2), height: max(1, picture.height / 2), initialBlack: false)
        for y in 0..<min(half.height, picture.height) {
            for x in 0..<min(half.width, picture.width) where picture[2 * x, 2 * y] { half[x, y] = true }
        }
        return half
    }

    // MARK: - Tints

    /// Replaces the pixels of `mask` in `page` by a screen: inside each region's box, dots at its density. The lattice
    /// starts at the middle of the box, so equal squares get equal dots.
    public static func draw(_ regions: [TintRegion], mask: borrowing BinaryBitmap, on page: inout BinaryBitmap, dpi: Int) {
        precondition(mask.width == page.width && mask.height == page.height, "the mask must be the page's own")
        let cell = cell(dpi: dpi)
        let ranks = ranks(cell: cell)
        let bounds = Rect2I(x: 0, y: 0, width: page.width, height: page.height)
        for region in regions {
            guard let box = region.box.clamped(to: bounds), !box.isEmpty else { continue }
            // Dots in step: an even number of pixels to the cell.
            let black = max(2, Int((region.density * Double(cell * cell) / 2).rounded()) * 2)
            let midX = (region.box.minX + region.box.maxX) / 2, midY = (region.box.minY + region.box.maxY) / 2
            for y in box.minY..<box.maxY {
                let cy = ((y - midY) % cell + cell) % cell
                for x in box.minX..<box.maxX where mask[x, y] {
                    page[x, y] = ranks[cy * cell + ((x - midX) % cell + cell) % cell] < black
                }
            }
        }
    }
}

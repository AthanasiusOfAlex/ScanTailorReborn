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

    /// A grey page drawn as dots: every output pixel is black when its grey is darker than its place in the cell. Black
    /// type stays solid and the lightest ground stays paper, so that only what lies between turns into dots.
    ///
    /// The bitmap has the size of `gray`. For an output of half its resolution it is made of blocks of 2×2 pixels, which
    /// ``halvingBlocks(of:)`` reads back exactly wherever the page was placed on its canvas.
    public static func picture(of gray: borrowing GrayscaleBuffer, outputDPI: Int) -> BinaryBitmap {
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
        let paper = 0.90, black = 0.12
        let cell = cell(dpi: outputDPI)
        let ranks = ranks(cell: cell)
        var picture = BinaryBitmap(width: gray.width, height: gray.height, initialBlack: false)
        for y in 0..<gray.height {
            let by = y / block
            for x in 0..<gray.width {
                let bx = x / block
                let light = (Double(levels[by * width + bx]) / Double(white) - black) / (paper - black)
                if (Double(ranks[by % cell * cell + bx % cell]) + 0.5) / Double(cell * cell) < 1 - light { picture[x, y] = true }
            }
        }
        return picture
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

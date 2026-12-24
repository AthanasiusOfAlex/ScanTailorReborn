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

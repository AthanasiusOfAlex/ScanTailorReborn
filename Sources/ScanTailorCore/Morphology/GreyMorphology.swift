/// Greyscale morphology with a square of odd side on a plain array of levels: the lightest and the darkest value round
/// every pixel (van Herk and Gil–Werman: three comparisons a pixel, whatever the side).
enum GreyMorphology {
    /// The lightest value in the square of `side` pixels round each pixel.
    static func dilate(_ values: [UInt8], width: Int, height: Int, side: Int) -> [UInt8] { filter(values, width, height, side) { max($0, $1) } }

    /// The darkest value in the square of `side` pixels round each pixel.
    static func erode(_ values: [UInt8], width: Int, height: Int, side: Int) -> [UInt8] { filter(values, width, height, side) { min($0, $1) } }

    /// The ground without what is darker and narrower than `side`, as it would be if it were not there.
    static func close(_ values: [UInt8], width: Int, height: Int, side: Int) -> [UInt8] {
        erode(dilate(values, width: width, height: height, side: side), width: width, height: height, side: side)
    }

    /// The ground without what is lighter and narrower than `side`.
    static func open(_ values: [UInt8], width: Int, height: Int, side: Int) -> [UInt8] {
        dilate(erode(values, width: width, height: height, side: side), width: width, height: height, side: side)
    }

    @inline(__always)
    private static func filter(_ values: [UInt8], _ width: Int, _ height: Int, _ side: Int, _ best: (UInt8, UInt8) -> UInt8) -> [UInt8] {
        guard width > 0, height > 0, side > 1 else { return values }
        var out = values
        out.withUnsafeMutableBufferPointer { p in
            let reach = side / 2
            for y in 0..<height { line(p, start: y * width, step: 1, count: width, reach: reach, best) }
            for x in 0..<width { line(p, start: x, step: width, count: height, reach: reach, best) }
        }
        return out
    }

    /// One line in place; beyond its ends its last value goes on.
    @inline(__always)
    private static func line(_ p: UnsafeMutableBufferPointer<UInt8>, start: Int, step: Int, count: Int, reach: Int, _ best: (UInt8, UInt8) -> UInt8) {
        let size = 2 * reach + 1, length = count + 2 * reach
        withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 2 * length) { room in
            // The best value from the start of each block of `size` on, and from its end back.
            func value(_ i: Int) -> UInt8 { p[start + min(count - 1, max(0, i - reach)) * step] }
            for i in 0..<length { room[i] = i % size == 0 ? value(i) : best(room[i - 1], value(i)) }
            for i in stride(from: length - 1, through: 0, by: -1) {
                room[length + i] = i == length - 1 || i % size == size - 1 ? value(i) : best(room[length + i + 1], value(i))
            }
            for i in 0..<count { p[start + i * step] = best(room[length + i], room[i + size - 1]) }
        }
    }
}

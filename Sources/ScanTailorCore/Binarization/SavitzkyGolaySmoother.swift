import Foundation
import ScanTailorContracts

/// How a page's contours are smoothed around thresholding.
public enum EdgeSmoothing: String, Sendable, Equatable, CaseIterable, Codable {
    /// No smoothing: the thresholded page keeps every scanner jaggy.
    case off
    /// Savitzky-Golay smoothing of the thresholded page's contours.
    case savitzkyGolay = "savgol"
    /// Removal of one-pixel bumps and notches from the thresholded page.
    case morphological = "morph"
    /// Both, in that order (the default).
    case both

    /// Whether contours are smoothed by a Savitzky-Golay filter.
    public var smoothsGray: Bool { self == .savitzkyGolay || self == .both }

    /// Whether the thresholded page has its bumps and notches removed.
    public var smoothsBinary: Bool { self == .morphological || self == .both }
}

/// Savitzky-Golay smoothing of a grayscale page: every pixel is replaced by the value at its position of the
/// least-squares polynomial fitted to the window around it.
///
/// Unlike a blur of the same width, the fit keeps the height and position of narrow strokes while it removes the
/// pixel-scale ripple that a bilevel scanner leaves along their edges. Thresholding the smoothed page then gives
/// straight stems and round bowls instead of combs and stair-steps.
///
/// The polynomial has terms up to `degree` in x and in y (a tensor-product basis), so the two-dimensional kernel
/// is the outer product of two one-dimensional ones and the filter runs as a column pass and a row pass.
public struct SavitzkyGolaySmoother: Sendable, Equatable {

    /// Side of the square window in pixels (odd, at least 3).
    public let windowSize: Int

    /// Degree of the fitted polynomial along each axis (below `windowSize`).
    public let degree: Int

    /// One-dimensional smoothing coefficients, `windowSize` long; they sum to 1.
    public let kernel: [Double]

    /// `kernel` in Q12 fixed point; the entries sum to exactly 4096.
    private let fixedKernel: [Int32]

    private static let fixedShift: Int32 = 12
    private static let intermediateShift: Int32 = 4

    /// Creates a smoother with an explicit window and degree.
    /// - Parameters:
    ///   - windowSize: Window side in pixels; raised to the next odd number and to at least 3.
    ///   - degree: Polynomial degree; clamped to `0..<windowSize`.
    public init(windowSize: Int, degree: Int) {
        let window = max(3, windowSize | 1)
        let deg = min(max(0, degree), window - 1)
        self.windowSize = window
        self.degree = deg
        self.kernel = Self.coefficients(windowSize: window, degree: deg)

        let scale = Double(1 << Self.fixedShift)
        var fixed = kernel.map { Int32(($0 * scale).rounded()) }
        // Rounding must not change the gain: the centre takes up the difference.
        fixed[window / 2] += Int32(1 << Self.fixedShift) - fixed.reduce(0, +)
        self.fixedKernel = fixed
    }

    /// Creates the smoother for a page at `dpi`: a wider window at a higher resolution, so the physical extent of
    /// the smoothing stays close to a stroke's edge.
    ///
    /// | Resolution | Window | Degree |
    /// | :--- | :--- | :--- |
    /// | up to 200 DPI | 5 | 3 |
    /// | up to 400 DPI | 7 | 4 |
    /// | up to 800 DPI | 11 | 4 |
    /// | above | 11 | 2 |
    public init(dpi: Int) {
        if dpi <= 200 {
            self.init(windowSize: 5, degree: 3)
        } else if dpi <= 400 {
            self.init(windowSize: 7, degree: 4)
        } else if dpi <= 800 {
            self.init(windowSize: 11, degree: 4)
        } else {
            self.init(windowSize: 11, degree: 2)
        }
    }

    /// Smooths `source`. Pixels beyond the border count as copies of the border pixel.
    /// - Returns: A buffer of the same size and resolution.
    public func smooth(_ source: borrowing GrayscaleBuffer) -> GrayscaleBuffer {
        let width = source.width
        let height = source.height
        let half = windowSize / 2
        let taps = windowSize
        var output = GrayscaleBuffer(width: width, height: height, dpi: source.dpi, initialValue: 255)

        // One padded row of column-pass results, so the row pass needs no border test.
        let paddedCount = width + 2 * half
        var column = [Int32](repeating: 0, count: paddedCount)
        var accumulator = [Int32](repeating: 0, count: width)
        let rounding: Int32 = 1 << (2 * Self.fixedShift - Self.intermediateShift - 1)
        let finalShift = 2 * Self.fixedShift - Self.intermediateShift

        source.withUnsafeBytes { srcRaw in
            let src = srcRaw.bindMemory(to: UInt8.self)
            output.withUnsafeMutableBytes { dstRaw in
                let dst = dstRaw.bindMemory(to: UInt8.self)
                fixedKernel.withUnsafeBufferPointer { coefficients in
                    column.withUnsafeMutableBufferPointer { col in
                      accumulator.withUnsafeMutableBufferPointer { acc in
                        for y in 0..<height {
                            // Column pass: the weighted sum of the rows around y.
                            for i in 0..<paddedCount { col[i] = 0 }
                            for tap in 0..<taps {
                                let sourceY = min(height - 1, max(0, y + tap - half))
                                let row = sourceY * width
                                let c = coefficients[tap]
                                for x in 0..<width {
                                    col[half + x] &+= c &* Int32(src[row + x])
                                }
                            }
                            for x in 0..<width {
                                col[half + x] >>= Self.intermediateShift
                            }
                            let first = col[half]
                            let last = col[half + width - 1]
                            for i in 0..<half {
                                col[i] = first
                                col[half + width + i] = last
                            }

                            // Row pass, one tap at a time so that the inner loop runs along the row.
                            for x in 0..<width { acc[x] = rounding }
                            for tap in 0..<taps {
                                let c = coefficients[tap]
                                for x in 0..<width {
                                    acc[x] &+= c &* col[x + tap]
                                }
                            }
                            let outRow = y * width
                            for x in 0..<width {
                                dst[outRow + x] = UInt8(truncatingIfNeeded: min(255, max(0, acc[x] >> finalShift)))
                            }
                        }
                      }
                    }
                }
            }
        }
        return output
    }

    /// The smoothing coefficients of a one-dimensional least-squares polynomial fit, evaluated at the centre of
    /// the window: the first row of `(AᵀA)⁻¹Aᵀ` for the design matrix `A[i][j] = xᵢʲ`, `xᵢ = -m ... m`.
    static func coefficients(windowSize: Int, degree: Int) -> [Double] {
        let half = windowSize / 2
        let terms = degree + 1
        let positions = (-half...half).map(Double.init)

        // Normal equations G·w = e₀ with G = AᵀA; G is symmetric, so w is also the first row of G⁻¹.
        var matrix = [[Double]](repeating: [Double](repeating: 0, count: terms + 1), count: terms)
        for row in 0..<terms {
            for col in 0..<terms {
                matrix[row][col] = positions.reduce(0) { $0 + pow($1, Double(row + col)) }
            }
        }
        matrix[0][terms] = 1

        // Gauss-Jordan elimination with partial pivoting (the system has at most a handful of unknowns).
        for pivot in 0..<terms {
            var best = pivot
            for row in (pivot + 1)..<terms where abs(matrix[row][pivot]) > abs(matrix[best][pivot]) {
                best = row
            }
            matrix.swapAt(pivot, best)
            let divisor = matrix[pivot][pivot]
            guard abs(divisor) > 1e-12 else { continue }
            for col in pivot...terms { matrix[pivot][col] /= divisor }
            for row in 0..<terms where row != pivot {
                let factor = matrix[row][pivot]
                guard factor != 0 else { continue }
                for col in pivot...terms { matrix[row][col] -= factor * matrix[pivot][col] }
            }
        }
        let weights = matrix.map { $0[terms] }

        return positions.map { x in
            var value = 0.0
            var power = 1.0
            for weight in weights {
                value += weight * power
                power *= x
            }
            return value
        }
    }
}

/// Smooths the contours of a thresholded page without changing the weight of its strokes.
///
/// The page comes as its *threshold margin*: a gray image in which a pixel is ink exactly when it is below 128,
/// solid ink is 1 and clean paper is 255 (a plain bitmap is the special case with no values in between). It is
/// smoothed with a ``SavitzkyGolaySmoother`` and thresholded again at 128. A straight or gently curved edge stays
/// where it was, because the filter averages as much ink as paper across it; pixel-scale teeth and stair-steps
/// along the edge average out.
///
/// Smoothing the page's gray levels *before* its first thresholding would move every contour outwards instead:
/// an adaptive threshold sits close to the paper's tone to catch faint strokes, and any widening of an edge's
/// ramp is then counted as ink (measured at +9 % ink on a 300 DPI bilevel scan).
///
/// A structure thinner than two pixels (a hairline rule, a thin white gap) would fall on the wrong side of 128
/// once it is averaged with its surroundings. Such structures are put back as they were when they are long
/// enough to be a line and not a tooth.
enum ContourSmoother {

    /// Shortest thin structure, in pixels, that is kept as it was.
    static let minimumThinRunPixels = 8

    /// Smooths a bitmap's contours on its own grid.
    static func smoothed(_ binary: borrowing BinaryBitmap, dpi: Int) -> BinaryBitmap {
        smoothed(margin: margin(of: binary, dpi: dpi), filtering: true, halving: false)
    }

    /// A bitmap as a threshold margin: 1 for ink, 255 for paper.
    static func margin(of binary: borrowing BinaryBitmap, dpi: Int) -> GrayscaleBuffer {
        let width = binary.width
        let height = binary.height
        let wordsPerRow = binary.wordsPerRow
        var gray = GrayscaleBuffer(width: width, height: height, dpi: dpi, initialValue: 255)
        binary.withUnsafeWords { words in
            gray.withUnsafeMutableBytes { raw in
                let pixels = raw.bindMemory(to: UInt8.self)
                for y in 0..<height {
                    let rowBase = y * width
                    for column in 0..<wordsPerRow {
                        var word = words[y * wordsPerRow + column]
                        while word != 0 {
                            let bit = word.leadingZeroBitCount
                            pixels[rowBase + (column << 6) + bit] = 1
                            word &= ~(UInt64(1) << UInt64(63 - bit))
                        }
                    }
                }
            }
        }
        return gray
    }

    /// - Parameters:
    ///   - margin: Threshold margin of the page (ink below 128); its `dpi` sets the filter's window.
    ///   - filtering: Whether the margin is smoothed before it is thresholded again.
    ///   - halving: When `true` the page is reduced to half the size by averaging 2×2 blocks before it is
    ///     thresholded again: an unbiased reduction of a page thresholded at double resolution.
    static func smoothed(margin: borrowing GrayscaleBuffer, filtering: Bool, halving: Bool) -> BinaryBitmap {
        let width = margin.width
        let height = margin.height

        // The page as thresholded, before any smoothing.
        var binary = BinaryBitmap(width: width, height: height)
        let wordsPerRow = binary.wordsPerRow
        margin.withUnsafeBytes { raw in
            let pixels = raw.bindMemory(to: UInt8.self)
            binary.withUnsafeMutableWords { words in
                for y in 0..<height {
                    let rowBase = y * width
                    for x in 0..<width where pixels[rowBase + x] < 128 {
                        words[y * wordsPerRow + (x >> 6)] |= UInt64(1) << UInt64(63 - (x & 63))
                    }
                }
            }
        }
        guard filtering || halving else { return binary }

        let smooth = filtering ? SavitzkyGolaySmoother(dpi: margin.dpi).smooth(margin) : copy margin

        // Threshold at the middle, on the page's grid or on one of half the size.
        let outWidth = halving ? max(1, width / 2) : width
        let outHeight = halving ? max(1, height / 2) : height
        var result = BinaryBitmap(width: outWidth, height: outHeight)
        smooth.withUnsafeBytes { raw in
            let pixels = raw.bindMemory(to: UInt8.self)
            result.withUnsafeMutableWords { words in
                let outWordsPerRow = (outWidth + 63) / 64
                for y in 0..<outHeight {
                    for x in 0..<outWidth {
                        let isInk: Bool
                        if halving {
                            let sx = min(width - 2, 2 * x)
                            let sy = min(height - 2, 2 * y)
                            let top = sy * width + sx
                            let bottom = top + width
                            let sum = Int(pixels[top]) + Int(pixels[top + 1]) + Int(pixels[bottom]) + Int(pixels[bottom + 1])
                            // A block that is half ink and half paper goes to its top-left pixel: every such
                            // edge then moves the same way, so a stroke keeps its width.
                            isInk = abs(sum - 4 * 128) <= 2 ? pixels[top] < 128 : sum < 4 * 128
                        } else {
                            isInk = pixels[y * width + x] < 128
                        }
                        if isInk {
                            words[y * outWordsPerRow + (x >> 6)] |= UInt64(1) << UInt64(63 - (x & 63))
                        }
                    }
                }
            }
        }
        guard width >= 2, height >= 2 else { return result }
        return restoringThinStructures(of: binary, in: result, halving: halving)
    }

    /// Puts back the thin lines and thin gaps of `binary` that are long enough to be lines, into `result`
    /// (`binary` smoothed or reduced; half its size when `halving`).
    static func restoringThinStructures(of binary: borrowing BinaryBitmap, in result: consuming BinaryBitmap, halving: Bool) -> BinaryBitmap {
        var result = result
        let minimum = minimumThinRunPixels * (halving ? 2 : 1)
        let thinInk = ConnectedComponentAnalyzer.filterComponents(
            in: binary.subtracting(BinaryMorphology.openBrick(binary, width: 2, height: 2, borderFillBlack: true))
        ) { $0.pixelCount >= minimum }
        let paper = binary.inverted()
        let thinPaper = ConnectedComponentAnalyzer.filterComponents(
            in: paper.subtracting(BinaryMorphology.openBrick(paper, width: 2, height: 2, borderFillBlack: true))
        ) { $0.pixelCount >= minimum }
        if halving {
            result.formBitwiseOr(BinaryDownsampler.downsample2x(thinInk, minBlackSubpixels: 1))
            return result.subtracting(BinaryDownsampler.downsample2x(thinPaper, minBlackSubpixels: 2))
        }
        result.formBitwiseOr(thinInk)
        return result.subtracting(thinPaper)
    }
}

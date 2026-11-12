import Foundation
import ScanTailorContracts

/// Turns the dithered shading of a bilevel scan back into gray, so that it can be removed as uneven
/// illumination instead of being kept as a pattern of dots.
///
/// A scanner in a black-and-white "text/photo" mode renders gutter shadows and page-edge shading by error
/// diffusion: isolated dots whose density follows the darkness. Thresholding such a page again keeps every dot,
/// and the shadow becomes a dark textured band fused with the text beside it.
///
/// The descreener works on the scan's own pixel grid, before any upscaling:
///
/// 1. **Dither zone.** A pixel whose four neighbours all differ from it is *isolated*. Text has almost none;
///    error-diffusion dither is full of them at every gray level. Where their local density is high, the page
///    is dithered. A page without such a zone is left alone.
/// 2. **Text.** Inside the zone, ink that forms solid structures (2×2 blocks, runs of three) is text. It is
///    found by hysteresis: strong seeds (3×3 blocks, or any solid structure where the dither is light) grow
///    through the weaker ones for a few pixels.
/// 3. **Shade.** The remaining ink is averaged, leaving the text out of the average so that glyphs do not
///    darken their surroundings.
/// 4. **Compose.** The zone becomes sharp text over a smooth shade; everything outside it is untouched.
///
/// The result is an 8-bit page that the illumination normalizer flattens like any shadow. The descreener only
/// analyses the scan; ``BilevelPageRenderer`` draws the page from the analysis at the size the pipeline works at.
public struct BilevelDescreener: Sendable {

    /// Tuning of the descreener. All lengths are pixels of the scan's own grid: dither dots are one pixel
    /// whatever the scan's resolution.
    public struct Configuration: Sendable, Equatable {
        /// Share of pixels that must be pure black or white for a scan to count as bilevel (default 0.995).
        public var minimumBilevelFraction: Double
        /// Density of isolated pixels at which the dither zone begins and at which it is fully on (0.02, 0.06).
        public var zoneDensityLow: Double
        public var zoneDensityHigh: Double
        /// Share of the page the dither zone must cover for the scan to be descreened (default 0.001).
        public var minimumDitherFraction: Double
        /// Density of isolated pixels below which any solid structure seeds the text mask (default 0.10).
        public var lightDitherDensity: Double
        /// Smallest solid structure that seeds text in light dither, and smallest piece of text kept (8, 10).
        public var minimumSeedPixels: Int
        public var minimumTextPixels: Int
        /// How far text grows from its seeds through weaker structures (default 8).
        public var textGrowthSteps: Int
        /// Shade at which text stops being trusted, and the width of the transition below it (0.70, 0.10).
        /// Darker dither forms solid clumps of its own, which cannot be told from text.
        public var darkShadeLimit: Double
        public var darkShadeTransition: Double
        /// Radius of the box filters that estimate the density of isolated pixels and the shade (4, 2).
        public var densityRadius: Int
        public var shadeRadius: Int
        /// How far beyond the dither zone single dots are still taken for dither and removed, in pixels
        /// (default 16). A zone fades out through dither too sparse to be recognised as a zone.
        public var fringeRadius: Int

        public init(
            minimumBilevelFraction: Double = 0.995,
            zoneDensityLow: Double = 0.02,
            zoneDensityHigh: Double = 0.06,
            minimumDitherFraction: Double = 0.001,
            lightDitherDensity: Double = 0.10,
            minimumSeedPixels: Int = 8,
            minimumTextPixels: Int = 10,
            textGrowthSteps: Int = 8,
            darkShadeLimit: Double = 0.70,
            darkShadeTransition: Double = 0.10,
            densityRadius: Int = 4,
            shadeRadius: Int = 2,
            fringeRadius: Int = 16
        ) {
            self.minimumBilevelFraction = minimumBilevelFraction
            self.zoneDensityLow = zoneDensityLow
            self.zoneDensityHigh = max(zoneDensityLow + 0.001, zoneDensityHigh)
            self.minimumDitherFraction = minimumDitherFraction
            self.lightDitherDensity = lightDitherDensity
            self.minimumSeedPixels = max(1, minimumSeedPixels)
            self.minimumTextPixels = max(1, minimumTextPixels)
            self.textGrowthSteps = max(0, textGrowthSteps)
            self.darkShadeLimit = darkShadeLimit
            self.darkShadeTransition = max(0.001, darkShadeTransition)
            self.densityRadius = max(1, densityRadius)
            self.shadeRadius = max(1, shadeRadius)
            self.fringeRadius = max(0, fringeRadius)
        }
    }

    /// What the descreener found in a scan, as planes on the scan's own grid (`width * height` bytes each).
    public struct Layers: Sendable {
        public let width: Int
        public let height: Int
        /// The scan's brightness (0 = ink, 255 = paper) without the single dots in and around the dither zone.
        public let source: [UInt8]
        /// How much each pixel belongs to the dither zone (0 = outside, 255 = fully inside).
        public let zone: [UInt8]
        /// The text inside the zone: 255 for a text pixel, 0 otherwise.
        public let text: [UInt8]
        /// How far the text mask is trusted (255 = fully; falls to 0 where the shade is too dark to tell
        /// clumps of dither from text).
        public let trust: [UInt8]
        /// Darkness of the smooth shade that replaces the dither (0 = paper, 255 = black).
        public let shade: [UInt8]
        /// Share of the page that lies in the dither zone (0...1).
        public let ditherFraction: Double
    }

    public let configuration: Configuration

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// Whether nearly every pixel of `page` is pure black or pure white.
    public func isBilevel(_ page: borrowing GrayscaleBuffer) -> Bool {
        var extreme = 0
        page.withUnsafeBytes { raw in
            for value in raw.bindMemory(to: UInt8.self) where value < 8 || value >= 248 {
                extreme += 1
            }
        }
        return Double(extreme) >= configuration.minimumBilevelFraction * Double(page.width * page.height)
    }

    /// Looks for dithered shading in `page`.
    /// - Parameter page: A scan on its own pixel grid (not upscaled).
    /// - Returns: The layers of the descreened page, or `nil` when the scan is not bilevel or holds no dither
    ///   worth removing.
    public func analyze(_ page: borrowing GrayscaleBuffer) -> Layers? {
        let width = page.width
        let height = page.height
        guard width >= 16, height >= 16, isBilevel(page) else { return nil }
        let count = width * height

        // Ink bitmap.
        var ink = BinaryBitmap(width: width, height: height)
        page.withUnsafeBytes { raw in
            let src = raw.bindMemory(to: UInt8.self)
            for y in 0..<height {
                let row = y * width
                for x in 0..<width where src[row + x] < 128 { ink[x, y] = true }
            }
        }

        // 1. Isolated pixels of either colour, and their local density.
        let left = BinaryMorphology.shifted(ink, dx: -1, dy: 0)
        let right = BinaryMorphology.shifted(ink, dx: 1, dy: 0)
        let above = BinaryMorphology.shifted(ink, dx: 0, dy: -1)
        let below = BinaryMorphology.shifted(ink, dx: 0, dy: 1)
        let isolatedInk = ink.subtracting(left).subtracting(right).subtracting(above).subtracting(below)
        let isolatedPaper = left.bitwiseAnd(right).bitwiseAnd(above).bitwiseAnd(below).subtracting(ink)
        var density = Self.plane(from: isolatedInk.bitwiseOr(isolatedPaper))
        Self.smooth(&density, width: width, height: height, radius: configuration.densityRadius)

        // The dither zone, as a soft mask.
        var zone = [Float](repeating: 0, count: count)
        let low = Float(configuration.zoneDensityLow)
        let span = Float(configuration.zoneDensityHigh - configuration.zoneDensityLow)
        var zoneSum = 0.0
        for i in 0..<count {
            let t = min(1, max(0, (density[i] - low) / span))
            zone[i] = t
            zoneSum += Double(t)
        }
        let ditherFraction = zoneSum / Double(count)
        guard ditherFraction >= configuration.minimumDitherFraction else { return nil }
        Self.smooth(&zone, width: width, height: height, radius: 1)

        // 2. Text by hysteresis: weak structures, strong seeds, limited growth. A run one pixel thick counts as
        // a structure only where the dither is light: dense dither strings its dots into such runs by itself.
        var light = BinaryBitmap(width: width, height: height)
        let lightLimit = Float(configuration.lightDitherDensity)
        for y in 0..<height {
            let row = y * width
            for x in 0..<width where density[row + x] < lightLimit { light[x, y] = true }
        }
        let thinRuns = BinaryMorphology.openBrick(ink, width: 3, height: 1, borderFillBlack: false)
            .bitwiseOr(BinaryMorphology.openBrick(ink, width: 1, height: 3, borderFillBlack: false))
        let weak = BinaryMorphology.openBrick(ink, width: 2, height: 2, borderFillBlack: false)
            .bitwiseOr(thinRuns.bitwiseAnd(light))
        let minimumSeed = configuration.minimumSeedPixels
        let lightSeeds = ConnectedComponentAnalyzer
            .filterComponents(in: weak) { $0.pixelCount >= minimumSeed }
            .bitwiseAnd(light)
        var text = BinaryMorphology.openBrick(ink, width: 3, height: 3, borderFillBlack: false).bitwiseOr(lightSeeds)
        for _ in 0..<configuration.textGrowthSteps {
            let grown = BinaryMorphology.dilateBrick(text, width: 3, height: 3).bitwiseAnd(weak)
            if grown == text { break }
            text = grown
        }
        let minimumText = configuration.minimumTextPixels
        text = ConnectedComponentAnalyzer.filterComponents(in: text) { $0.pixelCount >= minimumText }
        // One more pixel, onto ink that is not an isolated dot: stroke edges and hairline ends.
        text = BinaryMorphology.dilateBrick(text, width: 3, height: 3)
            .bitwiseAnd(ink.subtracting(isolatedInk))
            .bitwiseOr(text)

        // 3. Shade: the density of the ink that is not text, averaged over the pixels that are not text.
        var shadeInk = Self.plane(from: ink.subtracting(text))
        var shadeArea = Self.plane(from: text.inverted())
        var allInk = Self.plane(from: ink)
        Self.smooth(&shadeInk, width: width, height: height, radius: configuration.shadeRadius)
        Self.smooth(&shadeArea, width: width, height: height, radius: configuration.shadeRadius)
        Self.smooth(&allInk, width: width, height: height, radius: configuration.shadeRadius)

        // 4. The planes the page is composed from. Around the zone the dither thins out into single dots too
        // sparse to form a zone of their own: they go as well.
        var zoneCore = BinaryBitmap(width: width, height: height)
        for y in 0..<height {
            let row = y * width
            // Half a step of the zone plane: the box filters' running sums leave residue far below it.
            for x in 0..<width where zone[row + x] >= 0.5 / 255 { zoneCore[x, y] = true }
        }
        let fringeSide = 2 * configuration.fringeRadius + 1
        let strayDots = isolatedInk.bitwiseAnd(BinaryMorphology.dilateBrick(zoneCore, width: fringeSide, height: fringeSide))
        var sourcePlane = [UInt8](repeating: 255, count: count)
        for y in 0..<height {
            let row = y * width
            for x in 0..<width where ink[x, y] && !strayDots[x, y] { sourcePlane[row + x] = 0 }
        }
        var zonePlane = [UInt8](repeating: 0, count: count)
        var textPlane = [UInt8](repeating: 0, count: count)
        var trustPlane = [UInt8](repeating: 0, count: count)
        var shadePlane = [UInt8](repeating: 0, count: count)
        let darkLimit = Float(configuration.darkShadeLimit)
        let darkTransition = Float(configuration.darkShadeTransition)
        for y in 0..<height {
            let row = y * width
            for x in 0..<width {
                let i = row + x
                let z = zone[i]
                guard z >= 0.5 / 255 else { continue }
                let shade = shadeInk[i] / max(shadeArea[i], 0.02)
                let trust = min(1, max(0, (darkLimit - shade) / darkTransition))
                // Where the text is not trusted, the plain average of all the ink stands in for the shade.
                let soft = trust * shade + (1 - trust) * allInk[i]
                zonePlane[i] = UInt8(max(0, min(255, (255 * z).rounded())))
                trustPlane[i] = UInt8(max(0, min(255, (255 * trust).rounded())))
                shadePlane[i] = UInt8(max(0, min(255, (255 * soft).rounded())))
                if text[x, y] { textPlane[i] = 255 }
            }
        }
        return Layers(
            width: width,
            height: height,
            source: sourcePlane,
            zone: zonePlane,
            text: textPlane,
            trust: trustPlane,
            shade: shadePlane,
            ditherFraction: ditherFraction
        )
    }

    // MARK: - Float planes

    /// A bitmap as a plane of 0 and 1.
    private static func plane(from bitmap: borrowing BinaryBitmap) -> [Float] {
        let width = bitmap.width
        let height = bitmap.height
        var plane = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            let row = y * width
            for x in 0..<width where bitmap[x, y] { plane[row + x] = 1 }
        }
        return plane
    }

    /// Three box filters of the same radius: close to a Gaussian of σ ≈ √(((2r+1)² − 1) / 4), at a cost that
    /// does not depend on the radius. Border pixels are repeated.
    private static func smooth(_ plane: inout [Float], width: Int, height: Int, radius: Int) {
        var scratch = [Float](repeating: 0, count: plane.count)
        for _ in 0..<3 {
            boxHorizontal(plane, into: &scratch, width: width, height: height, radius: radius)
            boxVertical(scratch, into: &plane, width: width, height: height, radius: radius)
        }
    }

    private static func boxHorizontal(_ source: [Float], into target: inout [Float], width: Int, height: Int, radius: Int) {
        let scale = 1 / Float(2 * radius + 1)
        source.withUnsafeBufferPointer { src in
            target.withUnsafeMutableBufferPointer { dst in
                for y in 0..<height {
                    let row = y * width
                    var sum: Float = 0
                    for k in -radius...radius { sum += src[row + min(width - 1, max(0, k))] }
                    for x in 0..<width {
                        dst[row + x] = sum * scale
                        sum += src[row + min(width - 1, x + radius + 1)] - src[row + max(0, x - radius)]
                    }
                }
            }
        }
    }

    private static func boxVertical(_ source: [Float], into target: inout [Float], width: Int, height: Int, radius: Int) {
        let scale = 1 / Float(2 * radius + 1)
        var sums = [Float](repeating: 0, count: width)
        source.withUnsafeBufferPointer { src in
            target.withUnsafeMutableBufferPointer { dst in
                sums.withUnsafeMutableBufferPointer { sum in
                    for k in -radius...radius {
                        let row = min(height - 1, max(0, k)) * width
                        for x in 0..<width { sum[x] += src[row + x] }
                    }
                    for y in 0..<height {
                        let row = y * width
                        for x in 0..<width { dst[row + x] = sum[x] * scale }
                        let entering = min(height - 1, y + radius + 1) * width
                        let leaving = max(0, y - radius) * width
                        for x in 0..<width { sum[x] += src[entering + x] - src[leaving + x] }
                    }
                }
            }
        }
    }
}

/// Draws a bilevel scan as a gray page of another size without changing the weight of its strokes.
///
/// A bilevel scan has only one honest contour: the boundary between its black and its white pixels. Plain
/// interpolation turns that boundary into a ramp one source pixel wide, and an adaptive threshold, which sits
/// close to the paper's tone, then counts most of the ramp as ink (measured at +8 % ink for a 300 DPI scan worked
/// at 600 DPI). The renderer interpolates and then steepens the ramp about its middle, so that the contour stays
/// where the interpolated scan crosses mid-gray whatever threshold is applied later.
///
/// Inside a dither zone found by ``BilevelDescreener`` the page is the text mask, drawn the same way, over the
/// smooth shade.
public enum BilevelPageRenderer {

    /// How much the interpolated ramp between black and white is steepened about mid-gray.
    static let edgeGain: Int32 = 4

    /// Largest reduction the renderer performs (source pixels per target pixel, per axis). Beyond it two-tap
    /// interpolation would skip source pixels.
    public static let maximumReduction = 2.0

    /// - Parameters:
    ///   - page: The scan on its own pixel grid; black is below 128.
    ///   - layers: The descreener's analysis of `page`, or `nil` for a scan without dither.
    ///   - size: Target size in pixels.
    ///   - dpi: Resolution stamped on the result.
    public static func render(
        _ page: borrowing GrayscaleBuffer,
        layers: BilevelDescreener.Layers?,
        to size: Size2I,
        dpi: Int
    ) -> GrayscaleBuffer {
        let outWidth = max(1, size.width)
        let outHeight = max(1, size.height)
        let inWidth = page.width
        let inHeight = page.height
        if let layers {
            precondition(layers.width == inWidth && layers.height == inHeight, "Layers must match the page")
        }
        var output = GrayscaleBuffer(width: outWidth, height: outHeight, dpi: dpi, initialValue: 255)

        // Source column and weight (in 1/256) for every target column.
        var columnIndex = [Int32](repeating: 0, count: outWidth)
        var columnWeight = [Int32](repeating: 0, count: outWidth)
        let scaleX = Double(inWidth) / Double(outWidth)
        for x in 0..<outWidth {
            let position = min(Double(inWidth - 1), max(0, (Double(x) + 0.5) * scaleX - 0.5))
            let index = min(inWidth - 1, Int(position))
            columnIndex[x] = Int32(index)
            columnWeight[x] = Int32(((position - Double(index)) * 256).rounded())
        }
        let scaleY = Double(inHeight) / Double(outHeight)
        let gain = edgeGain

        let hasLayers = layers != nil
        let none: [UInt8] = []
        // With layers, the scan is read from their copy, which is free of stray dither dots.
        (layers?.source ?? Array(page.pixels)).withUnsafeBufferPointer { src in
          (layers?.zone ?? none).withUnsafeBufferPointer { zone in
          (layers?.text ?? none).withUnsafeBufferPointer { text in
          (layers?.trust ?? none).withUnsafeBufferPointer { trust in
          (layers?.shade ?? none).withUnsafeBufferPointer { shade in
            output.withUnsafeMutableBytes { dstRaw in
                let dst = dstRaw.bindMemory(to: UInt8.self)
                for y in 0..<outHeight {
                    let position = min(Double(inHeight - 1), max(0, (Double(y) + 0.5) * scaleY - 0.5))
                    let upper = min(inHeight - 1, Int(position))
                    let lower = min(inHeight - 1, upper + 1)
                    let wy = Int32(((position - Double(upper)) * 256).rounded())
                    let upperRow = upper * inWidth
                    let lowerRow = lower * inWidth
                    let outRow = y * outWidth
                    for x in 0..<outWidth {
                        let x0 = Int(columnIndex[x])
                        let x1 = min(inWidth - 1, x0 + 1)
                        let wx = columnWeight[x]
                        let i00 = upperRow + x0
                        let i01 = upperRow + x1
                        let i10 = lowerRow + x0
                        let i11 = lowerRow + x1

                        @inline(__always) func sample(_ plane: UnsafeBufferPointer<UInt8>) -> Int32 {
                            let top = Int32(plane[i00]) * (256 - wx) + Int32(plane[i01]) * wx
                            let bottom = Int32(plane[i10]) * (256 - wx) + Int32(plane[i11]) * wx
                            return (top * (256 - wy) + bottom * wy + 32768) >> 16
                        }
                        @inline(__always) func steepened(_ value: Int32) -> Int32 {
                            min(255, max(0, 128 + (value - 128) * gain))
                        }

                        // Brightness of the scan itself, with its edges steepened.
                        var brightness = steepened(sample(src))

                        if hasLayers, zone[i00] | zone[i01] | zone[i10] | zone[i11] != 0 {
                            // Inside the dither zone: text, drawn like the scan, over the smooth shade.
                            let z = sample(zone)
                            let darkness = max(steepened(sample(text)) * sample(trust) / 255, sample(shade))
                            brightness = 255 - ((255 - z) * (255 - brightness) + z * darkness + 127) / 255
                        }
                        dst[outRow + x] = UInt8(max(0, min(255, brightness)))
                    }
                }
            }
          }
          }
          }
          }
        }
        return output
    }
}

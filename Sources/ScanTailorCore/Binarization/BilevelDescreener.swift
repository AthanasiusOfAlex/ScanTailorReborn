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
///    through the weaker ones for a few pixels. A solid structure that no seed reaches (the dot of an i, a full
///    stop, a letter of thin strokes, the end of a rule) is text where its surroundings say so: it stands beside
///    a letter in a line of type, or carries on a printed rule, and the dither around it is too light to form
///    clumps of its own.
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
        /// Smallest solid structure without a seed that is kept as a mark of type (default 4, one 2×2 block).
        /// At 200 DPI the dot of an i has 4 to 10 pixels, a full stop 4 to 9.
        public var minimumMarkPixels: Int
        /// Size from which a mark is trusted in darker dither and farther from its letter (default 6, 10).
        public var firmMarkPixels: Int
        public var largeMarkPixels: Int
        /// Darkest dither in which a mark below and from `firmMarkPixels` is kept (0.35, 0.50). Error diffusion
        /// makes 2×2 blocks of its own from a shade of about 0.35, and larger clumps from about 0.5; the shade is
        /// that of the single dots around the mark, without the mark itself.
        public var smallMarkShadeLimit: Double
        public var markShadeLimit: Double
        /// Largest gap between a mark and the letter it belongs to, in heights of that letter, below and from
        /// `largeMarkPixels` (0.6, 1.0): a full stop stands close, a guillemet or a letter one word space away.
        public var smallMarkGap: Double
        public var largeMarkGap: Double
        /// Most other marks that may stand within `markFieldRadius` pixels of a mark: of those under
        /// `firmMarkPixels` round one of that size, and of those under `largeMarkPixels` round one of that size
        /// (3, 5; radius 14). Marks of type stand alone or by twos and threes; a scan enlarged without
        /// interpolation has some of its dither's dots doubled into solid clumps, and those come as a field. A mark
        /// beside one with too many neighbours is of the same field.
        public var smallMarkNeighbours: Int
        public var markNeighbours: Int
        public var markFieldRadius: Int
        /// How many times the marks just kept may serve as letters for the next ones (default 3): two reach the
        /// last mark of every line measured ("L. 5"), and clumps in a row must not lead away from the type.
        public var markRounds: Int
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
            minimumMarkPixels: Int = 4,
            firmMarkPixels: Int = 6,
            largeMarkPixels: Int = 10,
            smallMarkShadeLimit: Double = 0.35,
            markShadeLimit: Double = 0.50,
            smallMarkGap: Double = 0.6,
            largeMarkGap: Double = 1.0,
            smallMarkNeighbours: Int = 3,
            markNeighbours: Int = 5,
            markFieldRadius: Int = 14,
            markRounds: Int = 3,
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
            self.minimumMarkPixels = max(1, minimumMarkPixels)
            self.firmMarkPixels = max(1, firmMarkPixels)
            self.largeMarkPixels = max(1, largeMarkPixels)
            self.smallMarkShadeLimit = smallMarkShadeLimit
            self.markShadeLimit = markShadeLimit
            self.smallMarkGap = smallMarkGap
            self.largeMarkGap = largeMarkGap
            self.smallMarkNeighbours = max(0, smallMarkNeighbours)
            self.markNeighbours = max(0, markNeighbours)
            self.markFieldRadius = max(1, markFieldRadius)
            self.markRounds = max(1, markRounds)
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
        let blocks = BinaryMorphology.openBrick(ink, width: 2, height: 2, borderFillBlack: false)
        let weak = blocks.bitwiseOr(thinRuns.bitwiseAnd(light))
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
        var zoneCore = BinaryBitmap(width: width, height: height)
        for y in 0..<height {
            let row = y * width
            // Half a step of the zone plane: the box filters' running sums leave residue far below it.
            for x in 0..<width where zone[row + x] >= 0.5 / 255 { zoneCore[x, y] = true }
        }
        text = addingMarksOfType(to: text, weak: weak, blocks: blocks, ink: ink, zone: zoneCore)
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

    // MARK: - Marks of type

    /// Adds to `text` the solid structures of the zone that no seed reached and that stand where type stands.
    ///
    /// Size cannot tell a small mark from a clump of dither: the dot of an i has as few pixels as a clump. Place
    /// and shade can. A mark has a letter beside it, below it or above it, and that letter has another one beside
    /// it in its line, which a gutter shadow or a page edge does not have. And where the dither is lighter than
    /// `markShadeLimit`, its dots stay single, so that a solid structure there is not its own work.
    ///
    /// That last point fails where the scan was enlarged without interpolation: some dots are doubled into solid
    /// clumps, which the shade does not count. They come as a field, and a small structure with many of its like
    /// around it is left to the dither.
    ///
    /// Accepted structures count as letters and rules for the next round: in "L. 5" the figure is reached
    /// through the L.
    private func addingMarksOfType(
        to text: borrowing BinaryBitmap,
        weak: borrowing BinaryBitmap,
        blocks: borrowing BinaryBitmap,
        ink: borrowing BinaryBitmap,
        zone: borrowing BinaryBitmap
    ) -> BinaryBitmap {
        let width = text.width
        let candidates = weak.subtracting(text).bitwiseAnd(zone)
        // Shade of the dither proper: its single dots, averaged over what is not a solid structure.
        var dots = Self.plane(from: ink.subtracting(weak))
        var area = Self.plane(from: weak.inverted())
        Self.smooth(&dots, width: width, height: text.height, radius: configuration.shadeRadius)
        Self.smooth(&area, width: width, height: text.height, radius: configuration.shadeRadius)
        func shade(in box: Rect2I) -> Double {
            var sum: Float = 0
            for y in box.minY..<box.maxY {
                for x in box.minX..<box.maxX { sum += dots[y * width + x] / max(area[y * width + x], 0.02) }
            }
            return Double(sum) / Double(box.width * box.height)
        }

        var dither = Set<Point2I>()
        var open = ConnectedComponentAnalyzer.extractComponents(from: candidates).filter { mark in
            let box = mark.boundingBox
            guard mark.pixelCount >= configuration.minimumMarkPixels,
                  (box.minY..<box.maxY).contains(where: { y in
                      (box.minX..<box.maxX).contains { candidates[$0, y] && blocks[$0, y] }
                  })
            else { return false }
            let limit = mark.pixelCount < configuration.firmMarkPixels
                ? configuration.smallMarkShadeLimit : configuration.markShadeLimit
            return shade(in: box) <= limit
        }
        for (size, most) in [(configuration.firmMarkPixels, configuration.smallMarkNeighbours),
                             (configuration.largeMarkPixels, configuration.markNeighbours)] {
            let marks = open.filter { $0.pixelCount < size }
            dither.formUnion(Self.field(of: marks, radius: configuration.markFieldRadius, most: most))
        }
        open.removeAll { dither.contains($0.seedPoint) }
        var result = copy text
        var marks: [Rect2I] = []
        for _ in 0..<configuration.markRounds where !open.isEmpty {
            let letters = LetterIndex(ConnectedComponentAnalyzer.extractComponents(from: result))
            var accepted = Set<Point2I>()
            open.removeAll { mark in
                let gap = mark.pixelCount < configuration.largeMarkPixels
                    ? configuration.smallMarkGap : configuration.largeMarkGap
                guard letters.hasLetter(beside: mark.boundingBox, within: gap)
                        || Self.carriesOnRule(mark.boundingBox, in: result)
                else { return false }
                accepted.insert(mark.seedPoint)
                marks.append(mark.boundingBox)
                return true
            }
            if accepted.isEmpty { break }
            result.formBitwiseOr(ConnectedComponentAnalyzer.filterComponents(in: candidates) { accepted.contains($0.seedPoint) })
        }
        for mark in marks { Self.joinWornStem(at: mark, in: &result, ink: ink) }
        return result
    }

    /// The seed points of the marks that belong to a field: those with more than `most` others of `marks` within
    /// `radius` pixels each way, and those that have such a mark within `radius` (the edge of the field).
    private static func field(of marks: [ConnectedComponent], radius: Int, most: Int) -> Set<Point2I> {
        let corners = marks.map { Point2I(x: $0.boundingBox.minX, y: $0.boundingBox.minY) }
        let tiles = Dictionary(grouping: marks.indices) { Point2I(x: corners[$0].x / radius, y: corners[$0].y / radius) }
        func near(_ mark: Int) -> [Int] {
            let corner = corners[mark]
            var result: [Int] = []
            for ty in (corner.y / radius - 1)...(corner.y / radius + 1) {
                for tx in (corner.x / radius - 1)...(corner.x / radius + 1) {
                    result += (tiles[Point2I(x: tx, y: ty)] ?? []).filter {
                        $0 != mark && abs(corners[$0].x - corner.x) <= radius && abs(corners[$0].y - corner.y) <= radius
                    }
                }
            }
            return result
        }
        var result = Set<Point2I>()
        for mark in marks.indices {
            let others = near(mark)
            guard others.count > most else { continue }
            result.insert(marks[mark].seedPoint)
            for other in others { result.insert(marks[other].seedPoint) }
        }
        return result
    }

    /// Joins a recovered piece of a stem with the text below or above it where the stem is worn to one pixel:
    /// an unbroken upright run of 3 to 8 ink pixels between the two. Dither light enough for marks to be kept in
    /// it does not string its dots into such runs; a gap of one or two pixels is as good as the one between a
    /// stem and its dot, and stays.
    private static func joinWornStem(at mark: Rect2I, in text: inout BinaryBitmap, ink: borrowing BinaryBitmap) {
        let shortest = 3
        let longest = 8
        for x in mark.minX..<mark.maxX {
            for step in [1, -1] {
                // The piece's own end in this column, then the run beyond it.
                var y = step > 0 ? mark.maxY - 1 : mark.minY
                while y >= mark.minY, y < mark.maxY, !text[x, y] { y -= step }
                guard y >= mark.minY, y < mark.maxY else { continue }
                let start = y + step
                y = start
                while y >= 0, y < text.height, abs(y - start) <= longest, ink[x, y], !text[x, y] { y += step }
                let length = abs(y - start)
                guard y >= 0, y < text.height, text[x, y], (shortest...longest).contains(length) else { continue }
                for run in stride(from: start, to: y, by: step) { text[x, run] = true }
            }
        }
    }

    /// Whether a flat structure at `box` is a part of a printed rule: beyond one of its ends, after a break of at
    /// most three pixels, `text` goes on in the same rows for 16 pixels, with nothing close above or below.
    private static func carriesOnRule(_ box: Rect2I, in text: borrowing BinaryBitmap) -> Bool {
        let thickest = 6
        let longestBreak = 3
        let length = 16
        let clearance = 6
        guard box.height <= thickest else { return false }
        let rows = max(0, box.minY - 2)..<min(text.height, box.maxY + 2)
        let around = max(0, rows.lowerBound - clearance)..<min(text.height, rows.upperBound + clearance)
        for columns in [box.maxX..<min(text.width, box.maxX + longestBreak + length),
                        max(0, box.minX - longestBreak - length)..<box.minX] {
            var inked = 0
            var stray = 0
            for x in columns {
                if rows.contains(where: { text[x, $0] }) { inked += 1 }
                for y in around where !rows.contains(y) && text[x, y] { stray += 1 }
            }
            if inked >= length, stray <= 2 { return true }
        }
        return false
    }

    /// The letters found so far, by the row bands in which their marks can stand.
    private struct LetterIndex {
        private static let bandHeight = 64
        /// A mark belongs to a letter's line from 0.6 of its height above it (the dot of an i, an accent) to 0.35
        /// below it (a comma beside a letter without a descender).
        private static let reachAbove = 0.6
        private static let reachBelow = 0.35
        private var bands: [Int: [Rect2I]] = [:]

        init(_ components: [ConnectedComponent]) {
            for component in components {
                let box = component.boundingBox
                // From the smallest footnote letter at 200 DPI to a display capital at 600; the ink of a letter
                // or of a word run together fills at least a twelfth of its box.
                guard component.pixelCount >= 10, (6...120).contains(box.height), box.width <= 360,
                      component.density >= 0.08
                else { continue }
                let height = Double(box.height)
                let first = Int((Double(box.minY) - Self.reachAbove * height).rounded(.down)) / Self.bandHeight
                let last = Int((Double(box.maxY) + Self.reachBelow * height).rounded(.up)) / Self.bandHeight
                for band in first...last { bands[band, default: []].append(box) }
            }
        }

        /// Whether a letter that has a neighbour in its line stands within `gap` of its own height beside `mark`.
        func hasLetter(beside mark: Rect2I, within gap: Double) -> Bool {
            let centre = Double(mark.minY + mark.maxY) / 2
            return (bands[Int(centre) / Self.bandHeight] ?? []).contains { letter in
                let height = Double(letter.height)
                return Double(Self.gap(mark, letter)) <= gap * height
                    && centre >= Double(letter.minY) - Self.reachAbove * height
                    && centre <= Double(letter.maxY) + Self.reachBelow * height
                    && Double(mark.height) <= 1.8 * height
                    && hasNeighbour(letter)
            }
        }

        /// Whether another letter of a like size stands beside `letter`: one and a half heights span a wide word
        /// space, and half the lower height in common keeps the next line out.
        private func hasNeighbour(_ letter: Rect2I) -> Bool {
            (letter.minY / Self.bandHeight...letter.maxY / Self.bandHeight).contains { band in
                (bands[band] ?? []).contains { isNeighbour($0, of: letter) }
            }
        }

        private func isNeighbour(_ other: Rect2I, of letter: Rect2I) -> Bool {
            let common = min(letter.maxY, other.maxY) - max(letter.minY, other.minY)
            let ratio = Double(other.height) / Double(letter.height)
            return other != letter
                && max(other.minX - letter.maxX, letter.minX - other.maxX) >= -1
                && Double(Self.gap(letter, other)) <= 1.5 * Double(letter.height)
                && 2 * common >= min(letter.height, other.height)
                && (0.4...2.5).contains(ratio)
        }

        private static func gap(_ a: Rect2I, _ b: Rect2I) -> Int {
            max(0, max(a.minX - b.maxX, b.minX - a.maxX))
        }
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

import Foundation
import ScanTailorContracts

/// How a flat printed tint (a grey square, a shaded box) is drawn on the 1-bit page (`--tint`).
public enum TintRendering: String, Sendable, Equatable, Codable, CaseIterable {
    /// Not drawn: a light tint comes out white, as the threshold leaves it. The page is named in the summary.
    case off
    /// Drawn black. A tint with print on it is left as the threshold leaves it, so that the print stays readable,
    /// and the page is named in the summary.
    case solid
    /// Drawn as a regular screen of dots that covers as much of the paper as the tint is dark (the default).
    case halftone
}

/// A flat printed tint found on a page.
public struct TintRegion: Sendable, Equatable, Codable {
    /// Its bounds in the page's pixels.
    public var box: Rect2I
    /// The share of ink it stands for: 0 is the paper, 1 is black. Grey 210 on paper 255 is 0.18.
    public var density: Double
    /// Whether print (type, a rule) lies on it.
    public var holdsPrint: Bool

    public init(box: Rect2I, density: Double, holdsPrint: Bool) {
        self.box = box
        self.density = density
        self.holdsPrint = holdsPrint
    }
}

/// The tints of a page and their pixels.
public struct TintLayer: Sendable, Equatable {
    public var regions: [TintRegion]
    /// The pixels of the tints, without those of the print that lies on them.
    public var mask: BinaryBitmap

    public init(regions: [TintRegion], mask: BinaryBitmap) {
        self.regions = regions
        self.mask = mask
    }
}

/// Finds flat printed tints: regions distinctly darker than the paper round them and lighter than ink, even inside,
/// that end within a pixel or two, and larger than a stroke of type.
///
/// Such a region stays white under a local threshold, because inside it the local mean *is* its grey: nothing is
/// darker than its surroundings (finding B4). What is not print fails one of the tests: show-through, a stain or a
/// shadow at the gutter ends softly; a photograph or the desk is uneven; an edge shadow touches the edge of the scan.
/// Dark grey type and bullets, which the threshold draws, are left to it.
public struct TintDetector: Sendable {
    public struct Configuration: Sendable, Equatable {
        /// The tint's lightness as a share of the paper's: darker is ink, lighter is paper.
        public var lightness: ClosedRange<Double> = 0.35...0.92
        /// The least width of a tint anywhere, in inches (wider than a stroke of type).
        public var minimumThicknessInches = 0.030
        /// The least side of its bounds, in inches.
        public var minimumSideInches = 0.040
        /// Below this side a tint must also be a filled rectangle that is not a strip: a small round or ragged spot is
        /// foxing or show-through, a strip an edge of the page stack.
        public var smallSideInches = 0.080
        public var minimumFillOfSmall = 0.92
        public var maximumAspectOfSmall = 3.0
        /// The least step from the paper beside it, as a share of that paper's lightness, and for a small tint.
        public var minimumContrast = 0.08
        public var minimumContrastOfSmall = 0.12
        /// The least step in multiples of the spread inside: on mottled paper a faint patch is no tint.
        public var minimumContrastToSpread = 6.0
        /// The largest spread of the paper beside a small tint that stands alone. On rougher paper, or against type, a
        /// small tint counts only with a twin in line with it.
        public var maximumPaperSpreadOfSmall = 0.012
        /// The largest spread of lightness inside (a standard deviation estimated from the 10th and 90th percentile).
        public var maximumSpread = 0.030
        /// The largest difference between the local means inside a tint of 0.12 in or more.
        public var maximumDrift = 0.05
        /// The least share of the outline at which three quarters of the step to the paper are done within 0.013 in.
        public var minimumSharpOutline = 0.90
        /// The least share of the step that is done two map pixels (0.007 in) outside the outline.
        public var minimumStepAtTwoPixels = 0.84
        /// The darkest paper (grey level) that counts as paper: the ground of a dark cover does not.
        public var minimumPaperLevel = 128.0
        /// A region darker than this share of the paper is ink where the threshold has drawn it to `maximumInkedShare`:
        /// dark grey type and bullets stay solid.
        public var inkLightness = 0.60
        public var maximumInkedShare = 0.60

        public init() {}
    }

    public let configuration: Configuration

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }
}

extension TintDetector {
    /// The page at about 300 DPI, as lightness: 255 is the paper round the pixel.
    struct LightnessMap {
        let width: Int
        let height: Int
        /// Source pixels per map pixel.
        let factor: Int
        /// Smoothed over 3 × 3 map pixels.
        let values: [UInt8]
        /// The paper's grey under each map pixel.
        let paper: [Float]
    }

    /// The tints of the page `gray`, and `ink` (its thresholded, cleaned bitmap of the same size) parted into print
    /// and the texture of the tints: `nil` when the page has none.
    /// - Returns: The tints with their pixels, and `ink` without the scribble the threshold makes of a tint's own
    ///   grain and rim (only on the tints).
    /// - Parameter keepingTintsWithPrint: `false` leaves a tint that has print on it out, with its ink as it is.
    public func detect(
        in gray: borrowing GrayscaleBuffer, ink: borrowing BinaryBitmap, keepingTintsWithPrint: Bool = true
    ) -> (layer: TintLayer, print: BinaryBitmap)? {
        precondition(gray.width == ink.width && gray.height == ink.height, "the bitmap must be the page's own")
        guard gray.width >= 64, gray.height >= 64 else { return nil }
        let map = Self.lightnessMap(of: gray)
        let found = regions(in: map)
        guard !found.isEmpty else { return nil }

        var mask = BinaryBitmap(width: gray.width, height: gray.height, initialBlack: false)
        var print = copy ink
        var regions: [TintRegion] = []
        let bounds = Rect2I(x: 0, y: 0, width: gray.width, height: gray.height)
        let f = map.factor, margin = 4
        for region in found {
            // The outline at the page's own resolution: where the lightness, interpolated, crosses half way between
            // the tint and the paper.
            let box = Rect2I(
                minX: (region.box.minX - margin) * f, minY: (region.box.minY - margin) * f,
                maxX: (region.box.maxX + margin) * f, maxY: (region.box.maxY + margin) * f
            )
            guard let page = box.clamped(to: bounds), !page.isEmpty else { continue }
            let filled = Self.fillingHoles(of: region.mask)
            var near = BinaryBitmap(width: region.mask.width + 2 * margin, height: region.mask.height + 2 * margin, initialBlack: false)
            near.blit(from: filled, at: Point2I(x: margin, y: margin))
            near = BinaryMorphology.dilateBrick(near, width: 3, height: 3)
            var pixels = BinaryBitmap(width: page.width, height: page.height, initialBlack: false)
            for y in 0..<page.height {
                for x in 0..<page.width {
                    let px = page.minX + x, py = page.minY + y
                    let mx = px / f - (region.box.minX - margin), my = py / f - (region.box.minY - margin)
                    guard mx >= 0, my >= 0, mx < near.width, my < near.height, near[mx, my] else { continue }
                    if map.interpolated(x: px, y: py) < region.outlineLevel { pixels[x, y] = true }
                }
            }
            // Pinholes of the grain are part of the tint.
            pixels = BinaryMorphology.closeBrick(pixels, width: 2 * f + 1, height: 2 * f + 1, borderFillBlack: false)
            // The rim of a printed tint is a row of screen dots; a plain shape gets the outline they stand for. One with
            // holes keeps every pixel, for the holes may be letters.
            if filled == region.mask {
                let side = 6 * f + 1
                pixels = BinaryMorphology.closeBrick(pixels, width: side, height: side, borderFillBlack: false)
                pixels = BinaryMorphology.openBrick(pixels, width: side, height: side)
            }

            let area = pixels.countBlackPixels()
            guard area > 0 else { continue }
            guard region.lightness >= configuration.inkLightness * region.paper || Double(ink.cropped(to: page).bitwiseAnd(pixels).countBlackPixels())
                <= configuration.maximumInkedShare * Double(area) else { continue }

            // The ink on the tint: a piece with a core much darker than the tint is print and stays; the others are
            // the tint's grain and rim, which the threshold took for ink.
            let around = BinaryMorphology.dilateBrick(pixels, width: 2 * f + 1, height: 2 * f + 1)
            var printed = BinaryBitmap(width: page.width, height: page.height, initialBlack: false)
            var texture: [ConnectedComponentWithMask] = []
            var holdsPrint = false
            for piece in ConnectedComponentAnalyzer.extractComponentsWithMasks(from: ink.cropped(to: page)) {
                let origin = Point2I(x: piece.component.boundingBox.minX, y: piece.component.boundingBox.minY)
                var overlap = around.cropped(to: piece.component.boundingBox)
                overlap.formBitwiseAnd(piece.mask)
                let touching = overlap.countBlackPixels()
                guard touching > 0 else { continue }
                if hasDarkCore(piece, at: page, in: gray, map: map, tint: region.lightness) {
                    printed.blit(from: piece.mask, at: origin, blendMode: .or)
                    // A letter that only touches the outline does not lie on the tint.
                    if touching * 2 > piece.component.pixelCount { holdsPrint = true }
                } else if touching * 2 > piece.component.pixelCount {
                    texture.append(piece)
                }
            }
            if holdsPrint && !keepingTintsWithPrint { continue }
            for piece in texture {
                let b = piece.component.boundingBox
                for y in 0..<b.height {
                    for x in 0..<b.width where piece.mask[x, y] {
                        print[page.minX + b.minX + x, page.minY + b.minY + y] = false
                    }
                }
            }
            // A white rim of a pixel or two round the print keeps it apart from the dots.
            pixels = pixels.subtracting(BinaryMorphology.dilateBrick(printed, width: 2 * f + 1, height: 2 * f + 1))
            mask.blit(from: pixels, at: Point2I(x: page.minX, y: page.minY), blendMode: .or)
            regions.append(TintRegion(
                box: Rect2I(
                    minX: region.box.minX * f, minY: region.box.minY * f,
                    maxX: min(gray.width, region.box.maxX * f), maxY: min(gray.height, region.box.maxY * f)
                ),
                density: 1 - region.lightness / region.paper, holdsPrint: holdsPrint
            ))
        }
        guard !regions.isEmpty else { return nil }
        Self.harmonize(&regions)
        return (TintLayer(regions: regions, mask: mask), print)
    }

    /// The squares of one ornament were printed with one tint: densities closer than 0.05 to each other on a page get
    /// their mean, weighted by area, so that the scan's unevenness does not show between them.
    static func harmonize(_ regions: inout [TintRegion]) {
        let order = regions.indices.sorted { regions[$0].density < regions[$1].density }
        var group: [Int] = []
        func close(_ regions: inout [TintRegion]) {
            let area = group.reduce(0.0) { $0 + Double(regions[$1].box.area) }
            let mean = group.reduce(0.0) { $0 + regions[$1].density * Double(regions[$1].box.area) } / max(1, area)
            for i in group { regions[i].density = mean }
            group = []
        }
        for i in order {
            if let first = group.first, regions[i].density - regions[first].density > 0.05 { close(&regions) }
            group.append(i)
        }
        close(&regions)
    }

    /// Whether a piece of ink has a core (3 × 3 page pixels) at most half as light as the tint it lies on.
    private func hasDarkCore(
        _ piece: ConnectedComponentWithMask, at page: Rect2I, in gray: borrowing GrayscaleBuffer, map: LightnessMap, tint: Double
    ) -> Bool {
        let b = piece.component.boundingBox
        for y in 0..<b.height {
            for x in 0..<b.width where piece.mask[x, y] {
                let px = page.minX + b.minX + x, py = page.minY + b.minY + y
                guard px > 0, py > 0, px < gray.width - 1, py < gray.height - 1 else { continue }
                var sum = 0
                for dy in -1...1 { for dx in -1...1 { sum += Int(gray.pixels[(py + dy) * gray.width + px + dx]) } }
                let mx = min(map.width - 1, px / map.factor), my = min(map.height - 1, py / map.factor)
                if Double(sum) / 9 < 0.5 * tint * Double(map.paper[my * map.width + mx]) { return true }
            }
        }
        return false
    }

    /// A region that passed the tests, in map pixels.
    struct Found {
        var box: Rect2I
        var mask: BinaryBitmap
        var lightness: Double
        /// The lightness of the paper beside it.
        var paper: Double
        /// The lightness (0...255) half way between the tint and the paper.
        var outlineLevel: Double
    }

    private enum Grade {
        /// Falls a little short of a limit: a tint only beside a better twin.
        case weak
        /// Small, and not on clean paper: a tint only beside a twin that is not weak.
        case needsTwin
        case sure
    }

    /// The flat, sharp-edged regions of the map.
    func regions(in map: LightnessMap) -> [Found] {
        let width = map.width, height = map.height
        let scale = 300.0
        let low = UInt8(configuration.lightness.lowerBound * 255), high = UInt8(configuration.lightness.upperBound * 255)
        let brick = max(3, Int((configuration.minimumThicknessInches * scale).rounded()))
        let minSide = Int((configuration.minimumSideInches * scale).rounded())

        var band = BinaryBitmap(width: width, height: height, initialBlack: false)
        for y in 0..<height {
            for x in 0..<width {
                let v = map.values[y * width + x]
                if v > low && v < high { band[x, y] = true }
            }
        }
        let cores = BinaryMorphology.openBrick(band, width: brick, height: brick, borderFillBlack: false)
        var graded: [(region: Found, grade: Grade)] = []
        for candidate in ConnectedComponentAnalyzer.extractComponentsWithMasks(from: cores) {
            // Cut the candidate again at half its own contrast: two squares a hair apart come apart, and the soft foot
            // of the outline stays out.
            let b = candidate.component.boundingBox
            guard let around = Rect2I(minX: b.minX - 12, minY: b.minY - 12, maxX: b.maxX + 12, maxY: b.maxY + 12)
                .clamped(to: Rect2I(x: 0, y: 0, width: width, height: height)) else { continue }
            var place = BinaryBitmap(width: around.width, height: around.height, initialBlack: false)
            place.blit(from: candidate.mask, at: Point2I(x: b.minX - around.minX, y: b.minY - around.minY))
            var levels = Histogram()
            forEachPixel(of: place) { x, y in levels.add(map.values[(around.minY + y) * width + around.minX + x]) }
            let cut = (255 + Double(levels.percentile(0.5))) / 2
            place = BinaryMorphology.dilateBrick(place, width: 9, height: 9)
            var kept = BinaryBitmap(width: around.width, height: around.height, initialBlack: false)
            forEachPixel(of: place) { x, y in
                let v = map.values[(around.minY + y) * width + around.minX + x]
                if v > low && Double(v) < cut { kept[x, y] = true }
            }
            kept = BinaryMorphology.openBrick(kept, width: brick, height: brick, borderFillBlack: false)
            for piece in ConnectedComponentAnalyzer.extractComponentsWithMasks(from: kept) {
                let p = piece.component.boundingBox
                let box = Rect2I(x: around.minX + p.minX, y: around.minY + p.minY, width: p.width, height: p.height)
                guard min(box.width, box.height) >= minSide,
                      box.minX > 2, box.minY > 2, box.maxX < width - 2, box.maxY < height - 2,
                      Double(map.paper[(box.minY + box.height / 2) * width + box.minX + box.width / 2]) >= configuration.minimumPaperLevel,
                      let grade = grade(piece.mask, at: box, in: map) else { continue }
                graded.append((
                    Found(box: box, mask: piece.mask, lightness: grade.lightness, paper: grade.paper, outlineLevel: (grade.paper + grade.lightness) / 2 * 255),
                    grade.grade
                ))
            }
        }
        // One square of an ornament whose outline is a little less sharp than its neighbours' belongs to them.
        return graded.indices.filter { i in
            graded[i].grade == .sure || graded.indices.contains { j in
                j != i && graded[j].grade != .weak && Self.areSiblings(graded[j].region, graded[i].region)
            }
        }.map { graded[$0].region }
    }

    /// Whether two regions are of one size and lightness and stand close to each other in a row or a column.
    private static func areSiblings(_ a: Found, _ b: Found) -> Bool {
        let dx = abs(a.box.minX - b.box.minX), dy = abs(a.box.minY - b.box.minY)
        func close(_ p: Int, _ q: Int) -> Bool { abs(Double(p - q)) <= 0.15 * Double(p) + 1.2 }
        return close(a.box.width, b.box.width) && close(a.box.height, b.box.height) && abs(a.lightness - b.lightness) <= 0.06
            && ((4 * dx <= a.box.width && 2 * dy <= 5 * a.box.height) || (4 * dy <= a.box.height && 2 * dx <= 5 * a.box.width))
    }

    /// The lightness (0...1) of a region that is flat, lighter than ink and sharply bounded, and that of the paper
    /// beside it; `nil` when it is not one.
    private func grade(_ mask: BinaryBitmap, at box: Rect2I, in map: LightnessMap) -> (lightness: Double, paper: Double, grade: Grade)? {
        let side = min(box.width, box.height)
        let isSmall = Double(side) < configuration.smallSideInches * 300
        // The outline is the outer one: letters on a shaded box are holes in it.
        let filled = Self.fillingHoles(of: mask)
        if isSmall {
            guard Double(max(box.width, box.height)) <= configuration.maximumAspectOfSmall * Double(side),
                  Double(filled.countBlackPixels()) >= configuration.minimumFillOfSmall * Double(box.area) else { return nil }
        }
        let pad = 10
        let w = box.width + 2 * pad, h = box.height + 2 * pad
        var m = BinaryBitmap(width: w, height: h, initialBlack: false)
        m.blit(from: mask, at: Point2I(x: pad, y: pad))
        func value(_ x: Int, _ y: Int) -> UInt8? {
            let mx = box.minX - pad + x, my = box.minY - pad + y
            guard mx >= 0, my >= 0, mx < map.width, my < map.height else { return nil }
            return map.values[my * map.width + mx]
        }

        let inner = BinaryMorphology.erodeBrick(m, width: 7, height: 7, borderFillBlack: false)
        var levels = Histogram()
        // Sums over 12 × 12 tiles, for the drift.
        let tilesAcross = w / 12 + 1
        var sums = [Double](repeating: 0, count: tilesAcross * (h / 12 + 1)), counts = [Int](repeating: 0, count: tilesAcross * (h / 12 + 1))
        forEachPixel(of: inner) { x, y in
            guard let v = value(x, y) else { return }
            levels.add(v)
            sums[y / 12 * tilesAcross + x / 12] += Double(v)
            counts[y / 12 * tilesAcross + x / 12] += 1
        }
        guard levels.count >= 30 else { return nil }
        let lightness = Double(levels.percentile(0.5)) / 255
        let spread = levels.spread
        guard configuration.lightness.contains(lightness), spread <= configuration.maximumSpread else { return nil }
        if side >= 36 {
            let means = zip(sums, counts).filter { $0.1 >= 48 }.map { $0.0 / Double($0.1) }.sorted()
            if means.count >= 2 {
                let trim = means.count / 33
                guard (means[means.count - 1 - trim] - means[trim]) / 255 <= configuration.maximumDrift else { return nil }
            }
        }

        // The paper beside it: 4 to 7 pixels outside the outline.
        m.blit(from: filled, at: Point2I(x: pad, y: pad))
        let one = BinaryMorphology.dilateBrick(m, width: 3, height: 3)
        let two = BinaryMorphology.dilateBrick(m, width: 5, height: 5)
        let three = BinaryMorphology.dilateBrick(m, width: 7, height: 7)
        var beside = Histogram(), atTwo = Histogram()
        forEachPixel(of: BinaryMorphology.dilateBrick(m, width: 15, height: 15).subtracting(three)) { x, y in value(x, y).map { beside.add($0) } }
        forEachPixel(of: two.subtracting(one)) { x, y in value(x, y).map { atTwo.add($0) } }
        guard beside.count >= 20, atTwo.count > 0 else { return nil }
        let paper = Double(beside.percentile(0.5)) / 255
        let contrast = 1 - lightness / max(0.01, paper)
        guard paper >= 0.80, contrast >= (isSmall ? configuration.minimumContrastOfSmall : configuration.minimumContrast),
              contrast >= 5 * spread else { return nil }
        let step = (Double(atTwo.percentile(0.5)) / 255 - lightness) / (paper - lightness)

        // The outline: 3 pixels outside it, most of the step to the paper is done.
        let level = (lightness + 0.75 * (paper - lightness)) * 255
        var sharp = 0, total = 0
        forEachPixel(of: three.subtracting(two)) { x, y in
            total += 1
            for ny in max(0, y - 1)...min(h - 1, y + 1) {
                for nx in max(0, x - 1)...min(w - 1, x + 1) where !one[nx, ny] {
                    if let v = value(nx, ny), Double(v) > level { sharp += 1; return }
                }
            }
        }
        guard total > 0 else { return nil }
        let share = Double(sharp) / Double(total)
        guard share >= 0.60, step >= 0.65 else { return nil }
        guard share >= configuration.minimumSharpOutline, step >= configuration.minimumStepAtTwoPixels,
              contrast >= configuration.minimumContrastToSpread * spread else { return (lightness, paper, .weak) }
        return (lightness, paper, isSmall && beside.spread > configuration.maximumPaperSpreadOfSmall ? .needsTwin : .sure)
    }

    /// `mask` with its holes black. A white frame round it keeps a gap that opens at its bounds outside.
    private static func fillingHoles(of mask: borrowing BinaryBitmap) -> BinaryBitmap {
        var framed = BinaryBitmap(width: mask.width + 2, height: mask.height + 2, initialBlack: false)
        framed.blit(from: mask, at: Point2I(x: 1, y: 1))
        return SeedFill.fillHoles(in: framed).cropped(to: Rect2I(x: 1, y: 1, width: mask.width, height: mask.height))
    }

    /// Calls `body` for every black pixel.
    private func forEachPixel(of bitmap: borrowing BinaryBitmap, _ body: (Int, Int) -> Void) {
        for y in 0..<bitmap.height {
            for col in 0..<bitmap.wordsPerRow {
                var word = bitmap.words[y * bitmap.wordsPerRow + col]
                while word != 0 {
                    let bit = word.leadingZeroBitCount
                    body(col * 64 + bit, y)
                    word &= ~(UInt64(1) << (63 - bit))
                }
            }
        }
    }

    private struct Histogram {
        var bins = [Int](repeating: 0, count: 256)
        var count = 0
        mutating func add(_ v: UInt8) { bins[Int(v)] += 1; count += 1 }
        mutating func remove(_ v: UInt8) { bins[Int(v)] -= 1; count -= 1 }
        /// A standard deviation estimated from the 10th and 90th percentile, as a share of 255.
        var spread: Double { Double(percentile(0.9) - percentile(0.1)) / 2.56 / 255 }
        func percentile(_ p: Double) -> Int {
            let rank = max(1, Int((p * Double(count)).rounded(.up)))
            var sum = 0
            for v in 0..<256 { sum += bins[v]; if sum >= rank { return v } }
            return 255
        }
    }

    /// The page reduced to about 300 DPI, divided by the paper round each pixel: the 70th percentile of the lightest
    /// values of 8 × 8 tiles in a window of 4 in, smoothed. The window is wider than most shaded boxes, so a tint is
    /// measured against the paper round it.
    static func lightnessMap(of gray: borrowing GrayscaleBuffer) -> LightnessMap {
        let f = max(1, Int((Double(max(72, gray.dpi)) / 300).rounded()))
        let w = gray.width / f, h = gray.height / f
        var small = [Float](repeating: 0, count: w * h)
        gray.pixels.withUnsafeBufferPointer { src in
            for y in 0..<h {
                for x in 0..<w {
                    var sum = 0
                    for dy in 0..<f { for dx in 0..<f { sum += Int(src[(y * f + dy) * gray.width + x * f + dx]) } }
                    small[y * w + x] = Float(sum) / Float(f * f)
                }
            }
        }

        // The paper, on 8 × 8 tiles.
        let k = 8, tw = (w + k - 1) / k, th = (h + k - 1) / k
        var lightest = [UInt8](repeating: 0, count: tw * th)
        for y in 0..<h { for x in 0..<w {
            let t = y / k * tw + x / k
            lightest[t] = max(lightest[t], UInt8(small[y * w + x]))
        } }
        let r = 75
        var level = [Float](repeating: 0, count: tw * th)
        for ty in 0..<th {
            var window = Histogram()
            let rows = max(0, ty - r)...min(th - 1, ty + r)
            for tx in 0...min(tw - 1, r) { for y in rows { window.add(lightest[y * tw + tx]) } }
            for tx in 0..<tw {
                level[ty * tw + tx] = Float(max(1, window.percentile(0.7)))
                if tx + r + 1 < tw { for y in rows { window.add(lightest[y * tw + tx + r + 1]) } }
                if tx - r >= 0 { for y in rows { window.remove(lightest[y * tw + tx - r]) } }
            }
        }
        level = boxMean(boxMean(level, width: tw, height: th, radius: 7, horizontal: true), width: tw, height: th, radius: 7, horizontal: false)

        var paper = [Float](repeating: 1, count: w * h)
        var values = [UInt8](repeating: 255, count: w * h)
        let smooth = boxMean(boxMean(small, width: w, height: h, radius: 1, horizontal: true), width: w, height: h, radius: 1, horizontal: false)
        for y in 0..<h {
            let fy = max(0, min(Float(th - 1), (Float(y) + 0.5) / Float(k) - 0.5)), y0 = Int(fy), y1 = min(th - 1, y0 + 1), ay = fy - Float(y0)
            for x in 0..<w {
                let fx = max(0, min(Float(tw - 1), (Float(x) + 0.5) / Float(k) - 0.5)), x0 = Int(fx), x1 = min(tw - 1, x0 + 1), ax = fx - Float(x0)
                let top = level[y0 * tw + x0] * (1 - ax) + level[y0 * tw + x1] * ax
                let bottom = level[y1 * tw + x0] * (1 - ax) + level[y1 * tw + x1] * ax
                let p = max(1, top * (1 - ay) + bottom * ay)
                paper[y * w + x] = p
                values[y * w + x] = UInt8(max(0, min(255, (smooth[y * w + x] / p * 255).rounded())))
            }
        }
        return LightnessMap(width: w, height: h, factor: f, values: values, paper: paper)
    }

    /// The mean over `2 * radius + 1` values along one axis (fewer at the ends).
    private static func boxMean(_ v: [Float], width: Int, height: Int, radius: Int, horizontal: Bool) -> [Float] {
        var out = v
        let lines = horizontal ? height : width, length = horizontal ? width : height
        let step = horizontal ? 1 : width, lineStep = horizontal ? width : 1
        for line in 0..<lines {
            let base = line * lineStep
            var sum: Double = 0
            var n = 0
            for i in 0..<min(length, radius) { sum += Double(v[base + i * step]); n += 1 }
            for i in 0..<length {
                if i + radius < length { sum += Double(v[base + (i + radius) * step]); n += 1 }
                if i - radius - 1 >= 0 { sum -= Double(v[base + (i - radius - 1) * step]); n -= 1 }
                out[base + i * step] = Float(sum / Double(max(1, n)))
            }
        }
        return out
    }
}

extension TintDetector.LightnessMap {
    /// The lightness at a pixel of the page, interpolated between the map's pixels.
    func interpolated(x: Int, y: Int) -> Double {
        let fx = max(0, min(Double(width - 1), (Double(x) + 0.5) / Double(factor) - 0.5))
        let fy = max(0, min(Double(height - 1), (Double(y) + 0.5) / Double(factor) - 0.5))
        let x0 = Int(fx), y0 = Int(fy), x1 = min(width - 1, x0 + 1), y1 = min(height - 1, y0 + 1)
        let ax = fx - Double(x0), ay = fy - Double(y0)
        let top = Double(values[y0 * width + x0]) * (1 - ax) + Double(values[y0 * width + x1]) * ax
        let bottom = Double(values[y1 * width + x0]) * (1 - ax) + Double(values[y1 * width + x1]) * ax
        return top * (1 - ay) + bottom * ay
    }
}

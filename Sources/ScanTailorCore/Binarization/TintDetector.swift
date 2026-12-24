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
        /// The same for an area at least `wideSideInches` wide that fills three quarters of its bounds. A sharp made-up scan
        /// has 0.87, one at 300 DPI brought to 600 less than 0.84.
        public var minimumStepOfWide = 0.65
        /// The darkest paper (grey level) that counts as paper: the ground of a dark cover does not.
        public var minimumPaperLevel = 128.0
        /// A region that the threshold has drawn to more than this share is print that is not lost: grey or coloured
        /// type, a bullet or a full stop stays the solid ink it is.
        public var maximumInkedShare = 0.60
        /// The squares of one ornament, printed lighter than this share of the paper, are drawn by the threshold in part
        /// or not at all, as the scan is a little darker or lighter. They get dots in place of that scribble unless it has
        /// drawn every one of them to `solidShare`.
        public var inkLightness = 0.60
        public var solidShare = 0.90
        /// The ink that the threshold makes of the rim of a wide tint: up to this share of it.
        public var maximumRimShare = 0.10
        /// A piece of ink on a tint is print when its darkest 3 × 3 pixels are darker than this share of the tint.
        public var printLightness = 0.90
        /// The same for a small piece at the outline of a tint without other print: the rim that the threshold makes of the
        /// tint itself is lighter than a dash, a tick or a figure there.
        public var outlinePrintLightness = 0.80
        /// The darkest tint (share of ink) that takes dots round the print on it: on a darker one they would bury it.
        public var maximumDensityUnderPrint = 0.50
        /// A region within this distance of the edge of the scan that runs along a third of that edge, or is a strip (this
        /// many times as long as it is wide, and narrower than `stripWidthInches`), may be the page stack, the lid or
        /// the facing page.
        public var edgeMarginInches = 0.25
        public var stripAspect = 8.0
        public var stripWidthInches = 0.25
        /// The least side of a tint whose rim crumbs are taken for its own, and of an uneven region that is named.
        public var wideSideInches = 0.25
        /// The least share of the outline of a wide grey area that is a step, for it to be named: a box with a gradient fades
        /// out on one side (0.67 and more on made-up ones; a soft stain 0.05).
        public var minimumSharpShareOfArea = 0.60
        /// A region of this many square inches that holds nine tenths of the page's ink may be a sheet on a white bed.
        public var sheetSquareInches = 4.0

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

    /// What the search finds on a page.
    public struct Findings: Sendable {
        /// The tints to draw with their pixels (no region when there are none).
        public var layer: TintLayer
        /// The page's ink without the scribble that the threshold makes of a tint's own grain and rim.
        public var print: BinaryBitmap
        /// Flat grey areas that are not drawn, because they may be paper or a shadow, or because dots would bury the
        /// print on them. Their ink is untouched.
        public var doubtful: [Rect2I]
    }

    /// The tints of the page `gray`, and `ink` parted into print and the texture of the tints: see
    /// ``search(in:ink:keepingTintsWithPrint:)``; `nil` when the page has none to draw.
    public func detect(
        in gray: borrowing GrayscaleBuffer, ink: borrowing BinaryBitmap, keepingTintsWithPrint: Bool = true
    ) -> (layer: TintLayer, print: BinaryBitmap)? {
        let found = search(in: gray, ink: ink, keepingTintsWithPrint: keepingTintsWithPrint)
        return found.layer.regions.isEmpty ? nil : (found.layer, found.print)
    }

    /// Looks for the tints of the page `gray`, whose thresholded, cleaned bitmap of the same size is `ink`.
    ///
    /// Print is never taken from `ink`: what leaves it is only the scribble that the threshold makes of a tint itself,
    /// which the dots replace. That is the ink of an ornament of equal squares, and on a wide tint the crumbs and streaks
    /// along its outer outline. Everything else stays, and the tint's pixels leave it out.
    /// - Parameter keepingTintsWithPrint: `false` leaves a tint that has print on it out, with its ink as it is.
    public func search(
        in gray: borrowing GrayscaleBuffer, ink: borrowing BinaryBitmap, keepingTintsWithPrint: Bool = true
    ) -> Findings {
        precondition(gray.width == ink.width && gray.height == ink.height, "the bitmap must be the page's own")
        guard gray.width >= 64, gray.height >= 64 else {
            return Findings(layer: TintLayer(regions: [], mask: BinaryBitmap(width: gray.width, height: gray.height, initialBlack: false)), print: copy ink, doubtful: [])
        }
        let page = Self.reduced(gray), map = Self.lightnessMap(of: page), f = map.factor
        var findings = tints(in: gray, ink: ink, map: map, keepingTintsWithPrint: keepingTintsWithPrint)
        // Whatever kept a wide grey area from being drawn, it is named.
        for other in [map, Self.pageWideMap(of: page)] {
            let known = (findings.layer.regions.map(\.box) + findings.doubtful).map { Rect2I(minX: $0.minX / f, minY: $0.minY / f, maxX: ($0.maxX + f - 1) / f, maxY: ($0.maxY + f - 1) / f) }
            findings.doubtful += greyAreas(in: other, ink: ink, known: known).map {
                Rect2I(minX: $0.minX * f, minY: $0.minY * f, maxX: min(gray.width, $0.maxX * f), maxY: min(gray.height, $0.maxY * f))
            }
        }
        return findings
    }

    /// The tints to draw, the print without their scribble, and the regions that have what a tint has but for one thing.
    private func tints(in gray: borrowing GrayscaleBuffer, ink: borrowing BinaryBitmap, map: LightnessMap, keepingTintsWithPrint: Bool) -> Findings {
        var mask = BinaryBitmap(width: gray.width, height: gray.height, initialBlack: false)
        var print = copy ink
        let f = map.factor, margin = 4
        let bounds = Rect2I(x: 0, y: 0, width: gray.width, height: gray.height)
        func pageBox(_ box: Rect2I) -> Rect2I {
            Rect2I(minX: box.minX * f, minY: box.minY * f, maxX: min(gray.width, box.maxX * f), maxY: min(gray.height, box.maxY * f))
        }
        let candidates = regions(in: map)
        var doubtful = candidates.doubtful.map(pageBox)
        let found = candidates.sure
        guard !found.isEmpty else { return Findings(layer: TintLayer(regions: [], mask: mask), print: print, doubtful: doubtful) }

        let shares = found.map { inkedShare(of: $0, ink: ink, factor: f) }
        let ornaments = ornaments(among: found, shares: shares, ink: ink, gray: gray, map: map)
        let inkPixels = ink.countBlackPixels()
        var regions: [TintRegion] = []
        for (i, region) in found.enumerated() {
            // What the threshold has drawn is not lost, whatever its lightness.
            let isOrnament = ornaments.contains(i)
            guard isOrnament || shares[i] <= configuration.maximumInkedShare else { continue }
            let place = place(of: region, inkInside: ink.cropped(to: pageBox(region.box)).countBlackPixels(), inkPixels: inkPixels, map: map)
            if place == .paper { continue }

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
            guard pixels.countBlackPixels() > 0 else { continue }

            // The ink on the tint: print, which stays, and the tint's own scribble, which the dots replace.
            let whole = Self.fillingHoles(of: pixels)
            let around = BinaryMorphology.dilateBrick(pixels, width: 2 * f + 1, height: 2 * f + 1)
            let inside = BinaryMorphology.erodeBrick(whole, width: 16 * f + 1, height: 16 * f + 1, borderFillBlack: false)
            let scribbles = isOrnament || isWide(region, share: shares[i])
            // White lettering on the tint: the threshold draws a black halo round it, which is all that shows it.
            let lettering = BinaryMorphology.dilateBrick(whole.subtracting(pixels), width: 4 * f + 1, height: 4 * f + 1)
            var printed = BinaryBitmap(width: page.width, height: page.height, initialBlack: false)
            var crumbs: [(piece: ConnectedComponentWithMask, core: Double)] = []
            var texture: [ConnectedComponentWithMask] = []
            var holdsPrint = false
            var halo = BinaryBitmap(width: page.width, height: page.height, initialBlack: false)
            for piece in ConnectedComponentAnalyzer.extractComponentsWithMasks(from: ink.cropped(to: page)) {
                let b = piece.component.boundingBox
                var overlap = around.cropped(to: b)
                overlap.formBitwiseAnd(piece.mask)
                let touching = overlap.countBlackPixels()
                guard touching > 0 else { continue }
                let core = darkestCore(of: piece, at: page, in: gray, map: map) / region.lightness
                // A letter that only touches the outline does not lie on the tint.
                let liesOnIt = touching * 2 > piece.component.pixelCount
                var deep = inside.cropped(to: b)
                deep.formBitwiseAnd(piece.mask)
                let isDeep = deep.countBlackPixels() * 2 > piece.component.pixelCount
                // A dash, a tick or a figure at the outline is darker than the rim that the threshold makes of the tint.
                // In the small square of an ornament the scribble is as dark, but it lies along the outline in crumbs.
                let isPrint = isOrnament && 4 * max(region.box.width, region.box.height) * f <= gray.dpi
                    ? isFigure(piece, square: whole, lightness: region.lightness, at: page, in: gray, map: map) : core < configuration.outlinePrintLightness
                if isPrint || core < 0.5 || (core < configuration.printLightness && (isDeep || 4 * max(b.width, b.height) > gray.dpi)) {
                    printed.blit(from: piece.mask, at: Point2I(x: b.minX, y: b.minY), blendMode: .or)
                    if liesOnIt { holdsPrint = true }
                } else if liesOnIt && scribbles && (isOrnament || (!isDeep && lettering.cropped(to: b).bitwiseAnd(piece.mask).countBlackPixels() == 0)) {
                    if core < configuration.printLightness { crumbs.append((piece, core)) } else { texture.append(piece) }
                } else if liesOnIt { halo.blit(from: piece.mask, at: Point2I(x: b.minX, y: b.minY), blendMode: .or) }
            }
            // A dark crumb on the outline is a dot of the tint's rim, but beside print it may be a comma or a hyphen.
            if holdsPrint {
                for (piece, _) in crumbs {
                    let b = piece.component.boundingBox
                    printed.blit(from: piece.mask, at: Point2I(x: b.minX, y: b.minY), blendMode: .or)
                }
            } else {
                texture += crumbs.map(\.piece)
            }
            let density = 1 - region.lightness / region.paper
            if place == .doubtful || (place == .edge && !holdsPrint) || (holdsPrint && density > configuration.maximumDensityUnderPrint) {
                doubtful.append(pageBox(region.box))
                continue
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
            // White lettering: its strokes are the gaps in the halo, and dots in them would close them.
            if halo.countBlackPixels() > 0 {
                pixels = pixels.subtracting(BinaryMorphology.closeBrick(halo, width: 12 * f + 1, height: 12 * f + 1, borderFillBlack: false))
            }
            mask.blit(from: pixels, at: Point2I(x: page.minX, y: page.minY), blendMode: .or)
            regions.append(TintRegion(box: pageBox(region.box), density: density, holdsPrint: holdsPrint))
        }
        mask = mask.subtracting(print)
        Self.harmonize(&regions)
        return Findings(layer: TintLayer(regions: regions, mask: mask), print: print, doubtful: doubtful)
    }

    /// The share of the region that `ink` draws, read at the middle of every map pixel.
    private func inkedShare(of region: Found, ink: borrowing BinaryBitmap, factor f: Int) -> Double {
        var inked = 0, total = 0
        forEachPixel(of: region.mask) { x, y in
            total += 1
            if ink[(region.box.minX + x) * f + f / 2, (region.box.minY + y) * f + f / 2] { inked += 1 }
        }
        return total > 0 ? Double(inked) / Double(total) : 0
    }

    private static func isSquare(_ region: Found) -> Bool {
        let w = region.box.width, h = region.box.height
        return 4 * max(w, h) <= 5 * min(w, h) + 4 && Double(region.mask.countBlackPixels()) >= 0.92 * Double(region.box.area)
    }

    /// The light squares that stand in a row or a column with others of their size and lightness and that the threshold
    /// has not drawn solid: an ornament. A square that stands alone may be a bullet, and those beside pale letters are
    /// a full stop, a colon or an ellipsis; they are print, like the letters.
    private func ornaments(
        among found: [Found], shares: [Double], ink: borrowing BinaryBitmap, gray: borrowing GrayscaleBuffer, map: LightnessMap
    ) -> Set<Int> {
        let squares = found.indices.filter { Self.isSquare(found[$0]) && found[$0].lightness >= configuration.inkLightness * found[$0].paper }
        var ornaments: Set<Int> = [], seen: Set<Int> = []
        for first in squares where !seen.contains(first) {
            var group = [first], next = 0
            seen.insert(first)
            while next < group.count {
                for j in squares where !seen.contains(j) && Self.areSiblings(found[group[next]], found[j]) { group.append(j); seen.insert(j) }
                next += 1
            }
            if group.count > 1, group.contains(where: { shares[$0] < configuration.solidShare }),
               !standsBesidePaleType(group.map { found[$0] }, ink: ink, gray: gray, map: map) { ornaments.formUnion(group) }
        }
        return ornaments
    }

    /// Whether a piece of ink of the lightness of `squares`, and longer than they are, stands in their line (0.3 in to
    /// the sides, 0.1 in up and down).
    private func standsBesidePaleType(
        _ squares: [Found], ink: borrowing BinaryBitmap, gray: borrowing GrayscaleBuffer, map: LightnessMap
    ) -> Bool {
        let f = map.factor
        guard let first = squares.first else { return false }
        let all = squares.dropFirst().reduce(first.box) { $0.union($1.box) }
        let around = Rect2I(minX: (all.minX - 90) * f, minY: (all.minY - 30) * f, maxX: (all.maxX + 90) * f, maxY: (all.maxY + 30) * f)
        guard let page = around.clamped(to: Rect2I(x: 0, y: 0, width: gray.width, height: gray.height)), !page.isEmpty else { return false }
        let side = max(first.box.width, first.box.height) * f
        return ConnectedComponentAnalyzer.extractComponentsWithMasks(from: ink.cropped(to: page)).contains { piece in
            let b = piece.component.boundingBox
            guard 2 * max(b.width, b.height) >= 3 * side else { return false }
            let box = Rect2I(x: page.minX + b.minX, y: page.minY + b.minY, width: b.width, height: b.height)
            // A square of the group whose scribble runs into something is no letter.
            guard !squares.contains(where: { s in
                let own = Rect2I(minX: s.box.minX * f, minY: s.box.minY * f, maxX: s.box.maxX * f, maxY: s.box.maxY * f)
                return own.intersection(box).map { !$0.isEmpty } ?? false
            }) else { return false }
            return abs(darkestCore(of: piece, at: page, in: gray, map: map) - first.lightness) <= 0.10
        }
    }

    /// Whether a piece of ink on a square of an ornament is a figure in it, not the threshold's scribble: it is dark 0.008 in
    /// or more inside the outline, where the screen dots of a rim do not reach. The scribble has 0.82 of the lightness of
    /// the square there or more (186 pieces on the 16 scans of long.2015), a figure 0.76 or less.
    private func isFigure(
        _ piece: ConnectedComponentWithMask, square: borrowing BinaryBitmap, lightness: Double,
        at page: Rect2I, in gray: borrowing GrayscaleBuffer, map: LightnessMap
    ) -> Bool {
        let brick = 2 * Int((0.008 * Double(gray.dpi)).rounded()) + 1
        var part = BinaryMorphology.erodeBrick(square, width: brick, height: brick, borderFillBlack: false).cropped(to: piece.component.boundingBox)
        part.formBitwiseAnd(piece.mask)
        let inner = ConnectedComponentWithMask(component: piece.component, mask: part)
        return darkestCore(of: inner, at: page, in: gray, map: map) / lightness < configuration.outlinePrintLightness
    }

    /// Whether a region is an area, not a bullet or a stroke of pale type: the threshold has drawn hardly more than its
    /// rim, it is at least 0.25 in wide, and it is a filled shape or more than half an inch across.
    private func isWide(_ region: Found, share: Double) -> Bool {
        let side = Double(min(region.box.width, region.box.height)), area = Double(region.box.area)
        return share <= configuration.maximumRimShare && side >= configuration.wideSideInches * 300
            && (side >= 150 || Double(region.mask.countBlackPixels()) >= 0.75 * area
                || Double(Self.fillingHoles(of: region.mask).countBlackPixels()) >= 0.92 * area)
    }

    /// Where a region lies: `edge` is along the edge of the scan, where only print on it shows that it belongs to the page.
    private enum Place { case page, edge, doubtful, paper }

    /// Whether a region lies on the page, or may be the paper itself, or the edge of something beside it.
    private func place(of region: Found, inkInside: Int, inkPixels: Int, map: LightnessMap) -> Place {
        let box = region.box, width = map.width, height = map.height
        // A sheet on a white bed or a masked desk holds the page's print. A quarter of the scan with nothing outside it
        // is the paper; a smaller one, or one with a little ink beside it, could still be a shaded box.
        if Double(box.area) >= configuration.sheetSquareInches * 90_000, 10 * inkInside >= 9 * inkPixels {
            return 4 * box.area >= width * height && 200 * (inkPixels - inkInside) <= inkPixels ? .paper : .doubtful
        }
        let near = Int(configuration.edgeMarginInches * 300)
        let atSide = box.minX < near || box.maxX > width - near, atEnd = box.minY < near || box.maxY > height - near
        guard atSide || atEnd else { return .page }
        let side = Double(min(box.width, box.height)), long = Double(max(box.width, box.height))
        let isStrip = long >= configuration.stripAspect * side && side < configuration.stripWidthInches * 300
        let runsAlong = (atSide && 3 * box.height >= height) || (atEnd && 3 * box.width >= width)
        return isStrip ? .doubtful : runsAlong ? .edge : .page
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

    /// The lightness of the darkest 3 × 3 pixels round a pixel of a piece of ink, as a share of the paper's.
    private func darkestCore(
        of piece: ConnectedComponentWithMask, at page: Rect2I, in gray: borrowing GrayscaleBuffer, map: LightnessMap
    ) -> Double {
        let b = piece.component.boundingBox
        var darkest = Double.infinity
        for y in 0..<b.height {
            for x in 0..<b.width where piece.mask[x, y] {
                let px = page.minX + b.minX + x, py = page.minY + b.minY + y
                guard px > 0, py > 0, px < gray.width - 1, py < gray.height - 1 else { continue }
                var sum = 0
                for dy in -1...1 { for dx in -1...1 { sum += Int(gray.pixels[(py + dy) * gray.width + px + dx]) } }
                let mx = min(map.width - 1, px / map.factor), my = min(map.height - 1, py / map.factor)
                darkest = min(darkest, Double(sum) / 9 / Double(map.paper[my * map.width + mx]))
            }
        }
        return darkest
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
        /// Sharply bounded like a tint, but less even inside: not drawn.
        case doubtful
        /// Falls a little short of a limit: a tint only beside a better twin.
        case weak
        /// Small, and not on clean paper: a tint only beside a twin that is not weak.
        case needsTwin
        case sure
    }

    /// The flat, sharp-edged regions of the map, and the bounds of the doubtful ones.
    func regions(in map: LightnessMap) -> (sure: [Found], doubtful: [Rect2I]) {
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
        let sure = graded.indices.filter { i in
            graded[i].grade == .sure || (graded[i].grade != .doubtful && graded.indices.contains { j in
                j != i && (graded[j].grade == .sure || graded[j].grade == .needsTwin) && Self.areSiblings(graded[j].region, graded[i].region)
            })
        }
        return (sure.map { graded[$0].region }, graded.filter { $0.grade == .doubtful }.map(\.region.box))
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
        let pad = 18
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
        }
        guard levels.count >= 30 else { return nil }
        let lightness = Double(levels.percentile(0.5)) / 255
        // Pixels a tenth darker than the tint are the type on it and its soft edges, no unevenness of the tint.
        let floor = levels.percentile(0.5) - 25
        for v in 0..<max(0, floor) { levels.count -= levels.bins[v]; levels.bins[v] = 0 }
        forEachPixel(of: inner) { x, y in
            guard let v = value(x, y), Int(v) >= floor else { return }
            sums[y / 12 * tilesAcross + x / 12] += Double(v)
            counts[y / 12 * tilesAcross + x / 12] += 1
        }
        let spread = levels.spread
        guard configuration.lightness.contains(lightness), spread <= 2 * configuration.maximumSpread else { return nil }
        // Less even than a tint, but no picture: a wide area of this kind is not drawn, and is named.
        var isUneven = spread > configuration.maximumSpread
        // A wide patch of a darker grey is no type: a second tint that touches this one, or a picture.
        var holdsOtherGrey = false
        if side >= 36 {
            var darker = BinaryBitmap(width: w, height: h, initialBlack: false)
            var n = 0
            forEachPixel(of: inner) { x, y in n += 1; if let v = value(x, y), Int(v) < floor { darker[x, y] = true } }
            holdsOtherGrey = 50 * BinaryMorphology.openBrick(darker, width: 13, height: 13, borderFillBlack: false).countBlackPixels() > n
            if holdsOtherGrey { isUneven = true }
        }
        if side >= 36 {
            let means = zip(sums, counts).filter { $0.1 >= 48 }.map { $0.0 / Double($0.1) }.sorted()
            if means.count >= 2 {
                let trim = means.count / 33
                let drift = (means[means.count - 1 - trim] - means[trim]) / 255
                guard drift <= 2 * configuration.maximumDrift else { return nil }
                if drift > configuration.maximumDrift { isUneven = true }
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
        // A black rule round the tint: the paper lies beyond it, and the edge between the two is a sharp one.
        let dark = Int(lightness * 255) - 25
        var ruled = 0
        for v in 0..<max(0, dark) { ruled += atTwo.bins[v] }
        let isRuled = side >= 36 && 10 * ruled >= atTwo.count
        if isRuled {
            let old = beside
            beside = Histogram()
            forEachPixel(of: BinaryMorphology.dilateBrick(m, width: 33, height: 33).subtracting(BinaryMorphology.dilateBrick(m, width: 15, height: 15))) { x, y in
                if let v = value(x, y), Int(v) > dark { beside.add(v) }
            }
            if beside.count < 20 { beside = old }
            for v in 0..<max(0, dark) { atTwo.count -= atTwo.bins[v]; atTwo.bins[v] = 0 }
            if 5 * atTwo.count < ruled { atTwo = beside }
        }
        guard beside.count >= 20, atTwo.count > 0 else { return nil }
        let paper = Double(beside.percentile(0.5)) / 255
        let contrast = 1 - lightness / max(0.01, paper)
        guard paper >= 0.80, contrast >= (isSmall ? configuration.minimumContrastOfSmall : configuration.minimumContrast) else { return nil }
        if contrast < 5 * spread { isUneven = true }
        let step = (Double(atTwo.percentile(0.5)) / 255 - lightness) / (paper - lightness)

        // The outline: 3 pixels outside it, most of the step to the paper is done.
        let level = (lightness + 0.75 * (paper - lightness)) * 255
        var sharp = 0, total = 0
        forEachPixel(of: three.subtracting(two)) { x, y in
            total += 1
            for ny in max(0, y - 1)...min(h - 1, y + 1) {
                for nx in max(0, x - 1)...min(w - 1, x + 1) where !one[nx, ny] {
                    if let v = value(nx, ny), Double(v) > level || (isRuled && Int(v) < dark) { sharp += 1; return }
                }
            }
        }
        guard total > 0 else { return nil }
        let share = Double(sharp) / Double(total)
        guard share >= 0.60, step >= 0.65 else { return nil }
        // A scan at 300 DPI, or one that was turned by a hair, has a softer outline all round. On a wide, filled, even area
        // that is no stain.
        let isWideAndFull = Double(side) >= configuration.wideSideInches * 300 && 4 * filled.countBlackPixels() >= 3 * box.area
        if isUneven {
            // A stained or mottled stretch of old paper has a ragged outline.
            return isWideAndFull && share >= configuration.minimumSharpOutline && step >= configuration.minimumStepOfWide
                ? (lightness, paper, .doubtful) : nil
        }
        guard share >= configuration.minimumSharpOutline, step >= (isWideAndFull ? configuration.minimumStepOfWide : configuration.minimumStepAtTwoPixels),
              contrast >= configuration.minimumContrastToSpread * spread else {
            return (lightness, paper, .weak)
        }
        // A small spot, or a round or ragged one under 0.25 in, is a stain unless the paper round it is clean.
        let isSpot = isSmall || (Double(side) < configuration.wideSideInches * 300 && Double(filled.countBlackPixels()) < configuration.minimumFillOfSmall * Double(box.area))
        return (lightness, paper, isSpot && beside.spread > configuration.maximumPaperSpreadOfSmall ? .needsTwin : .sure)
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

    /// The page reduced to about 300 DPI.
    struct ReducedPage {
        let width: Int
        let height: Int
        let factor: Int
        /// Smoothed over 3 × 3 pixels.
        let smooth: [Float]
        /// The lightest value of every tile of 8 × 8 pixels.
        let lightest: [UInt8]
        static let tile = 8
        var tilesAcross: Int { (width + Self.tile - 1) / Self.tile }
        var tilesDown: Int { (height + Self.tile - 1) / Self.tile }
    }

    static func reduced(_ gray: borrowing GrayscaleBuffer) -> ReducedPage {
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
        let k = ReducedPage.tile, tw = (w + k - 1) / k, th = (h + k - 1) / k
        var lightest = [UInt8](repeating: 0, count: tw * th)
        for y in 0..<h { for x in 0..<w {
            let t = y / k * tw + x / k
            lightest[t] = max(lightest[t], UInt8(small[y * w + x]))
        } }
        let smooth = boxMean(boxMean(small, width: w, height: h, radius: 1, horizontal: true), width: w, height: h, radius: 1, horizontal: false)
        return ReducedPage(width: w, height: h, factor: f, smooth: smooth, lightest: lightest)
    }

    static func lightnessMap(of gray: borrowing GrayscaleBuffer) -> LightnessMap { lightnessMap(of: reduced(gray)) }

    /// The page divided by the paper round each pixel: the 70th percentile of the lightest values of 8 × 8 tiles in a
    /// window of 4 in, smoothed. The window is wider than most shaded boxes, so a tint is measured against the paper
    /// round it.
    static func lightnessMap(of page: ReducedPage) -> LightnessMap {
        let w = page.width, h = page.height, k = ReducedPage.tile, tw = page.tilesAcross, th = page.tilesDown
        let r = 75
        var level = [Float](repeating: 0, count: tw * th)
        for ty in 0..<th {
            var window = Histogram()
            let rows = max(0, ty - r)...min(th - 1, ty + r)
            for tx in 0...min(tw - 1, r) { for y in rows { window.add(page.lightest[y * tw + tx]) } }
            for tx in 0..<tw {
                level[ty * tw + tx] = Float(max(1, window.percentile(0.7)))
                if tx + r + 1 < tw { for y in rows { window.add(page.lightest[y * tw + tx + r + 1]) } }
                if tx - r >= 0 { for y in rows { window.remove(page.lightest[y * tw + tx - r]) } }
            }
        }
        level = boxMean(boxMean(level, width: tw, height: th, radius: 7, horizontal: true), width: tw, height: th, radius: 7, horizontal: false)

        var paper = [Float](repeating: 1, count: w * h)
        var values = [UInt8](repeating: 255, count: w * h)
        for y in 0..<h {
            let fy = max(0, min(Float(th - 1), (Float(y) + 0.5) / Float(k) - 0.5)), y0 = Int(fy), y1 = min(th - 1, y0 + 1), ay = fy - Float(y0)
            for x in 0..<w {
                let fx = max(0, min(Float(tw - 1), (Float(x) + 0.5) / Float(k) - 0.5)), x0 = Int(fx), x1 = min(tw - 1, x0 + 1), ax = fx - Float(x0)
                let top = level[y0 * tw + x0] * (1 - ax) + level[y0 * tw + x1] * ax
                let bottom = level[y1 * tw + x0] * (1 - ax) + level[y1 * tw + x1] * ax
                let p = max(1, top * (1 - ay) + bottom * ay)
                paper[y * w + x] = p
                values[y * w + x] = UInt8(max(0, min(255, (page.smooth[y * w + x] / p * 255).rounded())))
            }
        }
        return LightnessMap(width: w, height: h, factor: page.factor, values: values, paper: paper)
    }

    /// The page divided by one level, that of its lightest twentieth. A box that fills the window of
    /// ``lightnessMap(of:)-(ReducedPage)`` passes for the paper there; here it shows.
    static func pageWideMap(of page: ReducedPage) -> LightnessMap {
        var levels = Histogram()
        for v in page.lightest { levels.add(v) }
        let paper = Float(max(1, levels.percentile(0.95)))
        return LightnessMap(
            width: page.width, height: page.height, factor: page.factor,
            values: page.smooth.map { UInt8(max(0, min(255, ($0 / paper * 255).rounded()))) },
            paper: [Float](repeating: paper, count: page.width * page.height))
    }

    // MARK: - What is left white

    /// The wide grey areas of the map, whatever their shape and however uneven they are: at least 0.25 in both ways, with
    /// an outline that is a step to the paper within 0.045 in on most of its length, which that of a stain or a shadow is
    /// not. An area that touches the edge of the scan, one that `ink` has drawn, and what lies in the boxes
    /// `known` is left out. They are for naming, not for drawing.
    func greyAreas(in map: LightnessMap, ink: borrowing BinaryBitmap, known: [Rect2I]) -> [Rect2I] {
        let width = map.width, height = map.height, f = map.factor
        let side = Int(configuration.wideSideInches * 300), core = Int(0.15 * 300)
        let light = UInt8(configuration.lightness.upperBound * 255)
        var grey = BinaryBitmap(width: width, height: height, initialBlack: false)
        for y in 0..<height { for x in 0..<width where map.values[y * width + x] < light { grey[x, y] = true } }
        grey = BinaryMorphology.openBrick(grey, width: core, height: core, borderFillBlack: false)
        guard grey.countBlackPixels() >= side * side else { return [] }
        func isWide(_ box: Rect2I) -> Bool { min(box.width, box.height) >= side }
        var areas: [Rect2I] = []
        for candidate in ConnectedComponentAnalyzer.extractComponentsWithMasks(from: grey) where isWide(candidate.component.boundingBox) {
            // Close-set type is grey here, too, from afar. Without what is narrower than 0.15 in its paper is light, a tint is not.
            let b = candidate.component.boundingBox, pad = 24
            let frame = Rect2I(minX: max(0, b.minX - pad), minY: max(0, b.minY - pad), maxX: min(width, b.maxX + pad), maxY: min(height, b.maxY + pad))
            let w = frame.width, h = frame.height
            var ground = [UInt8](repeating: 255, count: w * h)
            for y in 0..<h { for x in 0..<w { ground[y * w + x] = map.values[(frame.minY + y) * width + frame.minX + x] } }
            ground = GreyMorphology.close(ground, width: w, height: h, side: core)
            var flat = BinaryBitmap(width: w, height: h, initialBlack: false)
            forEachPixel(of: candidate.mask) { x, y in
                let fx = b.minX - frame.minX + x, fy = b.minY - frame.minY + y
                if ground[fy * w + fx] < light { flat[fx, fy] = true }
            }
            flat = BinaryMorphology.openBrick(flat, width: core, height: core, borderFillBlack: false)
            var lightest: [UInt8] = [], darkest: [UInt8] = []
            for area in ConnectedComponentAnalyzer.extractComponentsWithMasks(from: flat) {
                let inFrame = area.component.boundingBox
                let box = Rect2I(x: frame.minX + inFrame.minX, y: frame.minY + inFrame.minY, width: inFrame.width, height: inFrame.height)
                guard isWide(box), box.minX > 2, box.minY > 2, box.maxX < width - 2, box.maxY < height - 2,
                      Double(map.paper[(box.minY + box.height / 2) * width + box.minX + box.width / 2]) >= configuration.minimumPaperLevel else { continue }
                // What is left of it beside the areas that are drawn or named already.
                var left = area.mask
                for other in known {
                    left.clear(Rect2I(minX: other.minX - box.minX - 6, minY: other.minY - box.minY - 6, maxX: other.maxX - box.minX + 6, maxY: other.maxY - box.minY + 6))
                }
                left = BinaryMorphology.openBrick(left, width: core, height: core, borderFillBlack: false)
                guard ConnectedComponentAnalyzer.extractComponents(from: left).contains(where: { isWide($0.boundingBox) }) else { continue }
                var inked = 0, total = 0
                forEachPixel(of: left) { x, y in
                    total += 1
                    if ink[(box.minX + x) * f + f / 2, (box.minY + y) * f + f / 2] { inked += 1 }
                }
                guard Double(inked) <= configuration.maximumInkedShare * Double(total) else { continue }
                // The outer outline: a step of 0.07 of the paper's lightness on most of its length.
                if lightest.isEmpty {
                    lightest = GreyMorphology.dilate(ground, width: w, height: h, side: 13)
                    darkest = GreyMorphology.erode(ground, width: w, height: h, side: 13)
                }
                let whole = Self.fillingHoles(of: area.mask)
                var sharp = 0, length = 0
                forEachPixel(of: whole.subtracting(BinaryMorphology.erodeBrick(whole, width: 3, height: 3, borderFillBlack: false))) { x, y in
                    let i = (inFrame.minY + y) * w + inFrame.minX + x
                    length += 1
                    if Int(lightest[i]) - Int(darkest[i]) >= 18 { sharp += 1 }
                }
                if Double(sharp) >= configuration.minimumSharpShareOfArea * Double(length) { areas.append(box) }
            }
        }
        return areas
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

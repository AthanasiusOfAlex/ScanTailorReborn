import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend
import ScanTailorCLI

/// Records the resolution and size of every page given to the OCR engine.
private struct RecordingOCR: OCREngine {
    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [(dpi: Int, width: Int)] = []
        func add(dpi: Int, width: Int) { lock.lock(); storage.append((dpi, width)); lock.unlock() }
        var calls: [(dpi: Int, width: Int)] { lock.lock(); defer { lock.unlock() }; return storage }
    }
    let log = Log()

    func recognizeText(in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]) async throws(OCRError) -> [RecognizedTextObservation] {
        log.add(dpi: dpi, width: bitmap.width)
        return [RecognizedTextObservation(text: "word", confidence: 0.9, boundingBox: Rect2D(x: 0.1, y: 0.1, width: 0.5, height: 0.05))]
    }

    var cacheIdentity: String { "RecordingOCR" }
}

private struct DiscardingWriter: PDFDocumentWriter, ~Copyable {
    mutating func appendPage(
        bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]
    ) throws(PDFWriteError) {}
    consuming func finalize() throws(PDFWriteError) {}
}

@Suite("Smoothing, weight-preserving resampling and descreening")
struct SmoothingAndDescreenTests {

    // MARK: - Helpers

    static func fill(_ bitmap: inout BinaryBitmap, x0: Int, y0: Int, x1: Int, y1: Int, black: Bool = true) {
        for y in max(0, y0)..<min(bitmap.height, y1) {
            for x in max(0, x0)..<min(bitmap.width, x1) { bitmap[x, y] = black }
        }
    }

    /// A deterministic stream of numbers in `0..<1`.
    struct Random {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 33) / Double(1 << 31)
        }
    }

    static func gray(from bitmap: BinaryBitmap, dpi: Int) -> GrayscaleBuffer {
        var page = GrayscaleBuffer(width: bitmap.width, height: bitmap.height, dpi: dpi, initialValue: 255)
        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width where bitmap[x, y] { page.pixels[y * bitmap.width + x] = 0 }
        }
        return page
    }

    static func inkCount(_ page: GrayscaleBuffer, below threshold: UInt8 = 128) -> Int {
        page.pixels.reduce(0) { $0 + ($1 < threshold ? 1 : 0) }
    }

    /// Sum of the row-to-row jumps of a shape's right edge between two rows: 0 for a straight vertical edge.
    static func rightEdgeRoughness(_ bitmap: BinaryBitmap, rows: Range<Int>) -> Int {
        var previous: Int? = nil
        var total = 0
        for y in rows {
            var edge = -1
            for x in stride(from: bitmap.width - 1, through: 0, by: -1) where bitmap[x, y] {
                edge = x
                break
            }
            if let previous { total += abs(edge - previous) }
            previous = edge
        }
        return total
    }

    /// A bar whose right edge carries one-pixel teeth on about half of its rows.
    static func combBar() -> BinaryBitmap {
        var bitmap = BinaryBitmap(width: 200, height: 220)
        fill(&bitmap, x0: 60, y0: 20, x1: 100, y1: 200)
        var random = Random(state: 7)
        for y in 20..<200 where random.next() < 0.5 { bitmap[100, y] = true }
        return bitmap
    }

    // MARK: - Savitzky-Golay

    @Test("Savitzky-Golay kernels sum to one, are symmetric and reproduce polynomials up to their degree")
    func kernelProperties() {
        for (window, degree) in [(5, 3), (7, 4), (11, 4), (11, 2)] {
            let smoother = SavitzkyGolaySmoother(windowSize: window, degree: degree)
            let kernel = smoother.kernel
            #expect(kernel.count == window)
            #expect(abs(kernel.reduce(0, +) - 1) < 1e-9)
            for i in 0..<window { #expect(abs(kernel[i] - kernel[window - 1 - i]) < 1e-9) }
            // The fitted value at the centre of x^k is 0 for every k from 1 to the degree.
            for power in 1...degree {
                var value = 0.0
                for i in 0..<window { value += kernel[i] * pow(Double(i - window / 2), Double(power)) }
                #expect(abs(value) < 1e-6, "window \(window), degree \(degree), power \(power)")
            }
        }
        #expect(SavitzkyGolaySmoother(dpi: 200) == SavitzkyGolaySmoother(windowSize: 5, degree: 3))
        #expect(SavitzkyGolaySmoother(dpi: 300) == SavitzkyGolaySmoother(windowSize: 7, degree: 4))
        #expect(SavitzkyGolaySmoother(dpi: 600) == SavitzkyGolaySmoother(windowSize: 11, degree: 4))
        #expect(SavitzkyGolaySmoother(dpi: 1200) == SavitzkyGolaySmoother(windowSize: 11, degree: 2))
    }

    @Test("Savitzky-Golay smoothing leaves a flat page and a linear ramp as they are")
    func flatAndRampUnchanged() {
        let flat = GrayscaleBuffer(width: 40, height: 30, dpi: 600, initialValue: 77)
        #expect(SavitzkyGolaySmoother(dpi: 600).smooth(flat) == flat)

        var ramp = GrayscaleBuffer(width: 60, height: 40, dpi: 600, initialValue: 0)
        for y in 0..<40 { for x in 0..<60 { ramp.pixels[y * 60 + x] = UInt8(20 + 2 * x + y) } }
        let smooth = SavitzkyGolaySmoother(dpi: 600).smooth(ramp)
        for y in 6..<34 {
            for x in 6..<54 { #expect(abs(Int(smooth.pixels[y * 60 + x]) - Int(ramp.pixels[y * 60 + x])) <= 1) }
        }
    }

    // MARK: - Contour smoothing

    @Test("Contour smoothing evens out a comb edge without changing the weight of the bar")
    func combEdgeSmoothed() {
        let comb = Self.combBar()
        let rough = Self.rightEdgeRoughness(comb, rows: 30..<190)
        #expect(rough > 60)

        let smooth = ContourSmoother.smoothed(comb, dpi: 600)
        // Random teeth also hold runs that are real one-pixel offsets of the edge; those stay.
        #expect(Self.rightEdgeRoughness(smooth, rows: 30..<190) * 2 <= rough)
        let before = comb.countBlackPixels()
        #expect(abs(smooth.countBlackPixels() - before) * 100 <= before, "weight changed by more than 1 %")

        // With the bumps and notches removed as well, little is left.
        let both = BinaryMorphology.smoothEdges(smooth)
        #expect(Self.rightEdgeRoughness(both, rows: 30..<190) * 4 <= rough)
        #expect(abs(both.countBlackPixels() - before) * 100 <= 2 * before)
    }

    @Test("Contour smoothing keeps the area of round and slanted shapes")
    func contourSmoothingIsWeightNeutral() {
        var bitmap = BinaryBitmap(width: 300, height: 300)
        for y in 0..<300 {
            for x in 0..<300 {
                let disk = (x - 70) * (x - 70) + (y - 70) * (y - 70) <= 14 * 14
                let ring = abs(Double((x - 200) * (x - 200) + (y - 90) * (y - 90)).squareRoot() - 30) <= 3.5
                let slant = abs(Double(x - 150) - 0.35 * Double(y - 200)) <= 4 && y > 150 && y < 280
                if disk || ring || slant { bitmap[x, y] = true }
            }
        }
        let before = bitmap.countBlackPixels()
        let after = ContourSmoother.smoothed(bitmap, dpi: 600).countBlackPixels()
        #expect(abs(after - before) * 100 <= 2 * before, "\(before) -> \(after)")
    }

    @Test("Contour smoothing keeps hairlines and hairline gaps")
    func thinStructuresKept() {
        var rule = BinaryBitmap(width: 200, height: 60)
        Self.fill(&rule, x0: 20, y0: 30, x1: 170, y1: 31)
        #expect(ContourSmoother.smoothed(rule, dpi: 600) == rule)

        var block = BinaryBitmap(width: 200, height: 80)
        Self.fill(&block, x0: 20, y0: 10, x1: 180, y1: 70)
        Self.fill(&block, x0: 100, y0: 10, x1: 101, y1: 70, black: false)
        let smooth = ContourSmoother.smoothed(block, dpi: 600)
        for y in 15..<65 { #expect(!smooth[100, y], "the gap closed at row \(y)") }
    }

    @Test("The threshold margin is below 128 exactly for ink, and clamps on both sides")
    func marginValues() {
        #expect(AdaptiveBinarizer.marginValue(threshold: 100, pixel: 100) == 127)
        #expect(AdaptiveBinarizer.marginValue(threshold: 100, pixel: 100.5) >= 128)
        #expect(AdaptiveBinarizer.marginValue(threshold: 200, pixel: 0) == 1)
        #expect(AdaptiveBinarizer.marginValue(threshold: 100, pixel: 255) == 255)
        var previous: UInt8 = 0
        for pixel in 0...255 {
            let value = AdaptiveBinarizer.marginValue(threshold: 120, pixel: Double(pixel))
            #expect(value >= previous)
            #expect((value < 128) == (pixel <= 120))
            previous = value
        }
    }

    // MARK: - Bumps and notches

    private struct Cell {
        let dx: Int
        let dy: Int
        let black: Bool
        let flips: Bool
    }

    /// The edge rules, spelled out pixel by pixel: the reference for the word-parallel implementation.
    private static func naiveSmoothEdges(_ source: BinaryBitmap, maxRunLength: Int = 3) -> BinaryBitmap {
        func bump(_ length: Int) -> [Cell] {
            var cells: [Cell] = []
            for dx in -length..<(2 * length) {
                cells.append(Cell(dx: dx, dy: -1, black: true, flips: false))
                let inside = dx >= 0 && dx < length
                cells.append(Cell(dx: dx, dy: 0, black: inside, flips: inside))
            }
            for dx in -1...length { cells.append(Cell(dx: dx, dy: 1, black: false, flips: false)) }
            return cells
        }
        func notch(_ length: Int) -> [Cell] {
            var cells: [Cell] = []
            for dx in -1...length { cells.append(Cell(dx: dx, dy: -1, black: false, flips: false)) }
            for dx in -length..<(2 * length) {
                let inside = dx >= 0 && dx < length
                cells.append(Cell(dx: dx, dy: 0, black: !inside, flips: inside))
                cells.append(Cell(dx: dx, dy: 1, black: true, flips: false))
            }
            return cells
        }
        func turned(_ cells: [Cell], _ quarterTurns: Int) -> [Cell] {
            cells.map { cell in
                switch quarterTurns {
                case 1: return Cell(dx: -cell.dy, dy: cell.dx, black: cell.black, flips: cell.flips)
                case 2: return Cell(dx: -cell.dx, dy: -cell.dy, black: cell.black, flips: cell.flips)
                case 3: return Cell(dx: cell.dy, dy: -cell.dx, black: cell.black, flips: cell.flips)
                default: return cell
                }
            }
        }

        var result = source
        var rules: [[Cell]] = []
        for length in 1...maxRunLength { rules.append(bump(length)) }
        for length in stride(from: maxRunLength, through: 1, by: -1) { rules.append(notch(length)) }
        for rule in rules {
            for quarterTurns in 0..<4 {
                let cells = turned(rule, quarterTurns)
                let snapshot = result
                func isBlack(_ x: Int, _ y: Int) -> Bool {
                    x >= 0 && x < snapshot.width && y >= 0 && y < snapshot.height && snapshot[x, y]
                }
                for y in 0..<snapshot.height {
                    for x in 0..<snapshot.width where cells.allSatisfy({ isBlack(x + $0.dx, y + $0.dy) == $0.black }) {
                        for cell in cells where cell.flips {
                            let fx = x + cell.dx
                            let fy = y + cell.dy
                            if fx >= 0 && fx < result.width && fy >= 0 && fy < result.height { result[fx, fy] = !cell.black }
                        }
                    }
                }
            }
        }
        return result
    }

    @Test("Bump and notch removal matches a pixel-by-pixel reference across word boundaries and at the page edge")
    func smoothEdgesMatchesReference() {
        for seed in [UInt64(1), 2, 3] {
            var bitmap = BinaryBitmap(width: 200, height: 90)
            Self.fill(&bitmap, x0: 20, y0: 20, x1: 180, y1: 70)
            Self.fill(&bitmap, x0: 0, y0: 0, x1: 30, y1: 12)
            Self.fill(&bitmap, x0: 150, y0: 78, x1: 200, y1: 90)
            Self.fill(&bitmap, x0: 60, y0: 35, x1: 140, y1: 55, black: false)
            // Ragged contours: flip pixels next to an edge.
            var random = Random(state: seed)
            let clean = bitmap
            for y in 0..<90 {
                for x in 0..<200 {
                    var nearEdge = false
                    for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                        let nx = x + dx
                        let ny = y + dy
                        if nx >= 0 && nx < 200 && ny >= 0 && ny < 90 && clean[nx, ny] != clean[x, y] { nearEdge = true }
                    }
                    if nearEdge && random.next() < 0.35 { bitmap[x, y] = !clean[x, y] }
                }
            }
            let expected = Self.naiveSmoothEdges(bitmap)
            #expect(expected != bitmap, "the reference must have something to repair")
            #expect(BinaryMorphology.smoothEdges(bitmap) == expected, "seed \(seed)")
        }
    }

    @Test("Bump and notch removal repairs runs of one to three pixels and leaves clean shapes and hairlines alone")
    func smoothEdgesRepairs() {
        var clean = BinaryBitmap(width: 130, height: 60)
        Self.fill(&clean, x0: 20, y0: 20, x1: 110, y1: 40)
        #expect(BinaryMorphology.smoothEdges(clean) == clean)

        var rough = clean
        Self.fill(&rough, x0: 30, y0: 19, x1: 31, y1: 20)                 // bump of one on top
        Self.fill(&rough, x0: 60, y0: 40, x1: 63, y1: 41)                 // bump of three below (crosses a word)
        Self.fill(&rough, x0: 110, y0: 28, x1: 111, y1: 30)               // bump of two on the right
        Self.fill(&rough, x0: 80, y0: 20, x1: 82, y1: 21, black: false)   // notch of two on top
        Self.fill(&rough, x0: 20, y0: 30, x1: 21, y1: 33, black: false)   // notch of three on the left
        #expect(BinaryMorphology.smoothEdges(rough) == clean)

        var rule = BinaryBitmap(width: 130, height: 20)
        Self.fill(&rule, x0: 10, y0: 10, x1: 120, y1: 11)
        rule[64, 3] = true
        #expect(BinaryMorphology.smoothEdges(rule) == rule, "a hairline and a dot are not bumps")
    }

    // MARK: - Weight-preserving halving

    @Test("Halving sends a half-black block to its top-left pixel")
    func balancedRule() {
        // Eight 2×2 blocks side by side: top row, bottom row.
        let blocks: [(String, String, Bool)] = [
            ("B.", "..", false), ("BB", "..", true), ("..", "BB", false), (".B", "BB", true),
            ("B.", "B.", true), (".B", ".B", false), ("B.", ".B", true), (".B", "B.", false),
        ]
        var bitmap = BinaryBitmap(width: 2 * blocks.count, height: 2)
        for (index, block) in blocks.enumerated() {
            for (dx, character) in block.0.enumerated() where character == "B" { bitmap[2 * index + dx, 0] = true }
            for (dx, character) in block.1.enumerated() where character == "B" { bitmap[2 * index + dx, 1] = true }
        }
        let half = BinaryDownsampler.downsample2xPreservingWeight(bitmap)
        #expect(half.width == blocks.count && half.height == 1)
        for (index, block) in blocks.enumerated() { #expect(half[index, 0] == block.2, "block \(index)") }
    }

    @Test("Halving keeps the weight of strokes, where counting two of four as black thickens them")
    func halvingKeepsWeight() {
        var bitmap = BinaryBitmap(width: 600, height: 600)
        for k in 0..<20 {
            let start = 12 + 29 * k
            let width = 5 + (k % 3)
            Self.fill(&bitmap, x0: start, y0: 20, x1: start + width, y1: 280)
            Self.fill(&bitmap, x0: 20, y0: 300 + (start - 12) / 2 + k, x1: 580, y1: 300 + (start - 12) / 2 + k + width)
        }
        let ink = bitmap.countBlackPixels()
        let balanced = 4 * BinaryDownsampler.downsample2xPreservingWeight(bitmap).countBlackPixels()
        let counted = 4 * BinaryDownsampler.downsample2x(bitmap, minBlackSubpixels: 2).countBlackPixels()
        #expect(abs(balanced - ink) * 100 <= 3 * ink, "\(ink) -> \(balanced)")
        #expect((counted - ink) * 100 >= 5 * ink, "the old rule is expected to thicken: \(ink) -> \(counted)")
    }

    @Test("Halving keeps a hairline that falls on the losing row of its blocks")
    func halvingKeepsHairline() {
        var bitmap = BinaryBitmap(width: 240, height: 120)
        Self.fill(&bitmap, x0: 20, y0: 51, x1: 220, y1: 52)   // bottom row of its blocks: the top-left is white
        Self.fill(&bitmap, x0: 121, y0: 60, x1: 122, y1: 110) // right column of its blocks
        let half = BinaryDownsampler.downsample2xPreservingWeight(bitmap)
        for x in 12..<108 { #expect(half[x, 25], "horizontal hairline broken at \(x)") }
        for y in 32..<54 { #expect(half[60, y], "vertical hairline broken at \(y)") }
    }

    // MARK: - Bilevel rendering

    /// Glyph-like blocks in rows.
    static func blockText(width: Int, height: Int) -> BinaryBitmap {
        var bitmap = BinaryBitmap(width: width, height: height)
        for lineTop in stride(from: 40, to: height - 30, by: 20) {
            for x in stride(from: 10, to: width - 16, by: 12) {
                fill(&bitmap, x0: x, y0: lineTop, x1: x + 6, y1: lineTop + 10)
            }
        }
        return bitmap
    }

    @Test("A bilevel scan is drawn larger or smaller with its strokes at their weight, whatever the threshold")
    func bilevelRenderKeepsWeight() {
        let bitmap = Self.blockText(width: 240, height: 200)
        let page = Self.gray(from: bitmap, dpi: 200)
        let ink = bitmap.countBlackPixels()

        let same = BilevelPageRenderer.render(page, layers: nil, to: Size2I(width: 240, height: 200), dpi: 200)
        #expect(same == page)

        let triple = BilevelPageRenderer.render(page, layers: nil, to: Size2I(width: 720, height: 600), dpi: 600)
        #expect(triple.dpi == 600 && triple.width == 720 && triple.height == 600)
        // Exact but for the outermost pixel of each convex corner, which interpolation rounds off.
        for threshold in [UInt8(40), 128, 220] {
            let count = Self.inkCount(triple, below: threshold)
            #expect(count <= 9 * ink && (9 * ink - count) * 100 <= 9 * ink, "threshold \(threshold): \(count) of \(9 * ink)")
        }

        // An odd factor: no exact count, but still no drift with the threshold.
        let odd = BilevelPageRenderer.render(page, layers: nil, to: Size2I(width: 600, height: 500), dpi: 500)
        let expected = Double(ink) * 6.25
        for threshold in [UInt8(40), 128, 220] {
            #expect(abs(Double(Self.inkCount(odd, below: threshold)) - expected) <= 0.04 * expected, "threshold \(threshold)")
        }

        let half = BilevelPageRenderer.render(page, layers: nil, to: Size2I(width: 120, height: 100), dpi: 100)
        #expect(abs(4 * Self.inkCount(half) - ink) * 100 <= 4 * ink)
    }

    // MARK: - Descreening

    /// Block text on a 200 DPI page whose left band is shaded by error diffusion: darkest at the edge, fading
    /// to nothing at `bandWidth`.
    static func ditheredPage(bandWidth: Int = 110) -> (page: GrayscaleBuffer, text: BinaryBitmap) {
        let text = blockText(width: 400, height: 600)
        return (dithered(text, bandWidth: bandWidth), text)
    }

    /// `text` as a 200 DPI scan with the shaded left band of ``ditheredPage(bandWidth:)`` laid over it.
    static func dithered(_ text: BinaryBitmap, bandWidth: Int = 110) -> GrayscaleBuffer {
        gray(from: diffused(text) { x in 0.5 * (1 - Double(x) / Double(bandWidth)) }, dpi: 200)
    }

    /// `text` with a shade laid over it by error diffusion, given per column; columns without shade stay as they
    /// are. `noise` is the width of the random part a scanner adds to each pixel before it decides.
    static func diffused(_ text: BinaryBitmap, noise: Double = 0, shade: (Int) -> Double) -> BinaryBitmap {
        let width = text.width
        var ink = text
        var random = Random(state: 0xD1B54A32D192ED03)
        var error = [Double](repeating: 0, count: (width + 2) * (text.height + 1))
        for y in 0..<text.height {
            for x in 0..<width where shade(x) > 0 {
                let index = y * (width + 2) + x + 1
                let wanted = shade(x) + (noise > 0 ? noise * (random.next() - 0.5) : 0) + error[index]
                let isBlack = wanted >= 0.5
                if isBlack { ink[x, y] = true }
                let residue = wanted - (isBlack ? 1 : 0)
                error[index + 1] += residue * 7 / 16
                error[index + (width + 2) - 1] += residue * 3 / 16
                error[index + (width + 2)] += residue * 5 / 16
                error[index + (width + 2) + 1] += residue * 1 / 16
            }
        }
        return ink
    }

    @Test("A page without dither, and a page that is not bilevel, are left alone")
    func descreenLeavesOrdinaryPagesAlone() {
        let descreener = BilevelDescreener()
        let plain = Self.gray(from: Self.blockText(width: 400, height: 600), dpi: 200)
        #expect(descreener.isBilevel(plain))
        #expect(descreener.analyze(plain) == nil)

        var gray = plain
        for i in gray.pixels.indices where i % 3 == 0 { gray.pixels[i] = 120 }
        #expect(!descreener.isBilevel(gray))
        #expect(descreener.analyze(gray) == nil)
    }

    @Test("Dithered shading becomes smooth gray, the text in it stays sharp, and the rest of the page is untouched")
    func descreenComposesTextOverShade() throws {
        let (page, text) = Self.ditheredPage()
        let layers = try #require(BilevelDescreener().analyze(page))
        #expect(layers.ditherFraction > 0.10 && layers.ditherFraction < 0.32, "\(layers.ditherFraction)")

        let drawn = BilevelPageRenderer.render(page, layers: layers, to: Size2I(width: 400, height: 600), dpi: 200)
        // Outside the band nothing changed.
        for y in 0..<600 { for x in 160..<400 { #expect(drawn.pixels[y * 400 + x] == page.pixels[y * 400 + x]) } }
        // Glyphs inside the band are still solid.
        for lineTop in stride(from: 40, to: 570, by: 20) {
            for x in [10, 22, 34, 46, 58] {
                #expect(text[x + 3, lineTop + 5])
                #expect(drawn.pixels[(lineTop + 5) * 400 + x + 3] < 64, "glyph at \(x),\(lineTop) faded")
            }
        }
        // Between the lines the dots are gone: neighbouring pixels differ a little, not from black to white.
        var largestStep = 0
        for lineTop in stride(from: 60, to: 550, by: 20) {
            let y = lineTop + 15
            for x in 8..<70 {
                largestStep = max(largestStep, abs(Int(drawn.pixels[y * 400 + x]) - Int(drawn.pixels[y * 400 + x + 1])))
            }
        }
        #expect(largestStep < 48, "largest step between neighbours in the shade: \(largestStep)")
    }

    @Test("Single dots just beyond the dither zone go with it; a dot far from any dither stays")
    func strayDotsAroundTheZone() throws {
        var (page, _) = Self.ditheredPage()
        // Between two lines of text: one dot where the dither has thinned out, one in the clean half.
        page.pixels[315 * 400 + 114] = 0
        page.pixels[315 * 400 + 300] = 0
        let layers = try #require(BilevelDescreener().analyze(page))
        let drawn = BilevelPageRenderer.render(page, layers: layers, to: Size2I(width: 400, height: 600), dpi: 200)
        var zoneMaxX = -1
        for y in 0..<600 { for x in 0..<400 where layers.zone[y * 400 + x] > 0 { zoneMaxX = max(zoneMaxX, x) } }
        #expect(drawn.pixels[315 * 400 + 114] > 200, "the dot beside the zone is dither")
        #expect(drawn.pixels[315 * 400 + 300] == 0, "a dot far from the zone is the scan's own")
    }

    @Test("After thresholding, a descreened band is clean where the plain scan leaves a dot pattern")
    func descreenedBandThresholdsClean() throws {
        let (page, text) = Self.ditheredPage()
        let layers = try #require(BilevelDescreener().analyze(page))
        let size = Size2I(width: 1200, height: 1800)
        let binarizer = AdaptiveBinarizer(configuration: BookPipelineCoordinator.Configuration().binarizerConfiguration)
        let accelerator = PortableComputeAccelerator()

        func bandInkBetweenLines(_ bitmap: BinaryBitmap) -> Double {
            var black = 0
            var total = 0
            for lineTop in stride(from: 60, to: 550, by: 20) {
                for y in (3 * (lineTop + 12))..<(3 * (lineTop + 18)) {
                    for x in (3 * 6)..<(3 * 80) {
                        total += 1
                        if bitmap[x, y] { black += 1 }
                    }
                }
            }
            return Double(black) / Double(total)
        }

        let descreened = binarizer.binarize(BilevelPageRenderer.render(page, layers: layers, to: size, dpi: 600), accelerator: accelerator)
        let plain = binarizer.binarize(BilevelPageRenderer.render(page, layers: nil, to: size, dpi: 600), accelerator: accelerator)
        #expect(bandInkBetweenLines(plain) > 0.10)
        #expect(bandInkBetweenLines(descreened) < 0.01)

        // The text in the band survives with about its weight.
        var kept = 0
        var expected = 0
        for y in 120..<1650 {
            for x in 0..<(3 * 80) where text[x / 3, y / 3] {
                expected += 1
                if descreened[x, y] { kept += 1 }
            }
        }
        #expect(Double(kept) >= 0.85 * Double(expected), "\(kept) of \(expected) text pixels kept")
    }

    /// A small printed mark or a clump of dither: a solid block at `x`, `y`.
    struct Block: Sendable, CustomTestStringConvertible {
        let name: String
        let x: Int, y: Int, width: Int, height: Int
        var testDescription: String { "\(name), \(width)x\(height) at \(x),\(y)" }
    }

    /// Marks of type of 4 to 9 pixels in the shaded band, among the block letters (6x10, a line every 20 rows).
    static let smallMarks: [Block] = [
        Block(name: "dot of an i", x: 48, y: 95, width: 2, height: 2),
        Block(name: "dot of an i", x: 36, y: 115, width: 3, height: 2),
        Block(name: "dot of an i", x: 24, y: 134, width: 3, height: 3),
        Block(name: "accent", x: 60, y: 154, width: 4, height: 2),
        Block(name: "full stop", x: 54, y: 188, width: 2, height: 2),
        Block(name: "full stop", x: 42, y: 208, width: 3, height: 2),
        Block(name: "apostrophe", x: 42, y: 219, width: 2, height: 4),
        Block(name: "upper dot of a colon", x: 65, y: 243, width: 3, height: 2),
        Block(name: "lower dot of a colon", x: 65, y: 248, width: 3, height: 2),
    ]

    /// The clumps error diffusion makes by itself: the same sizes, where there is no line of type.
    static let ditherClumps: [Block] = [
        Block(name: "clump", x: 48, y: 312, width: 2, height: 2),
        Block(name: "clump", x: 30, y: 316, width: 3, height: 2),
        Block(name: "clump", x: 60, y: 352, width: 2, height: 4),
        Block(name: "clump", x: 24, y: 356, width: 3, height: 3),
    ]

    /// Block text with ``smallMarks``, ``ditherClumps`` and a footnote rule two pixels thick at row 334.
    static func pageOfSmallMarks() -> GrayscaleBuffer {
        var text = blockText(width: 400, height: 600)
        fill(&text, x0: 0, y0: 300, x1: 400, y1: 372, black: false)
        fill(&text, x0: 14, y0: 334, x1: 200, y1: 336)
        for block in smallMarks + ditherClumps {
            fill(&text, x0: block.x, y0: block.y, x1: block.x + block.width, y1: block.y + block.height)
        }
        return dithered(text)
    }

    @Test("Small marks of type in the dither zone are text; clumps of dither of the same size are not")
    func smallMarksSurviveDescreening() throws {
        let page = Self.pageOfSmallMarks()
        let layers = try #require(BilevelDescreener().analyze(page))
        let binarizer = AdaptiveBinarizer(configuration: BookPipelineCoordinator.Configuration().binarizerConfiguration)
        let printed = binarizer.binarize(
            BilevelPageRenderer.render(page, layers: layers, to: Size2I(width: 1200, height: 1800), dpi: 600),
            accelerator: PortableComputeAccelerator()
        )
        /// Share of the block that is text, and share of it that is black on the thresholded page.
        func shares(_ block: Block) -> (text: Double, printed: Double) {
            var text = 0
            var black = 0
            for y in block.y..<(block.y + block.height) {
                for x in block.x..<(block.x + block.width) {
                    if layers.text[y * layers.width + x] == 255 { text += 1 }
                    if printed[3 * x + 1, 3 * y + 1] { black += 1 }
                }
            }
            let area = Double(block.width * block.height)
            return (Double(text) / area, Double(black) / area)
        }
        for mark in Self.smallMarks {
            #expect(layers.zone[mark.y * layers.width + mark.x] > 0, "\(mark) is not in the zone")
            let share = shares(mark)
            #expect(share.text == 1 && share.printed == 1, "\(mark): text \(share.text), printed \(share.printed)")
        }
        for clump in Self.ditherClumps {
            let share = shares(clump)
            #expect(share.text == 0 && share.printed == 0, "\(clump): text \(share.text), printed \(share.printed)")
        }
        // The part of the rule in the shade; the rest of it lies on clean paper.
        let rule = shares(Block(name: "rule", x: 14, y: 334, width: 70, height: 2))
        #expect(rule.text == 1 && rule.printed == 1, "rule: text \(rule.text), printed \(rule.printed)")
    }

    @Test("A letter of thin strokes in the dither zone is drawn as a letter, not as a blot")
    func thinLetterInTheDitherZone() throws {
        // An o of strokes two pixels thick in place of the block letter at 34,100: no 3x3 block in it to seed it.
        var text = Self.blockText(width: 400, height: 600)
        Self.fill(&text, x0: 33, y0: 100, x1: 42, y1: 110, black: false)
        Self.fill(&text, x0: 33, y0: 100, x1: 41, y1: 110)
        Self.fill(&text, x0: 35, y0: 102, x1: 39, y1: 108, black: false)
        let page = Self.dithered(text)
        let layers = try #require(BilevelDescreener().analyze(page))
        var lost = 0
        for y in 100..<110 {
            for x in 33..<41 where text[x, y] && layers.text[y * 400 + x] != 255 { lost += 1 }
        }
        #expect(lost == 0, "\(lost) of 56 stroke pixels lost")
        let binarizer = AdaptiveBinarizer(configuration: BookPipelineCoordinator.Configuration().binarizerConfiguration)
        let printed = binarizer.binarize(
            BilevelPageRenderer.render(page, layers: layers, to: Size2I(width: 1200, height: 1800), dpi: 600),
            accelerator: PortableComputeAccelerator()
        )
        #expect(!printed[3 * 37, 3 * 105], "the counter of the o is filled in")
    }

    @Test("A stem worn to one pixel between two recovered ends stays one stem")
    func wornStemInTheDitherZone() throws {
        // An i in place of the fourth and fifth block letters of three lines: a dot, two solid ends of the stem,
        // and between them five rows one pixel thick.
        let lines = [100, 180, 260]
        var text = Self.blockText(width: 400, height: 600)
        for top in lines {
            Self.fill(&text, x0: 0, y0: top, x1: 57, y1: top + 10, black: false)
            Self.fill(&text, x0: 51, y0: top - 5, x1: 54, y1: top - 3)
            Self.fill(&text, x0: 51, y0: top, x1: 54, y1: top + 2)
            Self.fill(&text, x0: 52, y0: top + 2, x1: 53, y1: top + 7)
            Self.fill(&text, x0: 51, y0: top + 7, x1: 54, y1: top + 10)
        }
        let layers = try #require(BilevelDescreener().analyze(Self.dithered(text)))
        for top in lines {
            let missing = (top..<(top + 10)).filter { layers.text[$0 * 400 + 52] != 255 }
            #expect(missing.isEmpty, "the stem at row \(top) is broken at rows \(missing)")
        }
    }

    /// Ordered dither (4x4 matrix) of one shade over the whole of `text`.
    static func ordered(_ text: BinaryBitmap, shade: Double) -> BinaryBitmap {
        let matrix = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
        var ink = text
        for y in 0..<ink.height {
            for x in 0..<ink.width where shade > (Double(matrix[(y % 4) * 4 + x % 4]) + 0.5) / 16 { ink[x, y] = true }
        }
        return ink
    }

    /// Enlargement by `to`/`from` without interpolation: some rows and columns are doubled.
    static func enlarged(_ bitmap: BinaryBitmap, from: Int, to: Int) -> BinaryBitmap {
        var out = BinaryBitmap(width: bitmap.width * to / from, height: bitmap.height * to / from)
        for y in 0..<out.height {
            for x in 0..<out.width where bitmap[x * from / to, y * from / to] { out[x, y] = true }
        }
        return out
    }

    /// The pieces of the text mask that touch no letter of `type`, and their pixels.
    static func strayPieces(in layers: BilevelDescreener.Layers, type: BinaryBitmap) -> (count: Int, pixels: Int) {
        var kept = BinaryBitmap(width: layers.width, height: layers.height)
        for i in layers.text.indices where layers.text[i] == 255 { kept[i % layers.width, i / layers.width] = true }
        let near = BinaryMorphology.dilateBrick(type, width: 5, height: 5)
        let stray = ConnectedComponentAnalyzer.extractComponents(from: kept).filter { piece in
            let box = piece.boundingBox
            return !(box.minY..<box.maxY).contains { y in (box.minX..<box.maxX).contains { near[$0, y] } }
        }
        return (stray.count, stray.reduce(0) { $0 + $1.pixelCount })
    }

    /// A dithered scan enlarged without interpolation, which doubles some of its dots into solid clumps.
    enum EnlargedScan: String, CaseIterable, Sendable {
        case orderedByFiveFourths, diffusedByFourThirds, diffusedByThreeHalves

        var page: (scan: BinaryBitmap, type: BinaryBitmap) {
            let text = SmoothingAndDescreenTests.blockText(width: 400, height: 400)
            let (ink, from, to) = switch self {
            case .orderedByFiveFourths: (SmoothingAndDescreenTests.ordered(text, shade: 0.3), 4, 5)
            case .diffusedByFourThirds: (SmoothingAndDescreenTests.diffused(text) { _ in 0.4 }, 3, 4)
            case .diffusedByThreeHalves: (SmoothingAndDescreenTests.diffused(text) { _ in 0.3 }, 2, 3)
            }
            return (
                SmoothingAndDescreenTests.enlarged(ink, from: from, to: to),
                SmoothingAndDescreenTests.enlarged(text, from: from, to: to)
            )
        }
    }

    @Test("In a scan enlarged without interpolation the doubled dots of the dither are not marks of type", arguments: EnlargedScan.allCases)
    func doubledDotsAreDither(_ example: EnlargedScan) throws {
        let page = example.page
        let layers = try #require(BilevelDescreener().analyze(Self.gray(from: page.scan, dpi: 300)))
        // What the seeds alone keep of such dither is not the business of this test.
        var seedsOnly = BilevelDescreener.Configuration()
        seedsOnly.minimumMarkPixels = .max
        let before = try #require(BilevelDescreener(configuration: seedsOnly).analyze(Self.gray(from: page.scan, dpi: 300)))
        let added = Self.strayPieces(in: layers, type: page.type).count - Self.strayPieces(in: before, type: page.type).count
        #expect(added <= 20, "\(added) dots of dither kept as marks of type")
    }

    @Test("Clumps of dither in a row do not lead away from the type one after the other")
    func clumpsDoNotChain() throws {
        // Upright clumps of 12 pixels, tall enough to count as letters, every 6 columns left of a line of type.
        var text = BinaryBitmap(width: 600, height: 300)
        for top in [80, 140, 200] {
            for x in stride(from: 400, to: 560, by: 12) { Self.fill(&text, x0: x, y0: top, x1: x + 6, y1: top + 10) }
        }
        var ink = Self.diffused(text) { _ in 0.3 }
        for x in stride(from: 20, to: 396, by: 6) {
            Self.fill(&ink, x0: x - 1, y0: 141, x1: x + 3, y1: 149, black: false)
            Self.fill(&ink, x0: x, y0: 142, x1: x + 2, y1: 148)
        }
        let layers = try #require(BilevelDescreener().analyze(Self.gray(from: ink, dpi: 200)))
        let kept = (0..<400).filter { x in (142..<148).contains { y in layers.text[y * 600 + x] == 255 } }
        let first = kept.min() ?? 400
        #expect(400 - first <= 24, "clumps kept up to \(400 - first) pixels from the type")
    }

    /// Noise makes clumps as large as marks and as sparse, in dither of the same shade: nothing tells the ones
    /// beside a letter from its dots. They are kept, as print would be; this holds their number down.
    @Test("In noisy dither few clumps pass for marks of type")
    func noisyDitherKeepsFewClumps() throws {
        let text = Self.blockText(width: 400, height: 400)
        let scan = Self.diffused(text, noise: 0.6) { _ in 0.4 }
        let layers = try #require(BilevelDescreener().analyze(Self.gray(from: scan, dpi: 200)))
        let stray = Self.strayPieces(in: layers, type: text).pixels
        let dither = scan.countBlackPixels() - text.countBlackPixels()
        #expect(stray * 50 <= dither, "\(stray) of \(dither) pixels of dither kept as text")
    }

    // MARK: - Thresholding at double resolution

    /// Slanted antialiased bars on paper.
    static func slantedBars() -> GrayscaleBuffer {
        var page = GrayscaleBuffer(width: 320, height: 320, dpi: 600, initialValue: 235)
        for y in 0..<320 {
            for x in 0..<320 {
                var coverage = 0.0
                for centre in stride(from: 50.0, through: 270.0, by: 44.0) {
                    let distance = abs(Double(x) - centre - 0.23 * Double(y - 160))
                    coverage = max(coverage, min(1, max(0, 5.2 - distance)))
                }
                if y < 20 || y >= 300 { coverage = 0 }
                page.pixels[y * 320 + x] = UInt8((235 - 205 * coverage).rounded())
            }
        }
        return page
    }

    @Test("Thresholding at double resolution returns a page of the same size and the same weight")
    func supersamplingKeepsSizeAndWeight() {
        let page = Self.slantedBars()
        let accelerator = PortableComputeAccelerator()
        let single = AdaptiveBinarizer(configuration: .init(smoothing: .both)).binarize(page, accelerator: accelerator)
        let double = AdaptiveBinarizer(configuration: .init(smoothing: .both, supersampling: 2)).binarize(page, accelerator: accelerator)
        let perPage = AdaptiveBinarizer(configuration: .init(smoothing: .both)).binarize(page, accelerator: accelerator, supersampling: 2)
        #expect(double.width == page.width && double.height == page.height)
        #expect(perPage == double)
        let ink = single.countBlackPixels()
        #expect(ink > 5000)
        #expect(abs(double.countBlackPixels() - ink) * 100 <= 3 * ink, "\(ink) -> \(double.countBlackPixels())")

        // Smoothing itself does not change the weight either.
        let unsmoothed = AdaptiveBinarizer(configuration: .init(smoothing: .off)).binarize(page, accelerator: accelerator)
        #expect(abs(unsmoothed.countBlackPixels() - ink) * 100 <= 3 * ink, "\(unsmoothed.countBlackPixels()) -> \(ink)")
    }

    // MARK: - Options and adjustments

    @Test("Command-line options for smoothing, resolutions and descreening")
    func commandLineOptions() throws {
        let defaults = try ScanTailorCLI.parseProcessOptions(["in.pdf", "-o", "out.pdf"])
        #expect(defaults.smoothing == .both)
        #expect(defaults.binarizeDPI == 600 && defaults.ocrDPI == 600 && defaults.outputDPI == 300)
        #expect(defaults.enableDescreen)

        let custom = try ScanTailorCLI.parseProcessOptions([
            "in.pdf", "-o", "out.pdf", "--smoothing", "morph", "--binarize-dpi", "1200", "--ocr-dpi", "300",
            "--output-dpi", "600", "--no-descreen",
        ])
        #expect(custom.smoothing == .morphological)
        #expect(custom.binarizeDPI == 1200 && custom.ocrDPI == 300 && custom.outputDPI == 600)
        #expect(!custom.enableDescreen)

        #expect(throws: (any Error).self) { try ScanTailorCLI.parseProcessOptions(["in.pdf", "-o", "out.pdf", "--smoothing", "blur"]) }
        #expect(throws: (any Error).self) { try ScanTailorCLI.parseProcessOptions(["in.pdf", "-o", "out.pdf", "--binarize-dpi", "900"]) }
        #expect(throws: (any Error).self) { try ScanTailorCLI.parseProcessOptions(["in.pdf", "-o", "out.pdf", "--output-dpi", "150"]) }
    }

    @Test("The adjustments file accepts binarizeDPI of 600 or 1200 for a page and disableDescreen for a scan")
    func adjustmentKeys() throws {
        _ = try PageAdjustments.parse(Data(#"{ "pages": { "s3": { "binarizeDPI": 1200 } }, "scans": { "s2": { "disableDescreen": true } } }"#.utf8))
        do {
            _ = try PageAdjustments.parse(Data(#"{ "pages": { "s3": { "binarizeDPI": 900 } } }"#.utf8))
            Issue.record("900 must be refused")
        } catch {
            #expect(error.problems.contains { $0.contains("must be 600 or 1200") }, "\(error.problems)")
        }
    }

    // MARK: - Pipeline

    static func pipeline(ocrDPI: Int? = nil) -> BookPipelineCoordinator {
        BookPipelineCoordinator(configuration: .init(
            processingDPI: 300, outputDPI: 150, splitMode: .singlePage,
            enableDewarp: false, enableAutomaticFontScaleCalibration: false,
            enablePerspectiveRectification: false, enableDeskMasking: false,
            ocrDPI: ocrDPI
        ))
    }

    @Test("OCR reads the page at the processing resolution unless the run asks for the half-resolution bitmap")
    func ocrResolution() async throws {
        let page = DimensionConsensusTests.page(width: 600, height: 750)
        let accelerator = PortableComputeAccelerator()

        let full = RecordingOCR()
        let fullRun = try await Self.pipeline().processGrayscalePages([page], writer: DiscardingWriter(), accelerator: accelerator, ocrEngine: full)
        let fullWidth = fullRun.manifest.canonicalCanvasSizeAtProcessingDPI.width
        #expect(full.log.calls.contains { $0.dpi == 300 && $0.width == fullWidth }, "\(full.log.calls)")
        #expect(!full.log.calls.contains { $0.dpi == 150 && $0.width == fullWidth / 2 })

        let half = RecordingOCR()
        _ = try await Self.pipeline(ocrDPI: 150).processGrayscalePages([page], writer: DiscardingWriter(), accelerator: accelerator, ocrEngine: half)
        #expect(half.log.calls.contains { $0.dpi == 150 && $0.width == fullWidth / 2 }, "\(half.log.calls)")
        #expect(!half.log.calls.contains { $0.dpi == 300 && $0.width == fullWidth })
    }

    @Test("The manifest records the smoothing mode and the thresholding resolution")
    func manifestRecordsThresholding() async throws {
        let page = DimensionConsensusTests.page(width: 600, height: 750)
        let run = try await Self.pipeline().processGrayscalePages([page], writer: DiscardingWriter(), accelerator: PortableComputeAccelerator())
        #expect(run.manifest.smoothing == "both")
        #expect(run.manifest.binarizeDPI == 300)
        #expect(ScanTailorCLI.formatManifestSummary(run.manifest).contains("Thresholding: smoothing both at 300 DPI"))

        let decoded = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONEncoder().encode(run.manifest))
        #expect(decoded.smoothing == "both" && decoded.binarizeDPI == 300)
    }
}

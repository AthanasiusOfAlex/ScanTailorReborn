#if canImport(CoreText)
import CoreGraphics
import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline

/// A cover drawn as a picture in dots keeps its type: what the threshold draws of it stays solid, white letters stay
/// white, and only the greys between are dots.
@Suite("Covers in dots keep their type")
struct CoverPictureTests {
    typealias Canvas = TintInvariantTests.Canvas

    static func cover(ground: Int, _ draw: (Canvas) -> Void) -> Canvas {
        let c = Canvas(3000, 2000, paper: ground)
        c.ground(2450, 1620, 500, 340, 245)   // a white label: the page's white
        draw(c)
        return c
    }

    static func picture(_ page: GrayscaleBuffer, dpi: Int) -> (picture: BinaryBitmap, off: BinaryBitmap) {
        let ink = TintTests.threshold(page), picture = TintScreen.picture(of: page, ink: ink, outputDPI: dpi)
        return dpi == 600 ? (picture, ink) : (TintScreen.halvingBlocks(of: picture), BinaryDownsampler.downsample2xPreservingWeight(ink))
    }

    /// Small type with stops, accents and hairlines, and larger type.
    static func type(_ c: Canvas, _ grey: Int) {
        c.text("struggles between life and death. The council held", 200, 300, points: 7, grey)
        c.text("that “nothing is lost” in it; i.e. à l’été, cf. p. 12.", 200, 450, points: 9, grey)
        c.text("in the third year of the reign.", 200, 650, points: 11, grey)
        c.text("RETHINKING LIFE", 200, 950, points: 20, grey, font: "Helvetica-Bold")
        c.text("Rethinking Life", 200, 1250, points: 20, grey)
    }

    @Test("What the threshold draws of dark type is solid, and the ground beside it is clean", arguments: [(30, 245), (60, 245), (110, 245), (50, 160), (90, 190)], [300, 600])
    func keepsDarkType(greys: (type: Int, ground: Int), dpi: Int) {
        let canvas = Self.cover(ground: greys.ground) { Self.type($0, greys.type) }
        let (picture, off) = Self.picture(canvas.scan(), dpi: dpi)
        let print = dpi == 600 ? canvas.printMask() : BinaryDownsampler.downsample2x(canvas.printMask(), minBlackSubpixels: 1)
        let letters = off.bitwiseAnd(print)
        #expect(letters.countBlackPixels() > 10_000)
        let lost = letters.subtracting(picture).countBlackPixels()
        #expect(lost == 0, "print that the threshold draws: \(lost) of \(letters.countBlackPixels())")
        if greys.ground == 245 {
            let place = Rect2I(x: 0, y: 0, width: 2900 * dpi / 600, height: 1400 * dpi / 600)
            let dots = picture.subtracting(off).cropped(to: place).countBlackPixels()
            #expect(dots * 500 < letters.countBlackPixels(), "\(dots) dots round the type")
        }
    }

    @Test("White type on a dark ground is white up to its edge", arguments: [30, 60, 90], [300, 600])
    func keepsWhiteType(ground: Int, dpi: Int) {
        let canvas = Self.cover(ground: ground) { Self.type($0, 245) }
        let page = canvas.scan(), picture = Self.picture(page, dpi: dpi).picture, k = 600 / dpi
        var letters = 0, spoiled = 0, beside = 0, dots = 0
        for y in 0..<(1400 / k) { for x in 0..<(2900 / k) {
            var sum = 0
            for dy in 0..<k { for dx in 0..<k { sum += Int(page.pixels[(y * k + dy) * 3000 + x * k + dx]) } }
            let level = sum / (k * k)
            if level > (3 * 245 + 2 * ground) / 5 { letters += 1; if picture[x, y] { spoiled += 1 } }
            if level < ground + 8 { beside += 1; if picture[x, y] { dots += 1 } }
        } }
        #expect(letters > 10_000 && spoiled * 200 < letters, "\(spoiled) of \(letters)")
        // The ground is the grey it is, neither white nor a blot.
        let expected = 1 - (Double(ground) / 245 - 0.12) / 0.78
        #expect(abs(Double(dots) / Double(beside) - min(1, expected)) < 0.06, "\(Double(dots) / Double(beside))")
    }

    @Test("Faint type on a black ground is white with its full stop, and creases and scuffs of it stay dark", arguments: [300, 600])
    func keepsFaintTypeOnBlack(dpi: Int) {
        // The back cover of singer.1994: letters of 0.2 to 0.3 of white on black, the stop after them 0.15.
        let canvas = Self.cover(ground: 4) { c in
            c.text("governed life and death", 200, 400, points: 12, 62, font: "Helvetica-Bold")
        }
        let mask = canvas.printMask(), end = (0..<1700).last { x in (300..<440).contains { mask[x, $0] } } ?? 0
        canvas.ground(end + 5, 380, 20, 20, 36)
        var page = canvas.scan()
        for (x, y, w, h) in [(300, 700, 45, 160), (900, 650, 130, 40), (1500, 760, 30, 34)] {   // creases that catch the light
            for py in y..<(y + h) { for px in x..<(x + w) { page.pixels[py * 3000 + px] = 48 } }
        }
        for y in 900..<1500 { for x in 200..<2300 { page.pixels[y * 3000 + x] = UInt8(8 + 7 * sin(Double(x) / 31) * cos(Double(y) / 47)) } }
        let picture = Self.picture(page, dpi: dpi).picture, k = 600 / dpi
        let stop = picture.cropped(to: Rect2I(x: (end + 9) / k, y: 384 / k, width: 12 / k, height: 12 / k)).countBlackPixels()
        #expect(stop == 0, "\(stop) black pixels in the stop")
        let strokes = BinaryMorphology.erodeBrick(canvas.printMask(), width: 9, height: 9, borderFillBlack: false)   // the mask is 4 px wider than the print
        let letters = dpi == 600 ? strokes : BinaryDownsampler.downsample2x(strokes, minBlackSubpixels: 4)
        let line = letters.cropped(to: Rect2I(x: 200 / k, y: 300 / k, width: (end - 200) / k, height: 140 / k)), drawn = picture.cropped(to: Rect2I(x: 200 / k, y: 300 / k, width: (end - 200) / k, height: 140 / k))
        let dark = line.bitwiseAnd(drawn).countBlackPixels()
        #expect(line.countBlackPixels() > 1000 && dark * 8 < line.countBlackPixels(), "\(dark) of \(line.countBlackPixels()) black")
        let creases = picture.cropped(to: Rect2I(x: 310 / k, y: 710 / k, width: 24 / k, height: 140 / k))
        #expect(creases.countBlackPixels() * 2 > 24 * 140 / k / k, "a crease is no print")
        let scuffs = Rect2I(x: 200 / k, y: 900 / k, width: 2100 / k, height: 600 / k)
        #expect(picture.cropped(to: scuffs).countBlackPixels() == scuffs.area)
    }

    /// Ink share of every square of `side` output pixels against the share that its grey stands for: the largest difference.
    static func unevenness(_ page: borrowing GrayscaleBuffer, _ picture: borrowing BinaryBitmap, white: Double, side: Int, within area: Rect2I) -> Double {
        var worst = 0.0
        for y in stride(from: area.minY, to: area.maxY - 2 * side, by: 2 * side) { for x in stride(from: area.minX, to: area.maxX - 2 * side, by: 2 * side) {
            var sum = 0.0
            for dy in 0..<(2 * side) { for dx in 0..<(2 * side) { sum += max(0, min(1, 1 - (Double(page.pixels[(y + dy) * page.width + x + dx]) / white - 0.12) / 0.78)) } }
            let ink = Double(picture.cropped(to: Rect2I(x: x / 2, y: y / 2, width: side, height: side)).countBlackPixels()) / Double(side * side)
            worst = max(worst, abs(ink - sum / Double(4 * side * side)))
        } }
        return worst
    }

    @Test("Black blots of a dark ground do not come back: a cloth and a worn dark ground are greys as dark as they are")
    func drawsNoBlots() {
        var random = TintTests.Random()
        var cloth = Self.cover(ground: 70) { _ in }.scan(), worn = Self.cover(ground: 50) { _ in }.scan()
        for y in 0..<1600 { for x in 0..<3000 {
            let i = y * 3000 + x
            cloth.pixels[i] = UInt8(max(0, min(255, 70 + ((x / 8 + y / 8) % 2 == 0 ? 14 : -14) + 16 * (random.next() - 0.5))))
            worn.pixels[i] = UInt8(50 + 28 * sin(Double(x) / 170) * cos(Double(y) / 130) + 6 * random.next())
        } }
        let area = Rect2I(x: 100, y: 100, width: 2300, height: 1400)
        for (name, page) in [("cloth", cloth), ("worn ground", worn)] {
            let (picture, off) = Self.picture(page, dpi: 300)
            let before = Self.unevenness(page, off, white: 245, side: 24, within: area), after = Self.unevenness(page, picture, white: 245, side: 24, within: area)
            #expect(before > 0.25, "\(name): the threshold spoils it (\(before))")
            #expect(after < 0.10, "\(name): \(after)")
        }
    }

    @Test("A photograph keeps its greys")
    func keepsAPhotograph() {
        var page = Self.cover(ground: 245) { Self.type($0, 40) }.scan()
        let area = Rect2I(x: 300, y: 300, width: 1500, height: 1200)
        for y in area.minY..<area.maxY { for x in area.minX..<area.maxX {
            // A sky, a hill before it, a face with eyes.
            let u = Double(x - area.minX) / 1500, v = Double(y - area.minY) / 1200
            var grey = v < 0.6 + 0.1 * sin(6 * u) ? 220 - 60 * v : 110 - 50 * u
            let d = hypot(u - 0.5, 0.8 * (v - 0.5)) / 0.2
            if d < 1 { grey = 200 - 90 * d * d * (0.5 + 0.5 * u) }
            for eye in [0.43, 0.57] where hypot(u - eye, 0.8 * (v - 0.45)) < 0.018 { grey = 50 }
            page.pixels[y * page.width + x] = UInt8(max(0, min(255, grey)))
        } }
        let picture = Self.picture(page, dpi: 300).picture
        let off = Self.unevenness(page, picture, white: 245, side: 24, within: Rect2I(x: 330, y: 330, width: 1440, height: 1140))
        #expect(off < 0.20, "\(off)")
    }
}
#endif

#if canImport(CoreText)
import CoreGraphics
import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
@testable import ScanTailorCLI
import ScanTailorPortableBackend

/// A wide grey area that is not drawn is named, whatever kept it from being drawn; and print on a small square stays.
@Suite("Printed tints: what is left white is named")
struct TintNamingTests {
    typealias Canvas = TintInvariantTests.Canvas
    typealias F = TintReviewFTests

    /// A page with one grey thing on it, and whether type stands above and below it.
    static func page(type: Bool = true, _ draw: (Canvas) -> Void) -> GrayscaleBuffer {
        let c = Canvas(3000, 4200)
        if type { c.lines(300, 4); c.lines(3000, 8) }
        draw(c)
        return c.scan()
    }

    /// Strips of a grey that changes from one to the other, down the page.
    static func gradient(_ c: Canvas, _ box: Rect2I, from: Int, to: Int) {
        for y in 0..<box.height { c.ground(box.minX, box.minY + y, box.width, 1, from + (to - from) * y / box.height) }
    }

    static let left: [(name: String, draw: @Sendable () -> GrayscaleBuffer)] = [
        ("a pie of three greys", { page { c in for (i, g) in [225, 195, 160].enumerated() { c.sector(1400, 1800, 550, from: Double(i) * 120, to: Double(i + 1) * 120, g) } } }),
        ("a pie of five greys with figures", { page { c in
            for (i, g) in [228, 210, 190, 165, 130].enumerated() { c.sector(1400, 1800, 600, from: Double(i) * 72, to: Double(i + 1) * 72, g) }
            c.text("12 %", 1600, 1700, points: 8, 30); c.text("31 %", 1100, 1700, points: 8, 30)
        } }),
        ("bars of two greys, one on the other", { page { c in for i in 0..<4 { c.tint(600 + 450 * i, 1300, 300, 500, 215); c.tint(600 + 450 * i, 1800, 300, 700, 170) } } }),
        ("a box that grows darker", { page { gradient($0, Rect2I(x: 400, y: 1200, width: 2100, height: 1200), from: 230, to: 150) } }),
        ("a dark box with white type", { page { c in c.tint(400, 1300, 2100, 700, 70); c.ground(700, 1500, 900, 30, 245); c.ground(700, 1650, 700, 30, 245) } }),
        ("one large grey panel", { page(type: false) { $0.tint(500, 700, 2000, 2600, 190) } }),
        ("a page whose print is all in one box", { page(type: false) { c in
            c.tint(500, 700, 2000, 2600, 215)
            for i in 0..<20 { c.text("the council held that nothing is lost", 640, 950 + i * 115, points: 10, 40) }
        } }),
    ]

    @Test("A wide grey area that is not drawn is named, with every pixel of the print on the page as it was", arguments: left.map(\.name))
    func namesWhatItLeavesWhite(name: String) throws {
        let page = try #require(Self.left.first { $0.name == name }).draw()
        let (found, ink) = F.search(page)
        let isMentioned = !found.doubtful.isEmpty || !found.layer.regions.isEmpty
        #expect(isMentioned)
        // What is neither drawn nor black already lies in a box that is named.
        let isSilent = Self.leavesGreyUnnamed(page, found, ink)
        #expect(!isSilent, "a stretch of grey without a word")
        #expect(ink.subtracting(found.print).countBlackPixels() * 500 <= ink.countBlackPixels())
    }

    /// Whether a square of 0.25 in is grey all over, white in the output, and outside every box that is named.
    static func leavesGreyUnnamed(_ page: borrowing GrayscaleBuffer, _ found: TintDetector.Findings, _ ink: borrowing BinaryBitmap) -> Bool {
        for y in stride(from: 0, to: page.height - 150, by: 50) {
            for x in stride(from: 0, to: page.width - 150, by: 50) {
                let square = Rect2I(x: x, y: y, width: 150, height: 150)
                var isGrey = true
                scan: for py in stride(from: y, to: y + 150, by: 10) { for px in stride(from: x, to: x + 150, by: 10) where page.pixels[py * page.width + px] > 232 { isGrey = false; break scan } }
                guard isGrey, ink.cropped(to: square).countBlackPixels() * 2 < square.area, found.layer.mask.cropped(to: square).countBlackPixels() * 2 < square.area else { continue }
                if !found.doubtful.contains(where: { $0.intersection(square).map { !$0.isEmpty } ?? false }) { return true }
            }
        }
        return false
    }

    @Test("Paper, a soft stain, a shadow and type are not named")
    func namesNoPaper() {
        let toned = Canvas(3000, 4200, paper: 215)
        toned.lines(300, 30)
        let halves = Canvas(3000, 4200, paper: 240)   // two leaves of different paper
        halves.ground(0, 0, 1500, 4200, 215)
        halves.lines(300, 30)
        let close = Canvas(3000, 4200, paper: 200)   // close-set type on dark paper
        for i in 0..<48 { close.text("Ad octavum dicendum quod licet magnus excessus sit in actu", 300, 300 + 78 * i, points: 9, 40, font: "Times New Roman Bold") }
        var pages = [("close-set type", F.softened(close.scan(grain: 16), radius: 3)), ("toned paper", toned.scan(grain: 16)), ("two papers", halves.scan())]
        for (name, light) in [("light from one side", { (x: Double, _: Double) in 1 - 0.35 * x }), ("a shadow at the gutter", { x, _ in 1 - 0.6 * exp(-x / 0.08) }),
                              ("a soft stain", { x, y in 1 - 0.25 / (1 + exp((hypot(x - 0.5, 1.4 * (y - 0.5)) - 0.2) / 0.03)) })] as [(String, (Double, Double) -> Double)] {
            let c = Canvas(3000, 4200)
            c.lines(300, 30)
            var page = c.scan()
            for y in 0..<page.height { for x in 0..<page.width {
                page.pixels[y * page.width + x] = UInt8(Double(page.pixels[y * page.width + x]) * light(Double(x) / Double(page.width), Double(y) / Double(page.height)))
            } }
            pages.append((name, page))
        }
        for (name, page) in pages {
            let found = F.search(page).found
            #expect(found.doubtful.isEmpty && found.layer.regions.isEmpty, "\(name): \(found.doubtful) \(found.layer.regions)")
        }
    }

    @Test("A figure in a square under 0.25 in stays, and so does what shows a white one", arguments: [("black", 62), ("black", 100), ("black", 130), ("grey", 100), ("grey", 130), ("white", 100), ("white", 130)])
    func keepsAFigureInASmallSquare(colour: String, side: Int) {
        let c = Canvas()
        c.lines(250, 2)
        for i in 0..<4 {
            c.tint(600 + (side + 40) * i, 900, side, side, colour == "white" ? 140 : 200)
            // In a corner, and in the middle.
            let x = 600 + (side + 40) * i + (i % 2 == 0 ? 6 : side / 2 - 9), y = 900 + (i % 2 == 0 ? 36 : side / 2 + 14)
            c.text("\(i + 1)", x, y, points: 5, colour == "black" ? 50 : colour == "grey" ? 110 : 245)
        }
        c.lines(1500, 6)
        let (found, ink) = F.search(c.scan())
        #expect(ink.cropped(to: Rect2I(x: 590, y: 890, width: 4 * (side + 40), height: side + 20)).countBlackPixels() > 300, "the threshold draws them")
        #expect(ink.subtracting(found.print).bitwiseAnd(c.printMask()).countBlackPixels() == 0)
        // A dark square that the threshold has drawn already, with its white figure, needs no dots.
        let isDrawn = ink.cropped(to: Rect2I(x: 600, y: 900, width: side, height: side)).countBlackPixels() * 2 > side * side
        #expect(found.layer.regions.count == 4 || !found.doubtful.isEmpty || (colour == "white" && isDrawn))
    }

    /// The box of the first review, scanned at `dpi` and brought to 600 DPI, a little askew.
    static func boxScanned(at dpi: Int) -> GrayscaleBuffer {
        let c = Canvas(3000, 4200)
        c.lines(400, 6); c.tint(400, 1300, 2100, 1100, 215)
        for i in 0..<8 { c.text("Shaded box, line \(i): the council held that nothing is lost; p. 12.", 460, 1430 + 115 * i, points: 9.5, 40) }
        c.lines(2800, 9)
        return c.scan(at: dpi)
    }

    @Test("The whole run draws a shaded box with eight lines, at three resolutions of the scan, and when the page is turned", arguments: [(300, 0.0), (400, 0), (600, 0), (600, 0.7)])
    func theRunDrawsABoxWithType(dpi: Int, turn: Double) async throws {
        var page = Self.boxScanned(at: dpi)
        if turn != 0 { page = SkewEstimator.deskew(page, by: turn, accelerator: PortableComputeAccelerator()) }
        let record = try #require(try await TintTests.run(page, tint: .halftone).manifest.pages.first)
        let drawn = record.tints?.count ?? 0, named = record.doubtfulTintBoxes?.count ?? 0
        #expect(drawn == 1 && named == 0)
    }
}
#endif

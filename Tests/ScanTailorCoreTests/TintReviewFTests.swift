#if canImport(CoreText)
import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore

/// The faults of review-f (session 9) on the drawing of printed tints. Needs TintTests.swift and TintInvariantTests.swift.
@Suite("Tint review F")
struct TintReviewFTests {
    typealias Canvas = TintInvariantTests.Canvas

    /// Another blur by a box of 2 * `radius` + 1 pixels each way: a softer scan.
    static func softened(_ page: borrowing GrayscaleBuffer, radius: Int) -> GrayscaleBuffer {
        var out = copy page
        let w = page.width, h = page.height
        for (step, count, lineStep, lines) in [(1, w, w, h), (w, h, 1, w)] {
            var row = [UInt8](repeating: 0, count: count)
            for l in 0..<lines {
                var sum = 0, n = 0
                for i in 0..<min(count, radius) { sum += Int(out.pixels[l * lineStep + i * step]); n += 1 }
                for i in 0..<count {
                    if i + radius < count { sum += Int(out.pixels[l * lineStep + (i + radius) * step]); n += 1 }
                    if i > radius { sum -= Int(out.pixels[l * lineStep + (i - radius - 1) * step]); n -= 1 }
                    row[i] = UInt8((sum + n / 2) / n)
                }
                for i in 0..<count { out.pixels[l * lineStep + i * step] = row[i] }
            }
        }
        return out
    }

    static func search(_ page: borrowing GrayscaleBuffer) -> (found: TintDetector.Findings, ink: BinaryBitmap) {
        let ink = TintTests.threshold(page)
        return (TintDetector().search(in: page, ink: ink), ink)
    }

    @Test("Ticks, dashes and small figures at the outline of a tint without other print stay", arguments: ["ticks", "dashes", "grey dashes", "figures in squares"])
    func keepsPrintAtTheOutline(what: String) {
        let c = Canvas()
        c.lines(250, 2)
        if what == "figures in squares" {
            for i in 0..<4 { c.tint(600 + 340 * i, 900, 300, 300, 200); c.text("\(i + 1)", 606 + 340 * i, 940, points: 5, 60) }
        } else { c.tint(700, 700, 1400, 800, 205) }
        switch what {
        case "ticks": for i in 1..<14 { c.rule(700 + 100 * i, 1476, 3, 24, 50) }
        case "dashes": for i in 0..<35 { c.rule(700 + 40 * i, 702, 24, 2, 40) }
        case "grey dashes": for i in 0..<35 { c.rule(700 + 40 * i, 702, 24, 4, 110) }
        default: break
        }
        c.lines(1950, 4)
        let (found, ink) = Self.search(c.scan())
        #expect(!found.layer.regions.isEmpty)
        #expect(ink.subtracting(found.print).bitwiseAnd(c.printMask()).countBlackPixels() == 0)
    }

    @Test("A shaded box on a soft scan is drawn or named", arguments: [0, 2, 4])
    func namesATintOnASoftScan(radius: Int) {
        let c = TintInvariantTests.box(212) { c in for i in 0..<8 { c.text("Shaded box, line \(i): the council held that nothing is lost.", 460, 730 + 115 * i, points: 9.5, 40) } }
        let page = c.scan(), found = Self.search(radius == 0 ? page : Self.softened(page, radius: radius)).found
        #expect(found.layer.regions.count + found.doubtful.count == 1)
    }

    @Test("A shaded box in a black frame is found, whatever the weight of the frame", arguments: [2, 6, 8, 12, 16])
    func findsAFramedBox(weight t: Int) {
        let c = TintInvariantTests.box(212) { c in
            c.text("In a frame", 480, 900, points: 11, 40)
            c.rule(400, 600, 2100, t, 40); c.rule(400, 1700 - t, 2100, t, 40); c.rule(400, 600, t, 1100, 40); c.rule(2500 - t, 600, t, 1100, 40)
        }
        let found = Self.search(c.scan()).found
        #expect(found.layer.regions.count + found.doubtful.count == 1)
    }

    @Test("Two greys that touch are not drawn as one", arguments: [185, 150])
    func partsTwoGreys(lower: Int) {
        let c = TintInvariantTests.box(218) { c in c.tint(400, 1200, 2100, 500, lower); c.text("Upper", 480, 900, points: 11, 40); c.text("Lower", 480, 1450, points: 11, 40) }
        let found = Self.search(c.scan()).found
        #expect(found.layer.regions.count + found.doubtful.count > 0)
        #expect(!found.layer.regions.contains { $0.box.height > 1000 }, "one grey for both")
    }

    @Test("Dots do not close white lettering that the threshold shows", arguments: [100, 120])
    func keepsWhiteLetteringOpen(grey: Int) {
        let c = TintInvariantTests.box(grey) { $0.text("Seven points, white on grey; i.e. n. 3", 480, 900, points: 7, 245) }
        let (found, ink) = Self.search(c.scan())
        let line = Rect2I(x: 480, y: 850, width: 900, height: 60)
        // The letters are the white inside the black halo of the threshold.
        let halo = ink.cropped(to: line), dots = found.layer.mask.cropped(to: line)
        let letters = BinaryMorphology.closeBrick(halo, width: 25, height: 25, borderFillBlack: false).subtracting(halo)
        #expect(letters.countBlackPixels() > 3000)
        #expect(dots.bitwiseAnd(letters).countBlackPixels() * 50 < letters.countBlackPixels())
    }

    @Test("A box too large for the window is named; toned paper is not", arguments: [(1200, 3000), (2600, 2600), (2800, 3600)])
    func namesAWideBox(width: Int, height: Int) {
        let c = Canvas(3600, 5000)
        c.lines(200, 3)
        c.tint(400, 700, width, height, 212)
        for y in stride(from: 850, to: 700 + height - 80, by: 115) { c.text("held that nothing", 460, y, points: 9.5, 40) }
        c.lines(4500, 3)
        let found = Self.search(c.scan()).found
        #expect(found.layer.regions.isEmpty && found.doubtful.count == 1)

        let toned = Canvas(3000, 2600, paper: 215)
        toned.lines(250, 19)
        #expect(Self.search(toned.scan()).found.doubtful.isEmpty)
    }

    @Test("The whole run names a shaded box on a soft scan and one in a side column")
    func theRunNamesThem() async throws {
        let column = Canvas(3600, 5400)
        column.lines(200, 2)
        column.tint(400, 500, 1200, 3000, 212)
        for y in stride(from: 650, to: 3420, by: 115) { column.text("held that nothing is lost", 460, y, points: 9.5, 40) }
        column.lines(5000, 2)
        let box = TintInvariantTests.box(212) { c in for i in 0..<8 { c.text("Shaded box, line \(i): the council held that nothing is lost.", 460, 730 + 115 * i, points: 9.5, 40) } }
        for page in [column.scan(), Self.softened(box.scan(), radius: 3)] {
            let record = try #require(try await TintTests.run(page, tint: .halftone).manifest.pages.first)
            #expect((record.tints?.count ?? 0) + (record.doubtfulTintBoxes?.count ?? 0) == 1)
        }
    }
}
#endif

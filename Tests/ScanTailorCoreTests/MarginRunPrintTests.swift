import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore

/// Print that shares its columns with a tall narrow cluster of upright type is no piece of a stamp (review B of
/// session 9). At `5114e05` (before the rule for runs) every number and every short note here is kept.
@Suite("Upright print that stacks into a tall cluster does not take its column along")
struct MarginRunPrintTests {
    static func fill(_ p: inout BinaryBitmap, _ r: Rect2I) {
        for y in r.minY..<r.maxY { for x in r.minX..<r.maxX { p.setPixel(x: x, y: y, isBlack: true) } }
    }
    static func text() -> BinaryBitmap {
        var page = BinaryBitmap(width: 3000, height: 4200, initialBlack: false)
        for i in 0..<44 { for x in stride(from: 700, to: 2300, by: 20) { fill(&page, Rect2I(x: x, y: 500 + 70 * i, width: 14, height: 40)) } }
        return page
    }

    @Test("A long narrow side note over four short ones: the short ones are kept")
    func notesUnderALongNote() {
        var page = Self.text()
        func line(_ y: Int, _ n: Int) { for k in 0..<n { Self.fill(&page, Rect2I(x: 440 + 20 * k, y: y, width: 14, height: 32)) } }
        for i in 0..<16 { line(700 + 42 * i, 10) }          // 0.32 x 1.10 in, 16 lines 10 px apart
        let ys = [1700, 2105, 2510, 2915]
        for y in ys { line(y, 6) }                          // 0.19 x 0.05 in
        let r = ContentBoxDetector().detect(in: page, dpi: 600)
        for y in ys { #expect(r.retainedClusters.contains { $0.exactBounds == Rect2I(x: 440, y: y, width: 114, height: 32) }, "note at \(y)") }
    }

    @Test("Page numbers of two figures, three of them so tight that they fuse: the other five are kept")
    func numbersUnderAFusedGroup() {
        var page = Self.text()
        for (y, h) in [(500, 60), (570, 60), (640, 40), (1000, 40), (1270, 40), (1600, 40), (2000, 40), (2400, 40)] {
            for x in [2500, 2526] { Self.fill(&page, Rect2I(x: x, y: y, width: 20, height: h)) }
        }
        let r = ContentBoxDetector().detect(in: page, dpi: 600)
        for y in [1000, 1270, 1600, 2000, 2400] {
            #expect(r.retainedClusters.contains { $0.exactBounds == Rect2I(x: 2500, y: y, width: 46, height: 40) }, "number at \(y)")
        }
    }

    @Test("Page numbers of one figure, five of them so tight that they fuse: the other five are kept")
    func singleFiguresUnderAFusedGroup() {
        var page = Self.text()
        // Upright figures, 24 x 40 px: a stack of them is one figure wide like a turned word, but taller than wide.
        for y in Array(stride(from: 500, to: 750, by: 50)) + [1000, 1270, 1600, 2000, 2400] {
            Self.fill(&page, Rect2I(x: 2500, y: y, width: 24, height: 40))
        }
        let r = ContentBoxDetector().detect(in: page, dpi: 600)
        for y in [1000, 1270, 1600, 2000, 2400] {
            #expect(r.retainedClusters.contains { $0.exactBounds == Rect2I(x: 2500, y: y, width: 24, height: 40) }, "number at \(y)")
        }
    }

    @Test("A broken rule down the margin over numbers: the numbers are kept")
    func numbersUnderABrokenRule() {
        var page = Self.text()
        for (y, h) in [(500, 400), (908, 60), (976, 60)] { Self.fill(&page, Rect2I(x: 2500, y: y, width: 30, height: h)) }
        let ys = [1270, 1600, 2000, 2400]
        for y in ys { for x in [2500, 2526] { Self.fill(&page, Rect2I(x: x, y: y, width: 20, height: 40)) } }
        let r = ContentBoxDetector().detect(in: page, dpi: 600)
        for y in ys {
            #expect(r.retainedClusters.contains { $0.exactBounds == Rect2I(x: 2500, y: y, width: 46, height: 40) }, "number at \(y)")
        }
    }
}

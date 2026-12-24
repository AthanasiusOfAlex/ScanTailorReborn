import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore

/// A page with few lines (pellegrino.1988 p4, the end of a contents list): the word gaps of its two full lines fall under
/// the gap after the numbers at the left, so the numbers are a column group behind an empty gap with little ink, and
/// were taken for an edge texture. The full lines keep the box wide, and the numbers were erased inside it.
@Suite("A cluster cut off by a gap, but inside the final box and like type, is kept")
struct IsolatedTypeInsideBoxTests {
    static let numeral = Rect2I(x: 710, y: 499, width: 84, height: 40)   // "xii", 1 px above the line beside it
    static let number = Rect2I(x: 702, y: 780, width: 74, height: 40)    // "14."

    /// The page: a short line beside each number, two full lines whose first word ends at x = 820, and a last short line.
    static func page(_ extra: (inout BinaryBitmap) -> Void = { _ in }) -> BinaryBitmap {
        var page = BinaryBitmap(width: 3000, height: 4200, initialBlack: false)
        func line(from x: Int, to end: Int, y: Int) {
            for gx in stride(from: x, to: end, by: 20) { MarginRunTests.fill(&page, Rect2I(x: gx, y: y, width: 14, height: 40)) }
        }
        line(from: 1900, to: 2200, y: 500)
        for y in [570, 640] {
            line(from: 700, to: 814, y: y)
            line(from: 870, to: 2300, y: y)
        }
        line(from: 870, to: 1200, y: 780)
        line(from: 870, to: 1150, y: 900)
        extra(&page)
        return page
    }

    @Test("The numeral and the number at the left of the lines are kept, and the box holds them whole")
    func numbersAreKept() throws {
        let bitmap = Self.page { page in
            for x in [710, 740, 770] { MarginRunTests.fill(&page, Rect2I(x: x, y: 499, width: 24, height: 40)) }
            for x in [702, 730] { MarginRunTests.fill(&page, Rect2I(x: x, y: 780, width: 22, height: 40)) }
            MarginRunTests.fill(&page, Rect2I(x: 764, y: 808, width: 12, height: 12))
        }
        let result = ContentBoxDetector().detect(in: bitmap, dpi: 600)
        for box in [Self.numeral, Self.number] {
            #expect(result.retainedClusters.contains { $0.exactBounds == box }, "\(box) is kept")
            #expect(!result.rejectedClusters.contains { $0.box == box }, "\(box) is not among the rejected")
        }
        let box = try #require(result.contentBox)
        #expect(box.minX == 700 && box.minY == 499)
    }

    @Test("A blot and a sliver at the same places stay out")
    func junkStaysOut() throws {
        let blot = Rect2I(x: 710, y: 780, width: 60, height: 60)
        let sliver = Rect2I(x: 720, y: 880, width: 8, height: 120)
        let bitmap = Self.page { page in
            MarginRunTests.fill(&page, blot)
            MarginRunTests.fill(&page, sliver)
        }
        let result = ContentBoxDetector().detect(in: bitmap, dpi: 600)
        for box in [blot, sliver] {
            #expect(result.rejectedClusters.contains { $0.box == box && $0.reason == .isolatedColumn }, "\(box) stays out")
        }
    }

    @Test("A cluster like type behind a gap but outside the box does not come back by this rule")
    func outsideTheBoxStaysOut() throws {
        // Lines from x = 1000 only; the word stands 0.2 in left of them, level with no line.
        var page = BinaryBitmap(width: 3000, height: 4200, initialBlack: false)
        for i in 0..<30 where !(10..<16).contains(i) {
            for x in stride(from: 1000, to: 2300, by: 20) { MarginRunTests.fill(&page, Rect2I(x: x, y: 500 + 70 * i, width: 14, height: 40)) }
        }
        let word = Rect2I(x: 800, y: 1400, width: 84, height: 40)
        for x in [800, 830, 860] { MarginRunTests.fill(&page, Rect2I(x: x, y: 1400, width: 24, height: 40)) }
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        #expect(result.rejectedClusters.contains { $0.box == word && $0.reason == .isolatedColumn })
        #expect(result.contentBox?.minX == 1000)
    }
}

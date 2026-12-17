import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorCLI

/// Rules F1 and F2 (what is left of finding 2.4 after session 5).
///
/// F1: a box pushed in to fit top to bottom keeps the side clearance (0.05 in) from the head and foot of the canvas,
/// in the harmonizer and in the vertical registration; a box too tall for it is centred. The loss guard's `flush`
/// line fires at head and foot up to the clearance plus 2 px and says the box "stands at" the edge it does not touch.
///
/// F2: a tier 3 page whose kept sideways offset would put the box off the canvas or within the side clearance stands
/// at the frame's edge on that side; an offset that fits is kept.
///
/// The harmonizer cases use the hand-built book of ``VerticalPlacementTests`` (300 dpi: canvas 1800 × 2550 px, frame
/// 1500 × 2400 at (150, 75), source frame at (300, 300) on scans 2100 × 3000), where the clearance is 15 px.
@Suite("F1, F2: clearance at head and foot, a tier 3 page at the frame's edge")
struct EdgeClearanceTests {
    typealias V = VerticalPlacementTests
    static let clearance = 15

    // MARK: - F1, the clamp

    @Test("The clamp keeps a box pushed in the clearance from both edges, centres one too tall for it, leaves one that fits")
    func clampKeepsTheClearance() {
        // Pushed in at the foot and at the head.
        #expect(MarginHarmonizer.clampOrigin(2375, span: 600, canvasSpan: 2550, clearance: 15) == 2550 - 15 - 600)
        #expect(MarginHarmonizer.clampOrigin(-225, span: 600, canvasSpan: 2550, clearance: 15) == 15)
        // A box that stands clear already does not move.
        #expect(MarginHarmonizer.clampOrigin(75, span: 2400, canvasSpan: 2550, clearance: 15) == 75)
        // Too tall for the clearance, not for the canvas: centred.
        #expect(MarginHarmonizer.clampOrigin(75, span: 2540, canvasSpan: 2550, clearance: 15) == 5)
        #expect(MarginHarmonizer.clampOrigin(-40, span: 2541, canvasSpan: 2550, clearance: 15) == 4)
        // Taller than the canvas: at the head, as before.
        #expect(MarginHarmonizer.clampOrigin(75, span: 2600, canvasSpan: 2550, clearance: 15) == 0)
    }

    @Test("F1 in the harmonizer: a block pushed in at the foot or the head stands 0.05 in clear of the canvas edge")
    func harmonizerKeepsTheClearance() throws {
        // A forced tier 3 keeps its offset on the scan: 2.3 in below the head of the frame, so it would run 0.5 in past
        // the foot of the canvas; one above the scan's frame would run past the head.
        let low = Rect2I(x: 900, y: 300 + 2300, width: 300, height: 600)
        let high = Rect2I(x: 900, y: 0, width: 300, height: 600)
        let book = V.harmonize(V.fullPages() + [V.input(8, low), V.input(9, high)], forced: [8: .standaloneFloating, 9: .standaloneFloating])
        #expect(book.canvasSize == Size2I(width: 1800, height: 2550))
        #expect(book.pagePlans[8].destinationOrigin.y == 2550 - Self.clearance - 600)
        #expect(book.pagePlans[9].destinationOrigin.y == Self.clearance)
    }

    @Test("F1 in the harmonizer: a box too tall for the clearance is centred top to bottom")
    func harmonizerCentresTheTooTallBox() throws {
        let tall = Rect2I(x: 900, y: 300, width: 300, height: 2540)
        let book = V.harmonize(V.fullPages() + [V.input(8, tall)], forced: [8: .standaloneFloating])
        #expect(book.canvasSize == Size2I(width: 1800, height: 2550))
        #expect(book.pagePlans[8].destinationOrigin.y == 5)
    }

    @Test("A camera book's low narrow block, pushed in at the foot, stands 0.05 in clear of it")
    func jitteryBookLowBlock() {
        let plan = V.harmonize(V.jitteryBook()).pagePlans[11]
        #expect(plan.destinationOrigin.y == 2550 - Self.clearance - 600)
    }

    // MARK: - F1, the registration

    @Test("F1 in the registration: a move clamped at the canvas edge keeps the clearance; a box too tall for it is centred")
    func registrationKeepsTheClearance() throws {
        let R = VerticalRegistrationTests.self
        let relaxed = VerticalRegistration.Configuration(maxShiftPitches: 10, maxShiftFrameFraction: 0.5)
        func registered(_ height: Int, destY: Int) -> (Int, [String]) {
            var tall = R.plan(10, top: 200, height: height, destY: destY)
            tall.sourceContentBox = Rect2I(x: 100, y: 200, width: 800, height: height)
            var inputs = R.headerBook()
            inputs.append(.init(plan: tall, anchor: R.header(tall, offset: 20)))
            let result = VerticalRegistration(configuration: relaxed).register(
                pages: inputs, versoFrame: R.frame, rectoFrame: R.frame, bodyLinePitch: R.pitch, edgeClearancePixels: 15)
            return (result.plans[8].destinationOrigin.y, result.records[8].flags)
        }
        // Wanted y = 176; the canvas is 1400 px tall: 1300 px leave room for the clearance at 1400 - 15 - 1300.
        let (y, flags) = registered(1300, destY: 90)
        #expect(y == 85)
        #expect(flags == ["registration:clamped"])
        // 1380 px leave 20 px: less than twice the clearance, so the box is centred.
        let (centred, _) = registered(1380, destY: 10)
        #expect(centred == 10)
        let (centredToo, _) = registered(1376, destY: 10)
        #expect(centredToo == 12)
    }

    // MARK: - F1, the loss guard

    @Test("F1 in the loss guard: head and foot within the clearance plus 2 px stand at the edge; the sides keep 2 px")
    func guardStandsAtTheEdge() throws {
        typealias L = PageReviewLossTests
        // 600 dpi: the clearance is 30 px. The foot 32 px from the edge is listed; 33 px is not.
        let foot = try #require(L.third(L.book { $0[2] = L.page(2, origin: Point2I(x: 600, y: 1168)) }))
        #expect(foot.lossKinds == ["flush"])
        #expect(foot.reasons.contains("the text block stands at the bottom edge of the page: it may have been pushed in to fit"), "\(L.text(foot))")
        #expect(L.findings(L.book { $0[2] = L.page(2, origin: Point2I(x: 600, y: 1167)) }).isEmpty)
        // The head, likewise.
        let head = try #require(L.third(L.book { $0[2] = L.page(2, origin: Point2I(x: 600, y: 32)) }))
        #expect(head.reasons.contains("the text block stands at the top edge of the page: it may have been pushed in to fit"), "\(L.text(head))")
        #expect(L.findings(L.book { $0[2] = L.page(2, origin: Point2I(x: 600, y: 33)) }).isEmpty)
        // A side 32 px from the edge is not listed; 2 px touches.
        #expect(L.findings(L.book { $0[2] = L.page(2, origin: Point2I(x: 1168, y: 600)) }).isEmpty)
        let both = try #require(L.third(L.book { $0[2] = L.page(2, origin: Point2I(x: 1198, y: 1168)) }))
        #expect(both.reasons.contains("the text block touches the right edge and stands at the bottom edge of the page: it may have been pushed in to fit"),
                "\(L.text(both))")
        // A box that touches the head still touches it.
        let touching = try #require(L.third(L.book { $0[2] = L.page(2, origin: Point2I(x: 600, y: 1)) }))
        #expect(touching.reasons.contains("the text block touches the top edge of the page: it may have been pushed in to fit"), "\(L.text(touching))")
    }

    // MARK: - F1 under margins smaller than the clearance (findings 2.2, 2.3)

    /// The book of ``VerticalPlacementTests`` laid out with `margins`.
    static func harmonize(_ pages: [MarginHarmonizer.PageInput], margins: PublicationMargins,
                          forced: [Int: MarginHarmonizer.PlacementTier] = [:]) -> MarginHarmonizer.BookLayoutModel {
        MarginHarmonizer(configuration: .init(margins: margins)).harmonizeBook(pages: pages, forcedTiers: forced)
    }

    static let zero = PublicationMargins.Dimension(value: 0)

    @Test("F1 keeps no more than the margin: with a head margin of 0 the full pages hang at the top edge, as configured")
    func zeroHeadMargin() throws {
        let book = Self.harmonize(V.fullPages(), margins: PublicationMargins(top: Self.zero))
        #expect(book.canvasSize == Size2I(width: 1800, height: 2400 + 75))
        for plan in book.pagePlans { #expect(plan.destinationOrigin.y == 0, "\(V.describe(plan))") }
    }

    @Test("F1 keeps no more than the margin: with a foot margin of 0 a block pushed in at the foot ends at the edge")
    func zeroFootMargin() throws {
        let low = Rect2I(x: 900, y: 300 + 2300, width: 300, height: 600)
        let book = Self.harmonize(V.fullPages() + [V.input(8, low)], margins: PublicationMargins(bottom: Self.zero),
                                  forced: [8: .standaloneFloating])
        #expect(book.canvasSize == Size2I(width: 1800, height: 75 + 2400))
        #expect(book.pagePlans[8].destinationOrigin.y == 2475 - 600)
    }

    @Test("The sides likewise: with a left margin of 0 the full pages stand at the left edge, not 0.05 in in")
    func zeroLeftMargin() throws {
        let book = Self.harmonize(V.fullPages(), margins: PublicationMargins(left: Self.zero))
        #expect(book.canvasSize == Size2I(width: 1650, height: 2550))
        for plan in book.pagePlans {
            #expect(plan.destinationOrigin.x == 0, "\(V.describe(plan))")
            #expect(plan.marginalFitShiftPixels == nil)
        }
    }

    @Test("F1 in the registration keeps no more than the margin: with no margin below the frame a clamped move ends at the foot")
    func registrationUnderAZeroFootMargin() throws {
        let R = VerticalRegistrationTests.self
        let relaxed = VerticalRegistration.Configuration(maxShiftPitches: 10, maxShiftFrameFraction: 0.5)
        // The frame runs to the canvas foot (1400): no margin below it.
        let frame = Rect2I(x: 100, y: 150, width: 800, height: 1250)
        var tall = R.plan(10, top: 200, height: 1300, destY: 90)
        tall.sourceContentBox = Rect2I(x: 100, y: 200, width: 800, height: 1300)
        var inputs = R.headerBook()
        inputs.append(.init(plan: tall, anchor: R.header(tall, offset: 20)))
        let result = VerticalRegistration(configuration: relaxed).register(
            pages: inputs, versoFrame: frame, rectoFrame: frame, bodyLinePitch: R.pitch, edgeClearancePixels: 15,
            canvasHeight: 1400)
        #expect(result.plans[8].destinationOrigin.y == 100)
        #expect(result.records[8].flags == ["registration:clamped"])
    }

    @Test("The loss guard: a box where margins of 0 put it is not flush; one nearer an edge than the frame is")
    func guardUnderZeroMargins() throws {
        typealias L = PageReviewLossTests
        // The book's frame at the top edge: a page at y = 0 stands where the margins put it.
        var atEdge = L.book { $0[2] = L.page(2, origin: Point2I(x: 600, y: 0)) }
        atEdge.rectoCanonicalFrame = Rect2I(x: 600, y: 0, width: 3000, height: 4800)
        atEdge.versoCanonicalFrame = atEdge.rectoCanonicalFrame
        #expect(L.findings(atEdge).isEmpty, "\(L.findings(atEdge).map(L.text))")
        // With the frame 600 px down, the same page touches the top edge.
        let pushed = try #require(L.third(L.book { $0[2] = L.page(2, origin: Point2I(x: 600, y: 0)) }))
        #expect(pushed.lossKinds == ["flush"])
        // A margin of 18 px (under the clearance): 18 px is where the frame stands; 10 px is nearer and stands at it.
        var small = L.book { $0[2] = L.page(2, origin: Point2I(x: 600, y: 10)) }
        small.rectoCanonicalFrame = Rect2I(x: 600, y: 18, width: 3000, height: 4800)
        let nearer = try #require(L.third(small))
        #expect(nearer.reasons.contains("the text block stands at the top edge of the page: it may have been pushed in to fit"), "\(L.text(nearer))")
        small.pages[2] = L.page(2, origin: Point2I(x: 600, y: 18))
        #expect(L.third(small) == nil)
    }

    @Test("The loss guard uses the clearance the run recorded")
    func guardUsesTheRecordedClearance() throws {
        typealias L = PageReviewLossTests
        var m = L.book { $0[2] = L.page(2, origin: Point2I(x: 600, y: 62)) }
        #expect(L.findings(m).isEmpty, "the default clearance (30 px) plus 2 px")
        m.marginalFitClearancePixels = 60
        #expect(L.third(m)?.lossKinds == ["flush"])
        m.pages[2] = L.page(2, origin: Point2I(x: 600, y: 63))
        #expect(L.findings(m).isEmpty)
    }

    // MARK: - F2

    /// A tier 3 block 600 × 400 px whose left edge is at `x` on the scan.
    static func floating(_ x: Int, width: Int = 600) -> MarginHarmonizer.PageLayoutPlan {
        let block = Rect2I(x: x, y: 800, width: width, height: 400)
        let plan = V.harmonize(V.fullPages() + [V.input(8, block)]).pagePlans[8]
        #expect(plan.tier == .standaloneFloating)
        return plan
    }

    @Test("F2: a tier 3 block whose offset would put it off the canvas, or within the clearance, stands at the frame's left edge")
    func floatingBlockAtTheLeftFrameEdge() {
        // The scan's frame is centred at x = 1050; a block at x = 50 keeps an offset of -700 px: x = -100 on the canvas.
        #expect(Self.floating(50).destinationOrigin.x == 150)
        // At x = 160 the offset would leave it 10 px from the edge: within the clearance.
        #expect(Self.floating(160).destinationOrigin.x == 150)
    }

    @Test("F2: a tier 3 block whose offset would put it off the canvas at the right stands at the frame's right edge")
    func floatingBlockAtTheRightFrameEdge() {
        // Offset +700 px: x = 1300, its right edge at 1900 on an 1800 px canvas. The frame ends at 1650.
        #expect(Self.floating(1450).destinationOrigin.x == 1650 - 600)
    }

    @Test("F2: a tier 3 block whose offset fits keeps it")
    func floatingBlockThatFitsKeepsItsOffset() {
        // Offset +350 px: x = 1000, its right edge 300 px from the canvas edge.
        #expect(Self.floating(1150, width: 500).destinationOrigin.x == 1000)
        // Offset -560 px: x = 40, clear of the 15 px clearance.
        #expect(Self.floating(190).destinationOrigin.x == 40)
    }
}

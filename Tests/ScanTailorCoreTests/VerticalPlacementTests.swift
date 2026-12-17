import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline

/// Rulings R3 and R4 (rule V of session 5): an opening keeps its sinkage if the original has it; title pages and
/// front matter keep their height. Ruling R7: an outlier page that fits the book's page is laid out on it; otherwise
/// the page is fitted to its content. Ruling R1: the default margins.
///
/// The book is built by hand at 300 dpi with the default margins (0.25 in = 75 px top and bottom, 0.5 in = 150 px left
/// and right): scans 2100 × 3000 px whose text block is 1500 × 2400 px at (300, 300 ± 9), so the canvas is
/// 1800 × 2550 px with the frame at (150, 75). The full pages jitter by 0.03 in (9 px), so `snap` is its floor of
/// 0.08 in (24 px) and the reach of a header and the least sinkage are 0.25 in (75 px).
@Suite("R3, R4, R7, R1: vertical placement, outlier pages, default margins")
struct VerticalPlacementTests {
    typealias Detection = ContentBoxDetector.DetectionResult
    typealias Plan = MarginHarmonizer.PageLayoutPlan
    static let dpi = 300
    static let scan = Size2I(width: 2100, height: 3000)
    /// Offsets of the full pages from y = 300: each side's median is 300, its foot line 2700.
    static let jitter = [0, 0, -9, 9, 9, -9, 0, 0]

    static func detection(_ box: Rect2I, block: Rect2I? = nil) -> Detection {
        Detection(
            contentBox: box, mainBodyBox: block ?? box,
            retainedClusters: [.init(exactBounds: box, foregroundPixels: max(1, box.area / 5))],
            rejectedClusters: [], textBlockBox: block ?? box, confidence: 0.95)
    }

    static func input(_ index: Int, _ box: Rect2I?, header: Bool = false, pageSize: Size2I = scan) -> MarginHarmonizer.PageInput {
        let detection = box.map { detection($0) }
            ?? Detection(contentBox: nil, mainBodyBox: nil, retainedClusters: [], rejectedClusters: [], confidence: 1)
        return MarginHarmonizer.PageInput(
            pageIndex: index, side: index.isMultiple(of: 2) ? .recto : .verso, pageSize: pageSize, dpi: dpi,
            detection: detection, hasRunningHeader: header)
    }

    /// Eight full pages with running headers, 0.03 in of jitter.
    static func fullPages(header: Bool = true) -> [MarginHarmonizer.PageInput] {
        jitter.enumerated().map { k, dy in input(k, Rect2I(x: 300, y: 300 + dy, width: 1500, height: 2400), header: header) }
    }

    static func harmonize(_ pages: [MarginHarmonizer.PageInput], forced: [Int: MarginHarmonizer.PlacementTier] = [:]) -> MarginHarmonizer.BookLayoutModel {
        MarginHarmonizer().harmonizeBook(pages: pages, forcedTiers: forced)
    }

    static func describe(_ plan: Plan) -> String {
        "\(plan.tier.rawValue) \(plan.destinationOrigin.x),\(plan.destinationOrigin.y) \(plan.canvasSize.width)x\(plan.canvasSize.height) \(plan.verticalAnchorEdge?.rawValue ?? "-")"
    }

    // MARK: - V3

    @Test("A tier 1 opening sunk 0.5 in whose foot is on the foot line keeps its drop, its foot on the median foot line")
    func openingKeepsItsSinkage() throws {
        let opening = Rect2I(x: 300, y: 450, width: 1500, height: 2250)
        let book = Self.harmonize(Self.fullPages() + [Self.input(8, opening)])
        let plan = book.pagePlans[8]
        #expect(plan.tier == .fullBody)
        #expect(plan.verticalAnchorEdge == .bottom)
        #expect(plan.destinationOrigin.y == 75 + 150)
        #expect(plan.destinationOrigin.y + opening.height == 75 + 2400)
        // The full pages hang from the top, as before.
        for k in 0..<8 { #expect(book.pagePlans[k].destinationOrigin.y == 75 && book.pagePlans[k].verticalAnchorEdge == nil) }

        // Registration leaves it where it is, and it does not feed the body line.
        let anchor = PageTopAnchor(kind: .bodyBaseline, anchorY: opening.minY + 40, firstBodyBaselineY: opening.minY + 40, confidence: 0.9)
        let registered = VerticalRegistration().register(
            pages: book.pagePlans.map { .init(plan: $0, anchor: $0.pageIndex == 8 ? anchor : nil) },
            versoFrame: book.versoCanonicalFrame, rectoFrame: book.rectoCanonicalFrame, bodyLinePitch: nil)
        #expect(registered.records[8].method == .preserved)
        #expect(registered.records[8].flags == ["registration:bottomAnchored"])
        #expect(registered.plans[8].destinationOrigin.y == 75 + 150)
    }

    @Test("A full tier 1 page displaced 0.15 in on its scan still hangs from the top")
    func displacedFullPageHangsFromTheTop() {
        let displaced = Rect2I(x: 300, y: 345, width: 1500, height: 2400)
        let plan = Self.harmonize(Self.fullPages() + [Self.input(8, displaced)]).pagePlans[8]
        #expect(plan.tier == .fullBody)
        #expect(plan.destinationOrigin.y == 75)
        #expect(plan.verticalAnchorEdge == nil)
    }

    @Test("A tier 2 block 0.5 in below the head and far from the foot keeps its height on the page")
    func partialBlockBelowTheHeadIsNatural() {
        let block = Rect2I(x: 300, y: 450, width: 1500, height: 1200)
        let plan = Self.harmonize(Self.fullPages() + [Self.input(9, block)]).pagePlans[8]
        #expect(plan.tier == .edgeAnchoredPartial)
        #expect(plan.verticalAnchorEdge == .natural)
        #expect(plan.destinationOrigin.y == 75 + 150)
    }

    @Test("A tier 2 block that starts at the head (within snap) hangs from the top; one ending at the foot sits on the foot line")
    func partialBlocksSnap() {
        let ending = Rect2I(x: 300, y: 315, width: 1500, height: 1200)
        let opening = Rect2I(x: 300, y: 1490, width: 1500, height: 1200)
        let book = Self.harmonize(Self.fullPages(header: false) + [Self.input(8, ending), Self.input(9, opening)])
        #expect(book.pagePlans[8].verticalAnchorEdge == .top && book.pagePlans[8].destinationOrigin.y == 75)
        #expect(book.pagePlans[9].verticalAnchorEdge == .bottom)
        // The foot on the median foot line (2700 on the scan, 2475 on the canvas), not on the frame bottom.
        #expect(book.pagePlans[9].destinationOrigin.y + opening.height == 75 + 2400)
    }

    @Test("A 'header' page sunk 2.9 in is not treated as a header page; one within reach of the head is")
    func sunkHeaderIsRefused() {
        // The end of a letter: its first line taken for a running header, 2.9 in below the head; its foot on the line.
        let sunk = Rect2I(x: 300, y: 300 + 870, width: 1500, height: 1530)
        let book = Self.harmonize(Self.fullPages() + [Self.input(8, sunk, header: true)])
        let plan = book.pagePlans[8]
        #expect(plan.verticalAnchorEdge == .bottom)
        #expect(plan.destinationOrigin.y == 75 + 870)
        #expect(plan.runningHeaderRefused == true)

        // Registration does not register it on its "header".
        let anchor = PageTopAnchor(kind: .runningHeader, anchorY: sunk.minY + 20, headerBaselineY: sunk.minY + 20, confidence: 0.9)
        let registered = VerticalRegistration().register(
            pages: book.pagePlans.map { .init(plan: $0, anchor: $0.pageIndex == 8 ? anchor : nil) },
            versoFrame: book.versoCanonicalFrame, rectoFrame: book.rectoCanonicalFrame, bodyLinePitch: nil)
        #expect(registered.records[8].method != .header)
        #expect(registered.plans[8].destinationOrigin.y == 75 + 870)

        // A short header page 0.2 in below the head (within 0.25 in) still hangs from the top.
        let near = Rect2I(x: 600, y: 300 + 60, width: 700, height: 600)
        let nearPlan = Self.harmonize(Self.fullPages() + [Self.input(8, near, header: true)]).pagePlans[8]
        #expect(nearPlan.tier == .edgeAnchoredPartial && nearPlan.verticalAnchorEdge == .top)
        #expect(nearPlan.destinationOrigin.y == 75)
        #expect(nearPlan.runningHeaderRefused == nil)
    }

    @Test("A block that runs past the foot line under rule 5 is kept 0.1 in from the canvas edge")
    func naturalBlockKeepsClearOfTheEdge() {
        // A narrow block (tier 3) 2.0 in below the head, ending 0.67 in below the foot line.
        let low = Rect2I(x: 900, y: 300 + 2000, width: 300, height: 600)
        let plan = Self.harmonize(Self.fullPages() + [Self.input(8, low)]).pagePlans[8]
        #expect(plan.tier == .standaloneFloating)
        #expect(plan.verticalAnchorEdge == .natural)
        #expect(plan.destinationOrigin.y == 2550 - 30 - 600)
    }

    @Test("A title page keeps its height; a forced tier keeps the old rule")
    func titlePageAndForcedTier() {
        let title = Rect2I(x: 900, y: 800, width: 300, height: 200)
        let opening = Rect2I(x: 300, y: 450, width: 1500, height: 2250)
        let book = Self.harmonize(Self.fullPages() + [Self.input(8, title), Self.input(9, opening)], forced: [9: .fullBody])
        #expect(book.pagePlans[8].destinationOrigin.y == 75 + 500)
        #expect(book.pagePlans[8].verticalAnchorEdge == .natural)
        #expect(book.pagePlans[9].destinationOrigin.y == 75 && book.pagePlans[9].verticalAnchorEdge == nil)
    }

    @Test("The manifest fields of rule V: the source frames and the snap")
    func sourceFramesAreRecorded() throws {
        let book = Self.harmonize(Self.fullPages())
        #expect(book.rectoSourceFrame == Rect2I(x: 300, y: 300, width: 1500, height: 2400))
        #expect(book.versoSourceFrame == Rect2I(x: 300, y: 300, width: 1500, height: 2400))
        #expect(book.placementSnapPixels == 24)
        let data = try JSONEncoder().encode(book)
        #expect(try JSONDecoder().decode(MarginHarmonizer.BookLayoutModel.self, from: data) == book)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["rectoSourceFrame", "versoSourceFrame", "placementSnapPixels"] { json[key] = nil }
        let old = try JSONDecoder().decode(MarginHarmonizer.BookLayoutModel.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.rectoSourceFrame == nil && old.placementSnapPixels == nil)
    }

    // MARK: - V1: scans that share no frame

    /// Full pages whose tops jitter by 0.5 in and more (more than the cap of 12 % of the frame height), and pages of
    /// every kind; scans 3600 px tall.
    static func jitteryBook() -> [MarginHarmonizer.PageInput] {
        let tall = Size2I(width: 2100, height: 3600)
        let full = [100, 100, 400, 400, 700, 700, 1000, 1000].enumerated().map { k, y in
            input(k, Rect2I(x: 300, y: y, width: 1500, height: 2400), header: true, pageSize: tall)
        }
        return full + [
            input(8, Rect2I(x: 300, y: 850, width: 1500, height: 2250), pageSize: tall),              // an opening
            input(9, Rect2I(x: 300, y: 700, width: 1500, height: 1200), pageSize: tall),              // a partial block
            input(10, Rect2I(x: 300, y: 1500, width: 1500, height: 1500), header: true, pageSize: tall), // a sunk "header"
            input(11, Rect2I(x: 900, y: 2900, width: 300, height: 600), pageSize: tall),              // low, narrow
            input(12, Rect2I(x: 300, y: 1450, width: 1500, height: 1500), pageSize: tall),            // ends at a foot
        ]
    }

    @Test("When the full pages jitter by more than the cap, every plan is as before rule V")
    func jitteryBookKeepsTheOldRules() {
        let book = Self.harmonize(Self.jitteryBook())
        let got = book.pagePlans.map(Self.describe)
        let expected = [
            "fullBody 150,75 1800x2550 -",
            "fullBody 150,75 1800x2550 -",
            "fullBody 150,75 1800x2550 -",
            "fullBody 150,75 1800x2550 -",
            "fullBody 150,75 1800x2550 -",
            "fullBody 150,75 1800x2550 -",
            "fullBody 150,75 1800x2550 -",
            "fullBody 150,75 1800x2550 -",
            "fullBody 150,75 1800x2550 -",
            "edgeAnchoredPartial 150,75 1800x2550 top",
            "edgeAnchoredPartial 150,75 1800x2550 top",
            "standaloneFloating 750,1935 1800x2550 -",   // pushed in at the foot: 0.05 in clear (rule F1)
            "edgeAnchoredPartial 150,975 1800x2550 bottom",
        ]
        #expect(got == expected, "\(got)")
        #expect(book.placementSnapPixels == nil)
    }

    // MARK: - R7: outlier pages

    static func harmonizeWithOutliers(_ outliers: [MarginHarmonizer.PageInput], isolate: Bool = true) -> MarginHarmonizer.BookLayoutModel {
        MarginHarmonizer().harmonizeBook(
            pages: fullPages() + outliers, dimensionOutliers: Set(outliers.map(\.pageIndex)), isolateOutliers: isolate)
    }

    @Test("A landscape outlier larger than the book's page gets a page fitted to it: the box plus the margins, the box at the margins")
    func largeOutlierIsFitted() throws {
        let landscape = Size2I(width: 3000, height: 2100)
        let table = Rect2I(x: 200, y: 250, width: 2600, height: 1700)
        let book = Self.harmonizeWithOutliers([Self.input(8, table, pageSize: landscape)])
        let plan = book.pagePlans[8]
        #expect(plan.canvasSize == Size2I(width: 2600 + 300, height: 1700 + 150))
        #expect(plan.destinationOrigin == Point2I(x: 150, y: 75))
        #expect(plan.proposedCanvasSize == landscape)
        #expect(book.canvasSize == Size2I(width: 1800, height: 2550))
    }

    @Test("An outlier taller than the book's canvas (though within the frame's tolerance) is fitted, not cut at the foot")
    func tallOutlierIsNotCut() throws {
        // 2590 px is within 8 % of the 2400 px frame, but taller than the 2550 px canvas.
        let tall = Rect2I(x: 300, y: 250, width: 1500, height: 2590)
        let plan = Self.harmonizeWithOutliers([Self.input(8, tall, pageSize: Size2I(width: 2100, height: 3000))]).pagePlans[8]
        #expect(plan.canvasSize == Size2I(width: 1500 + 300, height: 2590 + 150))
        #expect(plan.destinationOrigin == Point2I(x: 150, y: 75))
    }

    @Test("A fitted page is not shrunk below two thirds of the book's page: a tall narrow strip gets the book's width, its own height, centred")
    func fittedPageKeepsTwoThirds() throws {
        // A fore-edge strip 0.45 in wide and 9 in tall, the only thing kept on an outlier scan.
        let strip = Rect2I(x: 260, y: 40, width: 135, height: 2700)
        let plan = Self.harmonizeWithOutliers([Self.input(8, strip, pageSize: Size2I(width: 2100, height: 2800))]).pagePlans[8]
        // Width: 135 + 300 px is less than 2/3 of 1800: the book's width, the strip centred. Height: 2700 + 150 px.
        #expect(plan.canvasSize == Size2I(width: 1800, height: 2700 + 150))
        #expect(plan.destinationOrigin == Point2I(x: (1800 - 135) / 2, y: 75))
    }

    @Test("An outlier from an unsplit scan whose box fits the book's page is laid out on it: block centred, vertical by rule V")
    func fittingOutlierTakesTheBooksPage() throws {
        // A text page on the right half of a scan two pages wide, sunk 0.6 in, its foot on the foot line.
        let spread = Size2I(width: 4200, height: 3000)
        let opening = Rect2I(x: 2400, y: 480, width: 1500, height: 2220)
        let plan = Self.harmonizeWithOutliers([Self.input(8, opening, pageSize: spread)]).pagePlans[8]
        #expect(plan.canvasSize == Size2I(width: 1800, height: 2550))
        #expect(plan.proposedCanvasSize == spread)
        #expect(plan.destinationOrigin == Point2I(x: 150, y: 75 + 180))
        #expect(plan.verticalAnchorEdge == .bottom)

        // A scan of another height: the box is centred in the frame.
        let tall = Size2I(width: 4200, height: 4000)
        let centred = Self.harmonizeWithOutliers([Self.input(8, opening, pageSize: tall)]).pagePlans[8]
        #expect(centred.canvasSize == Size2I(width: 1800, height: 2550))
        #expect(centred.destinationOrigin == Point2I(x: 150, y: 75 + (2400 - 2220) / 2))
    }

    @Test("A blank outlier gets the book's page; shared outlier canvases keep the old placement")
    func blankOutlierAndSharedMode() throws {
        let landscape = Size2I(width: 3000, height: 2100)
        let blank = Self.harmonizeWithOutliers([Self.input(8, nil, pageSize: landscape)]).pagePlans[8]
        #expect(blank.canvasSize == Size2I(width: 1800, height: 2550))
        #expect(blank.proposedCanvasSize == landscape)

        let table = Rect2I(x: 200, y: 250, width: 2600, height: 1700)
        let shared = Self.harmonizeWithOutliers([Self.input(8, table, pageSize: landscape)], isolate: false).pagePlans[8]
        #expect(shared.canvasSize == Size2I(width: 1800, height: 2550))
        #expect(shared.tier == .standaloneFloating)
        #expect(shared.destinationOrigin == Point2I(x: 0, y: 25))
    }

    // MARK: - R1

    @Test("The default margins are 0.5 in at the sides and 0.25 in at head and foot, and a plain book's canvas is its block plus exactly these")
    func defaultMargins() {
        let margins = PublicationMargins.publicationDefault
        #expect(margins.left.toPixels(atDPI: 600) == 300 && margins.right.toPixels(atDPI: 600) == 300)
        #expect(margins.top.toPixels(atDPI: 600) == 150 && margins.bottom.toPixels(atDPI: 600) == 150)
        #expect(margins.inner == nil && margins.outer == nil)
        let book = Self.harmonize(Self.fullPages())
        #expect(book.canvasSize == Size2I(width: 1500 + 2 * 150, height: 2400 + 2 * 75))
        #expect(book.rectoCanonicalFrame.origin == Point2I(x: 150, y: 75))
    }
}

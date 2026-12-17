import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore

/// Rules N1 to N4 of the narrow-block diagnosis (session 5, second part): the columns a page is placed by, the gate of
/// rule V, registration under rule V, and a block without column edges.
///
/// The books are built by hand at 300 dpi with the default margins, as in ``TextBlockPlacementTests``: scans
/// 2100 × 3000 px whose text block is 1500 × 2400 px at (300, 300), a canvas of 1800 × 2550 px with the frame at
/// (150, 75). At 300 dpi 0.03 in is 9 px, 0.35 in 105 px, 0.8 in 240 px.
@Suite("N1 to N4: placement columns, the gate of rule V, registration under rule V, blocks without column edges")
struct PlacementColumnsTests {
    typealias Detection = ContentBoxDetector.DetectionResult
    typealias Plan = MarginHarmonizer.PageLayoutPlan
    static let dpi = 300
    static let scan = Size2I(width: 2100, height: 3000)
    static let block = Rect2I(x: 300, y: 300, width: 1500, height: 2400)

    static func union(_ boxes: [Rect2I]) -> Rect2I { boxes.dropFirst().reduce(boxes[0]) { $0.union($1) } }

    /// A page of `lines` (and `marginal` print, `extra` retained clusters that are not marginal print) whose text block
    /// is `textBlock` (as the detector's commonest line ends give it), its rows the lines'.
    static func page(lines: [Rect2I], textBlock: Rect2I, marginal: [Rect2I] = [], extra: [Rect2I] = []) -> Detection {
        let body = union(lines + extra)
        let boxes = lines + marginal + extra
        return Detection(
            contentBox: union(boxes), mainBodyBox: body,
            retainedClusters: boxes.map { .init(exactBounds: $0, foregroundPixels: max(1, $0.area / 5)) },
            rejectedClusters: [],
            textBlockBox: Rect2I(minX: textBlock.minX, minY: body.minY, maxX: textBlock.maxX, maxY: body.maxY),
            marginaliaBoxes: marginal, confidence: 0.95)
    }

    /// A full page: one cluster, its text block `block`.
    static func fullPage(_ dy: Int = 0) -> Detection {
        let box = block.offsetBy(dx: 0, dy: dy)
        return Detection(
            contentBox: box, mainBodyBox: box,
            retainedClusters: [.init(exactBounds: box, foregroundPixels: box.area / 5)],
            rejectedClusters: [], textBlockBox: box, confidence: 0.95)
    }

    static func input(_ index: Int, _ detection: Detection, header: Bool = false, pageSize: Size2I = scan) -> MarginHarmonizer.PageInput {
        MarginHarmonizer.PageInput(
            pageIndex: index, side: index.isMultiple(of: 2) ? .recto : .verso, pageSize: pageSize, dpi: dpi,
            detection: detection, hasRunningHeader: header)
    }

    /// Eight full pages and `page` as page 8 (a recto).
    static func harmonize(_ page: Detection, outlier: Bool = false) -> Plan {
        let pages = (0..<8).map { input($0, fullPage()) } + [input(8, page)]
        return MarginHarmonizer().harmonizeBook(
            pages: pages, dimensionOutliers: outlier ? [8] : [], isolateOutliers: outlier
        ).pagePlans[8]
    }

    // MARK: - N1

    /// 34 lines 30 px tall, 70 px apart from y = 300: 2 at the full measure (300 to 1800), 30 indented 0.25 in on both
    /// sides (375 to 1725), 2 at the full measure. The indent outnumbers the measure: the text block is the indent.
    static let indentedLines: [Rect2I] = (0..<34).map { k in
        let full = k < 2 || k >= 32
        return Rect2I(x: full ? 300 : 375, y: 300 + 70 * k, width: full ? 1500 : 1350, height: 30)
    }
    static let indent = Rect2I(x: 375, y: 300, width: 1350, height: 2340)
    /// A folio bar in the outer margin, level with the rows: marginal print.
    static let folio = Rect2I(x: 1850, y: 1000, width: 40, height: 30)

    /// Where a plan puts source column `x` on the canvas.
    static func canvasX(_ plan: Plan, _ x: Int) -> Int { plan.destinationOrigin.x + x - plan.sourceContentBox!.minX }

    @Test("Line ends: the outermost ends shared by two lines of line height within 0.03 in; a lone end, a tall cluster and too few lines do not count")
    func lineEnds() throws {
        let lines = [
            Rect2I(x: 300, y: 300, width: 1500, height: 30), Rect2I(x: 305, y: 370, width: 1490, height: 30),
            Rect2I(x: 375, y: 440, width: 1350, height: 30), Rect2I(x: 375, y: 510, width: 1350, height: 30),
            Rect2I(x: 250, y: 580, width: 1300, height: 30),   // a lone start further out
            Rect2I(x: 200, y: 650, width: 1700, height: 200),  // a figure: taller than a line
            Rect2I(x: 200, y: 900, width: 1700, height: 200),
            Rect2I(x: 900, y: 1000, width: 200, height: 30),   // too short to be a line
        ]
        let rows = Rect2I(x: 0, y: 300, width: 2100, height: 900)
        let ends = try #require(MarginHarmonizer.lineEnds(of: lines, rows: rows, minWide: 240, scale: 0.5))
        #expect(ends.left == 300)
        #expect(ends.right == 1800)
        #expect(MarginHarmonizer.lineEnds(of: Array(lines.prefix(2)), rows: rows, minWide: 240, scale: 0.5) == nil)
        // Lines outside the rows do not count.
        #expect(MarginHarmonizer.lineEnds(of: lines, rows: Rect2I(x: 0, y: 2000, width: 2100, height: 100), minWide: 240, scale: 0.5) == nil)
    }

    @Test("N1: a page of 4 full-measure lines and 30 lines indented 0.25 in on both sides is centred on the full measure")
    func indentedPassageIsCentredOnTheMeasure() throws {
        let plan = Self.harmonize(Self.page(lines: Self.indentedLines, textBlock: Self.indent, marginal: [Self.folio]))
        #expect(plan.tier == .fullBody)
        #expect(plan.placementColumns == Rect2I(minX: 300, minY: 300, maxX: 1800, maxY: 2640))
        #expect(Self.canvasX(plan, 300) == 150, "the full measure at \(Self.canvasX(plan, 300))")
        #expect(plan.textBlockBox?.minX == 375, "the text block is still the detector's")
    }

    @Test("N1: the same page with a smudge widening the box by 0.33 in on one side (no line ends there) keeps its text block")
    func smudgeKeepsTheBlock() throws {
        // The box without marginal print is 1600 px wide: within the tolerance (1620) and nearer the frame than the
        // indent (1350), so the line ends, not the tolerance, decide: no two lines start at 200.
        let smudge = Rect2I(x: 200, y: 1500, width: 100, height: 100)
        let plan = Self.harmonize(Self.page(lines: Self.indentedLines, textBlock: Self.indent, marginal: [Self.folio], extra: [smudge]))
        #expect(plan.placementColumns == nil)
        #expect(plan.tier == .standaloneFloating)
    }

    @Test("N1: a page whose line fused with a side note ends alone, within the frame's tolerance, keeps its text block")
    func fusedNoteKeepsTheBlock() throws {
        // Line 10 fused with a note out to x = 1900: the box without marginal print is 1600 px wide, within the
        // tolerance (1620) and nearer the frame than the indent, so only the line ends stop it: no other line ends
        // within 0.03 in of 1900.
        let lines = Self.indentedLines.enumerated().map { k, line in
            k == 10 ? Rect2I(minX: 300, minY: line.minY, maxX: 1900, maxY: line.maxY) : line
        }
        let detection = Self.page(lines: lines, textBlock: Self.indent)
        #expect(detection.contentBoxWithoutMarginalia?.width == 1600)
        let plan = Self.harmonize(detection)
        #expect(plan.placementColumns == nil)
        #expect(plan.tier == .standaloneFloating)
    }

    @Test("N1: a full page whose text block is the body is placed as before")
    func fullPageIsUnchanged() throws {
        let lines = (0..<34).map { k in Rect2I(x: 300, y: 300 + 70 * k, width: 1500, height: 30) }
        let plan = Self.harmonize(Self.page(lines: lines, textBlock: Rect2I(x: 300, y: 300, width: 1500, height: 2340), marginal: [Self.folio]))
        #expect(plan.placementColumns == nil)
        #expect(plan.tier == .fullBody)
        #expect(Self.canvasX(plan, 300) == 150)
    }

    // MARK: - N4

    /// A title page: five wide lines whose ends all differ (the text block is the leftmost start and the rightmost end),
    /// and a short line further left ("MORALI", too short to be wide). `shared` makes three lines share both ends.
    static func titlePage(shared: Bool = false) -> Detection {
        let ends: [(Int, Int)] = shared
            ? [(330, 1770), (330, 1770), (330, 1770), (420, 1650), (390, 1740)]
            : [(330, 1770), (360, 1700), (345, 1755), (420, 1650), (390, 1740)]
        let lines = ends.enumerated().map { k, e in Rect2I(minX: e.0, minY: 600 + 200 * k, maxX: e.1, maxY: 640 + 200 * k) }
        let short = Rect2I(x: 120, y: 400, width: 320, height: 40)
        return page(lines: lines, textBlock: Rect2I(minX: 330, minY: 0, maxX: 1770, maxY: 1), extra: [short])
    }

    @Test("N4: a title page laid on the book's page whose text block has no column edges is centred by its box")
    func titlePageIsCentredByItsBox() throws {
        let plan = Self.harmonize(Self.titlePage(), outlier: true)
        let box = try #require(plan.sourceContentBox)
        #expect(box.width == 1650)
        #expect(plan.canvasSize == Size2I(width: 1800, height: 2550), "R7's fits test keeps the block: the book's page")
        #expect(plan.destinationOrigin.x == 75, "box at \(plan.destinationOrigin.x), white \(plan.destinationOrigin.x)/\(1800 - plan.destinationOrigin.x - box.width)")
        #expect(plan.placementColumns == box)
    }

    @Test("N4: a title page whose block edges are each shared by three lines keeps its block")
    func titlePageWithColumnEdgesKeepsTheBlock() throws {
        let plan = Self.harmonize(Self.titlePage(shared: true), outlier: true)
        #expect(plan.placementColumns == nil)
        // The block centred (1440 px at 180) puts the box at -30: the fit keeps it 15 px in.
        #expect(plan.destinationOrigin.x == 15)
    }

    /// A short page of text without a header (four wide lines; two start 0.25 in in, a paragraph indent, so the left
    /// edge is the end of only two lines) and a side note 0.8 in out on the left.
    static func shortPageWithNote() -> Detection {
        let ends: [(Int, Int)] = [(375, 1800), (300, 1800), (375, 1800), (300, 1200)]
        let lines = ends.enumerated().map { k, e in Rect2I(minX: e.0, minY: 1000 + 70 * k, maxX: e.1, maxY: 1030 + 70 * k) }
        let note = Rect2I(x: 60, y: 1070, width: 100, height: 30)
        return page(lines: lines, textBlock: Rect2I(minX: 300, minY: 0, maxX: 1800, maxY: 1), marginal: [note])
    }

    @Test("N4 is for title pages: a short page of text with a side note keeps its text block, and the fit's shift is listed (finding 2.1)")
    func shortPageWithANoteKeepsItsBlock() throws {
        let detection = Self.shortPageWithNote()
        #expect(!MarginHarmonizer.hasColumnEdges(detection, scale: 0.5), "an edge of two lines: N4's test alone would take it")
        let plan = Self.harmonize(detection)
        #expect(plan.tier == .standaloneFloating)
        #expect(plan.placementColumns == nil)
        // The block centred at 150 puts the note at -90: the fit moves it 105 px in, 15 px from the edge.
        #expect(Self.canvasX(plan, 300) == 255, "text block at \(Self.canvasX(plan, 300))")
        #expect(plan.marginalFitShiftPixels == 105)
    }

    // MARK: - N2

    /// Eight full pages with running headers whose heads stray by `jitter` px (0, 0, -j, j, j, -j, 0, 0), and a header
    /// page 400 px below the head, shorter than the frame.
    static func jitterBook(_ jitter: Int) -> MarginHarmonizer.BookLayoutModel {
        let offsets = [0, 0, -jitter, jitter, jitter, -jitter, 0, 0]
        let full = offsets.enumerated().map { k, dy in input(k, fullPage(dy), header: true) }
        let sunk = Rect2I(x: 300, y: 700, width: 1500, height: 1500)
        let header = Detection(
            contentBox: sunk, mainBodyBox: sunk, retainedClusters: [.init(exactBounds: sunk, foregroundPixels: sunk.area / 5)],
            rejectedClusters: [], textBlockBox: sunk, confidence: 0.95)
        return MarginHarmonizer().harmonizeBook(pages: full + [input(8, header, header: true)])
    }

    @Test("N2: heads that stray by 0.30 in (under the old tolerance, over 0.20 in) turn rule V off; 0.14 in keeps it")
    func ruleVGate() throws {
        let camera = Self.jitterBook(90)
        #expect(camera.placementSnapPixels == nil)
        #expect(camera.pagePlans[8].destinationOrigin.y == 75, "the header page hangs from the top")
        #expect(camera.pagePlans[8].runningHeaderRefused == nil)

        let flatbed = Self.jitterBook(42)
        #expect(flatbed.placementSnapPixels == 42)
        #expect(flatbed.pagePlans[8].runningHeaderRefused == true)
    }
}

/// Rule N3: in a book where rule V applies, registration by the first body baseline keeps the harmonizer's position
/// when the registered origin disagrees with the page's drop on its scan by more than the snap.
@Suite("N3: registration under rule V")
struct RegistrationUnderRuleVTests {
    static let canvas = Size2I(width: 1000, height: 1400)
    static let frame = Rect2I(x: 100, y: 150, width: 800, height: 1100)
    /// Where the full pages' boxes start on the scans.
    static let source = Rect2I(x: 100, y: 200, width: 800, height: 1100)

    static func plan(_ index: Int, top: Int, height: Int = 1100) -> MarginHarmonizer.PageLayoutPlan {
        let box = Rect2I(x: 100, y: top, width: 800, height: height)
        return MarginHarmonizer.PageLayoutPlan(
            pageIndex: index, side: index % 2 == 0 ? .recto : .verso, tier: .fullBody, wasOutlierTrimmed: false,
            sourceContentBox: box, retainedClusterBoxes: [box], rejectedClusterBoxes: [],
            destinationOrigin: Point2I(x: 100, y: 150), canvasSize: canvas)
    }

    static func body(_ plan: MarginHarmonizer.PageLayoutPlan, offset: Int) -> PageTopAnchor {
        let top = plan.sourceContentBox!.minY
        return PageTopAnchor(
            kind: .bodyBaseline, anchorY: top + offset, firstBodyLineTopY: top + offset - 20, firstBodyBaselineY: top + offset,
            confidence: 0.9, flags: [])
    }

    /// Six pages whose first baseline is 26 to 33 px below the box top, and two pages whose first baseline is 10 px
    /// below it (an ornament above the first line): page 6 starts at the head of the scan's frame, page 7 20 px below
    /// it. The body line is the median offset of all eight, 29 px below the frame top (179); without page 6, when rule N3
    /// refuses it, 30 px (180).
    static func inputs(_ extra: [(top: Int, height: Int)] = [(200, 1100), (220, 1100)]) -> [VerticalRegistration.PageInput] {
        let offsets = [28, 33, 30, 26, 31, 30]
        var pages = offsets.enumerated().map { i, off -> VerticalRegistration.PageInput in
            let p = plan(i, top: 200 + i)
            return .init(plan: p, anchor: body(p, offset: off))
        }
        for (k, e) in extra.enumerated() {
            let p = plan(6 + k, top: e.top, height: e.height)
            pages.append(.init(plan: p, anchor: body(p, offset: 10)))
        }
        return pages
    }

    @Test("A page registered 19 px below its drop on the scan stays where the harmonizer put it; one that agrees moves")
    func disagreementKeepsTheHarmonizersPlace() throws {
        let result = VerticalRegistration().register(
            pages: Self.inputs(), versoFrame: Self.frame, rectoFrame: Self.frame, bodyLinePitch: 40,
            placementSnapPixels: 15, versoSourceFrame: Self.source, rectoSourceFrame: Self.source)
        // Page 6: registered at 169 (170 on the line taken without it), its scan drop puts it at 150: 19 px > snap.
        #expect(result.plans[6].destinationOrigin.y == 150)
        #expect(result.records[6].method == .preserved)
        #expect(result.records[6].flags.contains("registration:disagreesWithScan"))
        #expect(result.records[6].shiftPixels == 0)
        // The refused page does not feed the body line: 30 px below the frame top, not 29.
        #expect(result.summary.bodyLineY == 180)
        // Page 7: registered at 170, its scan drop is 20 px: it agrees.
        #expect(result.plans[7].destinationOrigin.y == 170)
        #expect(result.records[7].method == .bodyBaseline)
        // The typical pages register on the line.
        for i in 0..<6 {
            #expect(result.records[i].method == .bodyBaseline, "page \(i)")
            #expect(result.records[i].anchorCanvasY == 180, "page \(i)")
        }
    }

    @Test("The origin compared with the scan is the anchor's, before the clamp to the canvas")
    func theAnchorsOriginBeforeTheClamp() throws {
        // Boxes 1300 px tall on a canvas 1400 px tall: registration clamps their origin at 100. Page 6 starts 20 px
        // above the scan's frame (scan drop 130): its anchor asks for 169 (39 px off, more than the snap of 35), though
        // the clamp stops at 100 (30 px off). Page 7 starts 39 px below it (scan drop 189): the anchor's 169 agrees.
        let result = VerticalRegistration().register(
            pages: Self.inputs([(180, 1300), (239, 1300)]), versoFrame: Self.frame, rectoFrame: Self.frame, bodyLinePitch: 40,
            placementSnapPixels: 35, versoSourceFrame: Self.source, rectoSourceFrame: Self.source)
        #expect(result.plans[6].destinationOrigin.y == 150)
        #expect(result.records[6].flags == ["registration:disagreesWithScan"])
        #expect(result.plans[7].destinationOrigin.y == 100)
        #expect(result.records[7].method == .bodyBaseline)
        #expect(result.records[7].flags == ["registration:clamped"])
    }

    @Test("With the fit's clearance the clamp stops 30 px short of the foot; the anchor's origin decides as before (finding 3.3)")
    func theClampWithTheClearance() throws {
        let result = VerticalRegistration().register(
            pages: Self.inputs([(180, 1300), (239, 1300)]), versoFrame: Self.frame, rectoFrame: Self.frame, bodyLinePitch: 40,
            edgeClearancePixels: 30, placementSnapPixels: 35, versoSourceFrame: Self.source, rectoSourceFrame: Self.source)
        #expect(result.plans[6].destinationOrigin.y == 150)
        #expect(result.records[6].flags == ["registration:disagreesWithScan"])
        #expect(result.plans[7].destinationOrigin.y == 1400 - 30 - 1300)
        #expect(result.records[7].flags == ["registration:clamped"])
    }

    @Test("A full page hung from the top whose scan's head strays beyond the snap is registered by its small correction, not flagged (finding 2.4)")
    func strayHeadIsRegistered() throws {
        // Page 6 starts 40 px below the scan's frame (beyond the snap of 15), its first baseline 26 px below its top:
        // the anchor asks for 154 (the body line is 30 px below the frame top), 4 px from where the harmonizer hung it.
        var pages = Self.inputs([])
        let p = Self.plan(6, top: 240)
        pages.append(.init(plan: p, anchor: Self.body(p, offset: 26)))
        let result = VerticalRegistration().register(
            pages: pages, versoFrame: Self.frame, rectoFrame: Self.frame, bodyLinePitch: 40,
            placementSnapPixels: 15, versoSourceFrame: Self.source, rectoSourceFrame: Self.source)
        #expect(result.records[6].method == .bodyBaseline)
        #expect(result.records[6].flags.isEmpty, "\(result.records[6].flags)")
        #expect(result.plans[6].destinationOrigin.y == 154)
    }

    /// A headerless book of four full pages on a tall frame (vasquez.1614 in run fix-s6a): pages 0 and 1 have their first
    /// baseline 108 and 112 px below the box top and start 77 and 55 px below the scan's frame; pages 2 and 3 have a
    /// mis-measured first line (308 and 461 px down) and start at the scan's frame. All four hang from the frame top.
    static func refusedPagesBook(order: [Int] = [0, 1, 2, 3]) -> [VerticalRegistration.PageInput] {
        let tops = [277, 255, 200, 200], offsets = [108, 112, 308, 461]
        return order.map { k in
            let box = Rect2I(x: 100, y: tops[k], width: 800, height: 1100)
            let p = MarginHarmonizer.PageLayoutPlan(
                pageIndex: k, side: k % 2 == 0 ? .recto : .verso, tier: .fullBody, wasOutlierTrimmed: false,
                sourceContentBox: box, retainedClusterBoxes: [box], rejectedClusterBoxes: [],
                destinationOrigin: Point2I(x: 100, y: 150), canvasSize: Size2I(width: 1000, height: 7000))
            return .init(plan: p, anchor: body(p, offset: offsets[k]))
        }
    }

    static func registerRefusedPagesBook(order: [Int] = [0, 1, 2, 3]) -> VerticalRegistration.Result {
        let tall = Rect2I(x: 100, y: 150, width: 800, height: 5800)
        return VerticalRegistration().register(
            pages: refusedPagesBook(order: order), versoFrame: tall, rectoFrame: tall, bodyLinePitch: 265,
            placementSnapPixels: 77, versoSourceFrame: Self.source, rectoSourceFrame: Self.source)
    }

    @Test("Pages that rule N3 refuses do not feed the body line of a headerless book: the good pages stay put")
    func refusedPagesDoNotFeedTheBodyLine() throws {
        // With all four the median offset is 210 (line 360), which would move pages 0 and 1 down 102 and 98 px: within
        // the snap of their scans' drops (227 and 205), so N3 would let them through. Pages 2 and 3 are refused, and the
        // line taken without them is 110 px below the frame top (260): pages 0 and 1 move 2 px.
        let result = Self.registerRefusedPagesBook()
        #expect(result.summary.bodyLineY == 260)
        #expect(result.summary.headerLineY == nil)
        #expect(result.records[0].method == .bodyBaseline && result.records[0].shiftPixels == 2)
        #expect(result.records[1].method == .bodyBaseline && result.records[1].shiftPixels == -2)
        #expect(result.plans[0].destinationOrigin.y == 152 && result.plans[1].destinationOrigin.y == 148)
        #expect(result.records[0].anchorCanvasY == 260 && result.records[1].anchorCanvasY == 260)
        // Pages 2 and 3, tested again on the new line (origins -48 and -201 against the drop 150), stay refused.
        for i in 2...3 {
            #expect(result.records[i].method == .preserved, "page \(i)")
            #expect(result.records[i].flags == ["registration:disagreesWithScan"], "page \(i)")
            #expect(result.plans[i].destinationOrigin.y == 150, "page \(i)")
        }
        #expect(result.summary.bodyPageCount == 2)
        #expect(result.summary.preservedPageCount == 2)
        #expect(result.summary.maxShiftPixels == 2)
    }

    @Test("The body line taken without the refused pages does not depend on the order of the pages")
    func refusedPagesInAnyOrder() throws {
        let reference = Self.registerRefusedPagesBook()
        for order in [[3, 2, 1, 0], [2, 0, 3, 1], [1, 3, 0, 2]] {
            let result = Self.registerRefusedPagesBook(order: order)
            #expect(result.summary == reference.summary, "order \(order)")
            for (position, k) in order.enumerated() {
                #expect(result.records[position] == reference.records[k], "order \(order), page \(k)")
                #expect(result.plans[position].destinationOrigin == reference.plans[k].destinationOrigin, "order \(order), page \(k)")
            }
        }
    }

    @Test("Without rule V (no snap) registration moves the page as before")
    func withoutRuleVTheOldRegistration() throws {
        let result = VerticalRegistration().register(
            pages: Self.inputs(), versoFrame: Self.frame, rectoFrame: Self.frame, bodyLinePitch: 40,
            placementSnapPixels: nil, versoSourceFrame: Self.source, rectoSourceFrame: Self.source)
        #expect(result.plans[6].destinationOrigin.y == 169)
        #expect(result.records[6].method == .bodyBaseline)
        #expect(!result.records[6].flags.contains("registration:disagreesWithScan"))
    }
}

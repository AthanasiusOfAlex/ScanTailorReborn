import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorCLI

/// Ruling R8: in a work with marginalia the centring follows the main text; where notes stand on one side only, the
/// white space where they would stand on the other is kept.
///
/// The book is built by hand at 300 dpi with the default margins (0.25 in = 75 px top and bottom, 0.5 in = 150 px left
/// and right): scans 2100 × 3000 px whose text block is 1500 × 2400 px at (300, 300), so without marginalia the canvas
/// is 1800 × 2550 px with the frame at (150, 75).
@Suite("R8: the text block is centred; marginal print hangs into the margins")
struct TextBlockPlacementTests {
    typealias Detection = ContentBoxDetector.DetectionResult
    static let dpi = 300
    static let scan = Size2I(width: 2100, height: 3000)
    static let block = Rect2I(x: 300, y: 300, width: 1500, height: 2400)
    /// 0.05 in at 300 dpi.
    static let clear = 15

    /// A page whose text block is `block`; `marginal` clusters are retained and listed as marginal print, `extra`
    /// are retained and not listed.
    static func detection(block: Rect2I = block, marginal: [Rect2I] = [], extra: [Rect2I] = [], hanging: [Rect2I] = []) -> Detection {
        let boxes = [block] + marginal + extra
        let box = boxes.dropFirst().reduce(boxes[0]) { $0.union($1) }
        return Detection(
            contentBox: box, mainBodyBox: block,
            retainedClusters: boxes.map { .init(exactBounds: $0, foregroundPixels: max(1, $0.area / 5)) },
            rejectedClusters: [], hangingMarks: hanging, textBlockBox: block, marginaliaBoxes: marginal, confidence: 0.95)
    }

    static func input(_ index: Int, _ detection: Detection, header: Bool = false) -> MarginHarmonizer.PageInput {
        MarginHarmonizer.PageInput(
            pageIndex: index, side: index.isMultiple(of: 2) ? .recto : .verso, pageSize: scan, dpi: dpi,
            detection: detection, hasRunningHeader: header)
    }

    /// Where the page puts the left edge of its text block on the canvas.
    static func blockLeft(_ plan: MarginHarmonizer.PageLayoutPlan) -> Int {
        let box = plan.sourceContentBox!, block = plan.textBlockBox!
        return plan.destinationOrigin.x + block.minX - box.minX
    }

    /// A side note 0.45 in wide and 0.25 in tall, 0.07 in from the block, level with its rows.
    static let rightNote = Rect2I(x: block.maxX + 21, y: 1200, width: 135, height: 75)
    static let leftNote = Rect2I(x: block.minX - 21 - 135, y: 1500, width: 135, height: 75)
    /// The zone the notes teach on both sides (as learned by the model on such pages).
    static let zone = ContentBoxDetector.MarginaliaZone(fromInches: 0.04, toInches: 0.55, pageCount: 4)

    // MARK: - (a) Side notes inside a learned zone

    @Test("Six full pages, two with a side note on one side: every text block has the same left edge and is centred; the margins hold the zone")
    func sideNotesKeepTheTextCentred() throws {
        let pages = (0..<6).map { k -> MarginHarmonizer.PageInput in
            switch k {
            case 1: return Self.input(k, Self.detection(marginal: [Self.rightNote]))
            case 2: return Self.input(k, Self.detection(marginal: [Self.leftNote]))
            default: return Self.input(k, Self.detection())
            }
        }
        let model = ContentBoxDetector.MarginaliaModel(left: Self.zone, right: Self.zone)
        let book = MarginHarmonizer().harmonizeBook(pages: pages, marginaliaModel: model)
        // Each side margin: max(0.5 in, 0.55 in + 0.25 in) = 0.80 in = 240 px.
        let side = 240
        #expect(book.canvasSize == Size2I(width: 1500 + 2 * side, height: 2400 + 2 * 75))
        #expect(book.rectoCanonicalFrame == Rect2I(x: side, y: 75, width: 1500, height: 2400))
        #expect(book.versoCanonicalFrame == book.rectoCanonicalFrame)
        for plan in book.pagePlans {
            #expect(plan.tier == .fullBody, "page \(plan.pageIndex)")
            #expect(Self.blockLeft(plan) == side, "page \(plan.pageIndex): block at \(Self.blockLeft(plan))")
            #expect(plan.marginalFitShiftPixels == nil)
            let box = try #require(plan.sourceContentBox)
            #expect(plan.destinationOrigin.x >= 0 && plan.destinationOrigin.x + box.width <= plan.canvasSize.width)
            #expect(plan.canvasSize == book.canvasSize)
        }
        // The note on the left hangs into the left margin.
        #expect(book.pagePlans[2].destinationOrigin.x == side - (Self.block.minX - Self.leftNote.minX))
    }

    @Test("Without a model the side margins are the configured ones; a configured margin wider than the zone wins")
    func marginsWithoutAndBeyondTheZone() {
        let pages = (0..<6).map { Self.input($0, Self.detection(marginal: $0 == 1 ? [Self.rightNote] : [])) }
        let plain = MarginHarmonizer().harmonizeBook(pages: pages)
        #expect(plain.canvasSize.width == 1500 + 2 * 150)
        // The note reaches 0.52 in past the block, past the 0.5 in margin: that page moves 21 px left, the others not.
        #expect(plain.pagePlans.filter { $0.pageIndex != 1 }.allSatisfy { Self.blockLeft($0) == 150 })
        #expect(plain.pagePlans[1].marginalFitShiftPixels == -21)
        #expect(Self.blockLeft(plain.pagePlans[1]) == 129)

        let wide = MarginHarmonizer(configuration: .init(canonicalHorizontalMarginAt600DPI: 600))
            .harmonizeBook(pages: pages, marginaliaModel: .init(right: Self.zone))
        // 1 in configured against 0.80 in for the zone: 1 in = 300 px a side.
        #expect(wide.canvasSize.width == 1500 + 2 * 300)
        #expect(wide.pagePlans.allSatisfy { Self.blockLeft($0) == 300 })
    }

    @Test("With an explicit page size the canvas stays as given and the text block is still centred")
    func explicitPageSizeKeepsItsCanvas() {
        let pages = (0..<6).map { Self.input($0, Self.detection(marginal: $0 == 1 ? [Self.rightNote] : [])) }
        let book = MarginHarmonizer(configuration: .init(targetPageSize: PhysicalSizeSpec.parse("6.5x9in")))
            .harmonizeBook(pages: pages, marginaliaModel: .init(right: Self.zone))
        #expect(book.canvasSize == Size2I(width: 1950, height: 2700))
        #expect(book.pagePlans.allSatisfy { Self.blockLeft($0) == (1950 - 1500) / 2 })
    }

    // MARK: - (b) A far speck

    @Test("A speck beyond the side margin moves the text only by its overflow plus the clearance, and the shift is recorded")
    func farSpeckMovesTheTextOnlyByTheOverflow() throws {
        // 0.67 in right of the block: past the 0.5 in margin by 0.17 in.
        let speck = Rect2I(x: Self.block.maxX + 200, y: 1000, width: 15, height: 20)
        let pages = (0..<6).map { Self.input($0, Self.detection(marginal: $0 == 3 ? [speck] : [])) }
        let book = MarginHarmonizer().harmonizeBook(pages: pages)
        #expect(book.canvasSize.width == 1800)
        let plan = book.pagePlans[3]
        let box = try #require(plan.sourceContentBox)
        // Centred, the box would end at 150 + 1715 = 1865: 65 px past the canvas, plus 15 px of clearance.
        #expect(Self.blockLeft(plan) == 150 - 80)
        #expect(plan.marginalFitShiftPixels == -80)
        #expect(plan.destinationOrigin.x + box.width == 1800 - Self.clear)
        #expect(plan.tier == .fullBody)
        #expect(plan.ownCanvasReason == nil)
        // The other pages do not move.
        for k in [0, 1, 2, 4, 5] {
            #expect(Self.blockLeft(book.pagePlans[k]) == 150)
            #expect(book.pagePlans[k].marginalFitShiftPixels == nil)
        }
    }

    @Test("The fit keeps a mark hanging at a line end beyond a side note on the canvas")
    func fitKeepsHangingMarks() throws {
        // 0.5 in margins; a note ending 0.47 in past the block; a mark 0.1 in past the note.
        let note = Rect2I(x: Self.block.maxX + 21, y: 1200, width: 120, height: 60)
        let mark = Rect2I(x: note.maxX + 20, y: 1210, width: 10, height: 20)
        let pages = (0..<6).map { Self.input($0, Self.detection(marginal: $0 == 3 ? [note] : [], hanging: $0 == 3 ? [mark] : [])) }
        let plan = MarginHarmonizer().harmonizeBook(pages: pages).pagePlans[3]
        let box = try #require(plan.sourceContentBox)
        let markRight = plan.destinationOrigin.x + mark.maxX - box.minX
        #expect(markRight == 1800 - Self.clear, "mark ends at \(markRight)")
        #expect(plan.marginalFitShiftPixels == -36)
    }

    @Test("A box wider than the canvas less the clearance but not than the canvas is centred on it")
    func boxAlmostAsWideAsTheCanvasIsCentred() throws {
        // A speck at each side, 0.5 in out: the box is 1800 - 6 px wide on a canvas of 1800.
        let left = Rect2I(x: Self.block.minX - 147, y: 1000, width: 10, height: 20)
        let right = Rect2I(x: Self.block.maxX + 137, y: 1000, width: 10, height: 20)
        let pages = (0..<6).map { Self.input($0, Self.detection(marginal: $0 == 3 ? [left, right] : [])) }
        let plan = MarginHarmonizer().harmonizeBook(pages: pages).pagePlans[3]
        let box = try #require(plan.sourceContentBox)
        #expect(box.width == 1794)
        #expect(plan.destinationOrigin.x == 3)
    }

    // MARK: - (c) A contents page

    @Test("A contents page (a narrow block of titles and a column of page numbers about as wide as the frame) is placed as before")
    func contentsPageIsPlacedAsBefore() throws {
        // Titles over 70 % of the block, the numbers at its right edge, the whole box the frame's width.
        let titles = Rect2I(x: 300, y: 300, width: 1050, height: 1800)
        let numbers = Rect2I(x: 1740, y: 300, width: 60, height: 1800)
        let pages = (0..<6).map { Self.input($0, Self.detection()) } + [Self.input(6, Self.detection(block: titles, marginal: [numbers]))]
        let plan = MarginHarmonizer().harmonizeBook(pages: pages).pagePlans[6]
        // As before R8: the whole box centred in the frame, at the frame top.
        #expect(plan.destinationOrigin == Point2I(x: 150, y: 75))
        #expect(plan.marginalFitShiftPixels == nil)
    }

    // MARK: - (d) A book without marginalia

    /// Pages of every tier, the text block of each its whole box (no marginal print), and a blank page.
    static func plainBook() -> [MarginHarmonizer.PageInput] {
        func page(_ k: Int, _ box: Rect2I?, header: Bool = false) -> MarginHarmonizer.PageInput {
            guard let box else {
                return input(k, Detection(contentBox: nil, mainBodyBox: nil, retainedClusters: [], rejectedClusters: [], confidence: 0))
            }
            return input(k, detection(block: box), header: header)
        }
        let body = (0..<6).map { k in
            page(k, Rect2I(x: k.isMultiple(of: 2) ? 350 : 250, y: 300, width: k == 4 ? 1480 : 1500, height: 2400), header: true)
        }
        return body + [
            page(6, Rect2I(x: 350, y: 300, width: 1500, height: 1200), header: true),   // a chapter ending with a header
            page(7, Rect2I(x: 250, y: 1100, width: 1500, height: 1600)),                // a chapter opening
            page(8, Rect2I(x: 800, y: 800, width: 600, height: 300)),                   // a title, centred
            page(9, Rect2I(x: 1250, y: 500, width: 400, height: 200)),                  // a dedication to the right
            page(10, Rect2I(x: 600, y: 600, width: 1000, height: 2000)),                // a poem, narrower
            page(11, nil),                                                              // blank
            page(12, Rect2I(x: 150, y: 300, width: 1900, height: 2400)),                // wider than the frame
        ]
    }

    @Test("A book without marginal print gets the plans it got before R8 (rule V adds only the anchor edges of tier 3 pages)")
    func plainBookIsUnchanged() {
        let book = MarginHarmonizer().harmonizeBook(pages: Self.plainBook())
        #expect(book.canvasSize == Size2I(width: 1800, height: 2550))
        #expect(book.rectoCanonicalFrame == Rect2I(x: 150, y: 75, width: 1500, height: 2400))
        let got = book.pagePlans.map { "\($0.tier.rawValue) \($0.destinationOrigin.x),\($0.destinationOrigin.y) \($0.canvasSize.width)x\($0.canvasSize.height) \($0.verticalAnchorEdge?.rawValue ?? "-")" }
        let expected = [
            "fullBody 150,75 1800x2550 -",
            "fullBody 150,75 1800x2550 -",
            "fullBody 150,75 1800x2550 -",
            "fullBody 150,75 1800x2550 -",
            "fullBody 160,75 1800x2550 -",
            "fullBody 150,75 1800x2550 -",
            "edgeAnchoredPartial 150,75 1800x2550 top",
            "edgeAnchoredPartial 150,875 1800x2550 bottom",
            "standaloneFloating 600,575 1800x2550 natural",
            "standaloneFloating 1150,275 1800x2550 natural",
            "standaloneFloating 400,375 1800x2550 natural",
            "standaloneFloating 150,75 1800x2550 -",
            "standaloneFloating 150,75 2200x2550 top",
        ]
        #expect(got == expected, "\(got)")
        #expect(book.pagePlans.allSatisfy { $0.marginalFitShiftPixels == nil })
    }

    // MARK: - (e) The render

    @Test("The render puts the block's columns at the frame's left edge when a note hangs left")
    func renderPutsTheBlockAtTheFrame() throws {
        let pages = (0..<6).map { Self.input($0, Self.detection(marginal: $0 == 2 ? [Self.leftNote] : [])) }
        let book = MarginHarmonizer().harmonizeBook(pages: pages, marginaliaModel: .init(left: Self.zone))
        let plan = book.pagePlans[2]
        let frame = book.rectoCanonicalFrame
        #expect(frame.minX == 240)

        var source = BinaryBitmap(width: Self.scan.width, height: Self.scan.height, initialBlack: false)
        for y in Self.block.minY..<Self.block.maxY {
            source.setPixel(x: Self.block.minX, y: y, isBlack: true)
            source.setPixel(x: Self.block.maxX - 1, y: y, isBlack: true)
        }
        for y in Self.leftNote.minY..<Self.leftNote.maxY { source.setPixel(x: Self.leftNote.minX, y: y, isBlack: true) }
        let page = MarginHarmonizer().renderPage(from: source, plan: plan)
        func columnInk(_ x: Int) -> Int { page.cropped(to: Rect2I(x: x, y: 0, width: 1, height: page.height)).countBlackPixels() }
        #expect(columnInk(frame.minX) == Self.block.height)
        #expect(columnInk(frame.maxX - 1) == Self.block.height)
        #expect(columnInk(frame.minX - (Self.block.minX - Self.leftNote.minX)) == Self.leftNote.height)
    }

    // MARK: - (g) The review

    @Test("Side notes inside the book's zone do not make a page wide; typical width is the text block's")
    func reviewMeasuresTheTextBlock() {
        // Liguori-like: a note above the block's first row (not listed as marginal print), 0.75 in past the block,
        // in a book whose zone ends 0.58 in out (0.58 + 0.25 in is the reach).
        let wide = Rect2I(x: 600, y: 600, width: 3450, height: 4800)
        let text = Rect2I(x: 600, y: 900, width: 3000, height: 4500)
        let note = Rect2I(x: 3780, y: 600, width: 270, height: 150)
        var m = PageReviewLossTests.book {
            $0[2] = PageReviewLossTests.page(2, retained: [text, note], box: wide)
            $0[2].layoutPlan.textBlockBox = text
        }
        m.marginaliaModel = .init(right: .init(fromInches: 0.03, toInches: 0.58, pageCount: 8))
        #expect(PageReviewLossTests.third(m) == nil, "\(PageReviewLossTests.text(PageReviewLossTests.third(m)))")
    }

    @Test("A box widened beyond its text block by junk, farther than side notes stand, is listed as wide")
    func reviewCatchesJunkBesideTheText() throws {
        // A blot 0.75 in right of the block in a book without zones (the reach is 0.25 in).
        let wide = Rect2I(x: 600, y: 600, width: 3450, height: 4800)
        let text = Rect2I(x: 600, y: 600, width: 3000, height: 4800)
        let blot = Rect2I(x: 3900, y: 2000, width: 150, height: 150)
        let m = PageReviewLossTests.book {
            $0[2] = PageReviewLossTests.page(2, retained: [text, blot], box: wide)
            $0[2].layoutPlan.textBlockBox = text
        }
        let f = try #require(PageReviewLossTests.third(m))
        #expect(f.lossKinds.isEmpty)
        #expect(f.reasons == ["box 5.75 in wide, its text block 5.00 in: a piece stands 0.75 in beyond the text block at the right, farther than side notes stand"],
                "\(PageReviewLossTests.text(f))")
    }

    @Test("A page whose text marginal print moved by 0.1 in or more is listed, with no loss kind")
    func reviewListsTheFitShift() throws {
        let m = PageReviewLossTests.book {
            $0[2].layoutPlan.textBlockBox = PageReviewLossTests.box
            $0[2].layoutPlan.marginalFitShiftPixels = -144
            $0[3].layoutPlan.textBlockBox = PageReviewLossTests.box
            $0[3].layoutPlan.marginalFitShiftPixels = 59
        }
        let f = try #require(PageReviewLossTests.third(m))
        #expect(f.lossKinds.isEmpty)
        #expect(f.reasons == ["marginal print outside the side margin moved the text 0.24 in to the left"], "\(PageReviewLossTests.text(f))")
        #expect(PageReviewLossTests.findings(m).count == 1)
    }

    @Test("The new plan field round-trips and plans written before it decode")
    func fitShiftDecodes() throws {
        var plan = MarginHarmonizer.PageLayoutPlan(
            pageIndex: 0, side: .recto, tier: .fullBody, wasOutlierTrimmed: false, sourceContentBox: Self.block,
            retainedClusterBoxes: [], rejectedClusterBoxes: [], destinationOrigin: Point2I(x: 1, y: 2),
            canvasSize: Size2I(width: 10, height: 20))
        plan.marginalFitShiftPixels = -80
        let data = try JSONEncoder().encode(plan)
        #expect(try JSONDecoder().decode(MarginHarmonizer.PageLayoutPlan.self, from: data) == plan)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["marginalFitShiftPixels"] = nil
        let old = try JSONDecoder().decode(MarginHarmonizer.PageLayoutPlan.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.marginalFitShiftPixels == nil)
    }
}

import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorCLI

/// Junk kept as marginal print is drawn where it stands, but only what looks like type moves the text at the fit.
///
/// The book is built by hand at 600 dpi: scans of 7 x 10 in with a text block of 5 x 8 in at (1 in, 1 in) and type
/// 40 px tall, on a canvas of 3600 x 5100 px (margins 0.5 in at the sides, 0.25 in at head and foot). A mark that
/// claims room and ends 0.6 in out of the block moves the text by 0.1 in and the clearance: 90 px.
@Suite("Only marks that look like type claim room at the fit")
struct MarginRoomTests {
    typealias Detection = ContentBoxDetector.DetectionResult
    typealias Cluster = ContentBoxDetector.Cluster
    static let block = Rect2I(x: 600, y: 600, width: 3000, height: 4800)

    /// A cluster `width` x `height` px whose far end lies `out` px right (or left) of the block.
    static func mark(
        out: Int = 360, y: Int = 2000, width: Int, height: Int, pieces: Int = 1, pieceHeight: Int? = nil, fill: Double = 0.4,
        left: Bool = false, recorded: Bool = true, chain: Bool? = nil
    ) -> Cluster {
        let x = left ? block.minX - out : block.maxX + out - width
        let ink = max(1, Int(fill * Double(width * height)))
        return Cluster(
            exactBounds: Rect2I(x: x, y: y, width: width, height: height), foregroundPixels: ink,
            largestComponentPixels: ink / max(1, pieces), pieceCount: recorded ? pieces : nil,
            pieceHeight: recorded ? pieceHeight ?? height : nil, pieceWidth: recorded ? max(1, width / pieces) : nil, ruleChain: chain)
    }

    static let speck = mark(width: 30, height: 27)
    static let word = mark(width: 120, height: 40, pieces: 4, pieceHeight: 30)
    static let figure = mark(width: 34, height: 56)

    static func page(_ marks: [Cluster] = [], bodyPieces: Int = 4000) -> Detection {
        let body = Cluster(
            exactBounds: block, foregroundPixels: 3_000_000, largestComponentPixels: 900, pieceCount: bodyPieces, pieceHeight: 40, pieceWidth: 24)
        let all = [body] + marks
        return Detection(
            contentBox: all.dropFirst().reduce(block) { $0.union($1.exactBounds) }, mainBodyBox: block, retainedClusters: all,
            rejectedClusters: [], textBlockBox: block, marginaliaBoxes: marks.map(\.exactBounds), confidence: 0.95)
    }

    /// The layout of a book of six pages whose third carries `marks`.
    static func book(
        _ marks: [Cluster], bodyPieces: Int = 4000, zones: ContentBoxDetector.MarginaliaModel? = nil, pageSize: String? = nil
    ) -> MarginHarmonizer.BookLayoutModel {
        let pages = (0..<6).map { k in
            MarginHarmonizer.PageInput(
                pageIndex: k, side: .single, pageSize: Size2I(width: 4200, height: 6000), dpi: 600,
                detection: page(k == 2 ? marks : [], bodyPieces: bodyPieces))
        }
        return MarginHarmonizer(configuration: .init(targetPageSize: pageSize.flatMap { PhysicalSizeSpec.parse($0) }))
            .harmonizeBook(pages: pages, marginaliaModel: zones)
    }

    static func plan(_ marks: [Cluster], bodyPieces: Int = 4000) -> MarginHarmonizer.PageLayoutPlan {
        book(marks, bodyPieces: bodyPieces).pagePlans[2]
    }

    /// Where the text block's left edge lands on the canvas (300 px when nothing moves it).
    static func textX(_ plan: MarginHarmonizer.PageLayoutPlan) -> Int {
        plan.destinationOrigin.x + block.minX - plan.sourceContentBox!.minX
    }

    // MARK: - What claims no room

    @Test("A speck, two chips that share an end, and a fringe of little ink do not move the text", arguments: [
        [speck],
        [speck, mark(y: 2600, width: 40, height: 44)],
        [mark(width: 150, height: 100, pieces: 4, pieceHeight: 60, fill: 0.08)],
        [mark(width: 30, height: 27, left: true)],
    ])
    func junkDoesNotMoveTheText(marks: [Cluster]) throws {
        let plan = Self.plan(marks)
        #expect(Self.textX(plan) == 300)
        #expect(plan.marginalFitShiftPixels == nil)
        #expect(plan.marksWithoutRoom == marks.map(\.exactBounds))
        // They stay in the box, retained and drawn.
        #expect(plan.sourceContentBox == Self.page(marks).contentBox)
        #expect(plan.marginaliaBoxes == marks.map(\.exactBounds))
        #expect(plan.retainedClusterBoxes.count == 1 + marks.count)
    }

    @Test("A piece of a stamp that fits on the page without the clearance moves nothing")
    func markWithinTheClearance() {
        // It ends 0.49 in out in a margin of 0.5 in: up to v1.2.0 the text gave way by 24 px.
        let plan = Self.plan([Self.mark(out: 294, width: 30, height: 27)])
        #expect(Self.textX(plan) == 300 && plan.marginalFitShiftPixels == nil)
    }

    // MARK: - What claims room

    @Test("A word, a lone figure taller than the type, a mark over 0.4 in, a run down the margin, tall pieces, a cluster of a rule's chain and one without piece statistics move the text", arguments: [
        word, figure,
        mark(width: 250, height: 30),
        mark(width: 40, height: 200, pieces: 5, pieceHeight: 30),
        mark(width: 100, height: 130),
        mark(width: 30, height: 27, chain: true),
        mark(width: 30, height: 27, recorded: false),
    ])
    func typeMovesTheText(claims: Cluster) {
        let plan = Self.plan([claims])
        #expect(Self.textX(plan) == 300 - 90, "\(claims)")
        #expect(plan.marginalFitShiftPixels == -90)
        #expect(plan.marksWithoutRoom == nil)
    }

    @Test("A small figure in a column with larger ones claims room, on its own side only")
    func smallFigureInAColumn() {
        // The larger figure ends 0.45 in out, the smaller one starts level with it and ends 0.5 in out.
        let large = Self.mark(out: 270, y: 2600, width: 34, height: 56)
        let small = Self.mark(out: 300, width: 64, height: 41, pieces: 1)
        #expect(large.exactBounds.minX == small.exactBounds.minX)
        #expect(Self.plan([large, small]).marginalFitShiftPixels == -30)
        #expect(Self.plan([small]).marginalFitShiftPixels == nil)
        #expect(Self.plan([Self.mark(out: 270, y: 2600, width: 34, height: 56, left: true), small]).marginalFitShiftPixels == nil)
    }

    /// The page of ``page(_:bodyPieces:)`` with its body in lines 40 px tall, 100 px apart (the first at y = 600).
    static func linedPlan(_ mark: Cluster) -> MarginHarmonizer.PageLayoutPlan {
        let lines = (0..<48).map {
            Cluster(exactBounds: Rect2I(x: 600, y: 600 + 100 * $0, width: 3000, height: 40), foregroundPixels: 50_000,
                    largestComponentPixels: 900, pieceCount: 100, pieceHeight: 40, pieceWidth: 24)
        }
        let pages = (0..<6).map { k -> MarginHarmonizer.PageInput in
            let marks = k == 2 ? [mark] : []
            return MarginHarmonizer.PageInput(
                pageIndex: k, side: .single, pageSize: Size2I(width: 4200, height: 6000), dpi: 600,
                detection: Detection(
                    contentBox: marks.reduce(block) { $0.union($1.exactBounds) }, mainBodyBox: block, retainedClusters: lines + marks,
                    rejectedClusters: [], textBlockBox: block, marginaliaBoxes: marks.map(\.exactBounds), confidence: 0.95))
        }
        return MarginHarmonizer(configuration: .init()).harmonizeBook(pages: pages).pagePlans[2]
    }

    @Test("A lone figure of the body's size, level with a line, claims room; between two lines it does not")
    func lonelyFigureLevelWithALine() {
        let level = Self.mark(y: 2000, width: 26, height: 42)
        #expect(Self.linedPlan(level).marginalFitShiftPixels == -90)
        #expect(Self.linedPlan(level).marksWithoutRoom == nil)
        let between = Self.mark(y: 2050, width: 26, height: 42)
        #expect(Self.linedPlan(between).marginalFitShiftPixels == nil)
        #expect(Self.linedPlan(between).marksWithoutRoom == [between.exactBounds])
        let eleven = Self.mark(y: 2000, width: 42, height: 42, pieces: 2)
        #expect(Self.linedPlan(eleven).marginalFitShiftPixels == -90)
    }

    @Test("Junk of a figure's height, level with a line, claims no room: a scratch of little ink, a blot, a square chip, a piece lower than the type", arguments: [
        mark(width: 26, height: 42, fill: 0.2), mark(width: 32, height: 40, fill: 0.9), mark(width: 41, height: 42),
        mark(width: 26, height: 34),
    ])
    func junkLevelWithALine(junk: Cluster) {
        let plan = Self.linedPlan(junk)
        #expect(plan.marginalFitShiftPixels == nil && plan.marksWithoutRoom == [junk.exactBounds])
    }

    @Test("Small print alone 0.6 in out in the margin: which moves the text, and that every other is listed")
    func smallPrintAlone() {
        // name, width, height, pieces, piece height, fill, moves the text (type 40 px tall; review B of session 9)
        let cases: [(String, Int, Int, Int, Int, Double, Bool)] = [
            ("dagger", 26, 58, 1, 58, 0.35, true), ("section sign", 32, 62, 1, 62, 0.4, true), ("brace", 30, 180, 1, 180, 0.2, true),
            ("small 12", 54, 42, 2, 42, 0.4, true), ("small 11", 42, 42, 2, 42, 0.4, true), ("small figure 5", 26, 42, 1, 42, 0.45, true),
            // Not told from chips of the paper's edge of the same size, shape and ink (hofstadter.1970, vasquez.1631).
            ("asterisk", 30, 28, 1, 28, 0.45, false), ("note letter a", 24, 26, 1, 26, 0.45, false),
            ("Greek alpha", 40, 38, 1, 38, 0.4, false), ("Hebrew aleph", 46, 44, 1, 44, 0.4, false),
            ("note word at half size", 90, 26, 4, 20, 0.35, false), ("short rule", 200, 6, 1, 6, 1.0, false),
            ("lone 1", 12, 54, 1, 54, 0.9, false), ("light italic word", 120, 60, 3, 50, 0.11, false),
        ]
        for (name, width, height, pieces, pieceHeight, fill, moves) in cases {
            let mark = Self.mark(width: width, height: height, pieces: pieces, pieceHeight: pieceHeight, fill: fill)
            #expect((Self.plan([mark]).marginalFitShiftPixels != nil) == moves, "\(name)")
            #expect(moves || Self.finding([mark])?.lossKinds == ["marks"], "\(name) is listed")
        }
    }

    @Test("A mark inside the book's zone claims room")
    func markInsideTheZone() {
        // On a page of a fixed size the margins do not follow the zone, so the mark has to move the text.
        let zone = ContentBoxDetector.MarginaliaZone(fromInches: 0.04, toInches: 0.62, pageCount: 5)
        let inside = Self.book([Self.speck], zones: .init(right: zone), pageSize: "6x8.5in")
        #expect(inside.canvasSize == Size2I(width: 3600, height: 5100))
        #expect(inside.pagePlans[2].marginalFitShiftPixels == -90)
        let otherSide = Self.book([Self.speck], zones: .init(left: zone), pageSize: "6x8.5in")
        #expect(otherSide.pagePlans[2].marginalFitShiftPixels == nil)
    }

    @Test("Beside a word, junk farther out claims nothing: the text moves for the word alone")
    func onlyTheWordCounts() {
        let plan = Self.plan([Self.word, Self.mark(out: 480, y: 3000, width: 30, height: 27)])
        #expect(plan.marginalFitShiftPixels == -90)
        #expect(plan.marksWithoutRoom?.count == 1)
    }

    @Test("A book without a type height (no cluster of five pieces) is fitted as before")
    func bookWithoutTypeHeight() {
        let plan = Self.plan([Self.speck], bodyPieces: 4)
        #expect(plan.marginalFitShiftPixels == -90 && plan.marksWithoutRoom == nil)
    }

    // MARK: - The canvas

    @Test("Specks that make the box wider than the canvas give the page no canvas of its own; words do, and it holds the specks too")
    func ownCanvasOnlyForType() throws {
        let specks = [Self.mark(out: 400, width: 30, height: 27, left: true), Self.mark(out: 400, width: 30, height: 27)]
        let plain = Self.plan(specks)
        #expect(plain.sourceContentBox!.width > 3600)
        #expect(plain.canvasSize == Size2I(width: 3600, height: 5100) && plain.ownCanvasReason == nil)
        #expect(Self.textX(plain) == 300)
        let words = [Self.mark(out: 350, y: 3000, width: 120, height: 40, pieces: 4, left: true), Self.mark(out: 350, y: 3000, width: 120, height: 40, pieces: 4)]
        let own = Self.plan(specks + words)
        #expect(own.ownCanvasReason == MarginHarmonizer.PageLayoutPlan.boxLargerThanCanvas)
        #expect(own.canvasSize.width == own.sourceContentBox!.width + 600)
        #expect(own.destinationOrigin.x == 300)
    }

    // MARK: - The drawing and the review

    @Test("The part of a mark that the page reaches is drawn, the rest is cut")
    func markIsDrawnAsFarAsThePageReaches() {
        // 30 px wide, 10 of them on the page.
        let mark = Self.mark(out: 320, width: 30, height: 27)
        let plan = Self.plan([mark])
        var source = BinaryBitmap(width: 4200, height: 6000, initialBlack: false)
        let r = mark.exactBounds
        for y in r.minY..<r.maxY { for x in r.minX..<r.maxX { source[x, y] = true } }
        let page = MarginHarmonizer().renderPage(from: source, plan: plan)
        #expect(page.countBlackPixels() == 10 * 27)
        #expect(page.cropped(to: Rect2I(x: 3590, y: 0, width: 10, height: page.height)).countBlackPixels() == 10 * 27)
    }

    /// The third page of the review's book with the plan of a page that carries `marks`.
    static func finding(_ marks: [Cluster], _ edit: (inout MarginHarmonizer.PageLayoutPlan) -> Void = { _ in }) -> ScanTailorCLI.PageReviewFinding? {
        let model = book(marks)
        var record = PageReviewLossTests.page(2)
        record.layoutPlan = model.pagePlans[2]
        edit(&record.layoutPlan)
        var pages = (0..<6).map { PageReviewLossTests.page($0) }
        for k in pages.indices { pages[k].layoutPlan = model.pagePlans[k] }
        pages[2] = record
        let side = RunningHeaderModel.SideSummary(
            side: .single, pageCount: 6, headerPageCount: 0, footerFolioCount: 0, bodyLinePitchPixels: nil,
            bodyCoreHeightPixels: 36, headerOffsetPitches: nil, headerHeightRatio: nil, hasRunningHeaders: false)
        return PageReviewLossTests.third(BookProcessingManifest(
            processingDPI: 600, outputDPI: 600, canonicalCanvasSizeAtProcessingDPI: model.canvasSize,
            versoCanonicalFrame: model.versoCanonicalFrame, rectoCanonicalFrame: model.rectoCanonicalFrame, sourcePageSplits: [],
            pages: pages, sourcePageGeometry: [], runningHeaderModel: RunningHeaderModel(sides: [side])))
    }

    @Test("A page on which a mark without room is cut by the page edge or falls outside it is listed with a line of its own")
    func marksOffThePageAreListed() throws {
        // One wholly off at the left, one cut by 1 px at the right.
        let marks = [Self.mark(out: 360, width: 30, height: 27, left: true), Self.mark(out: 301, y: 2600, width: 40, height: 44)]
        let f = try #require(Self.finding(marks))
        #expect(f.lossKinds == ["marks"], "\(f)")
        #expect(f.reasons == ["2 marks beside the text, not type, run off the page at the left and right (largest 0.07 x 0.07 in): "
            + "what lies past the page edge is cut off; if they are print, set the content box"], "\(f.reasons)")
        #expect(f.suggestion?.contains("(current box; correct it after looking at the page)") == true)
        let one = try #require(Self.finding([Self.speck]))
        #expect(one.reasons == ["1 mark beside the text, not type, runs off the page at the right (0.05 x 0.04 in): "
            + "what lies past the page edge is cut off; if it is print, set the content box"], "\(one.reasons)")
    }

    @Test("A mark without room that lies on the page lists nothing; type past the edge is still an overflow")
    func marksOnThePageAreNotListed() throws {
        #expect(Self.finding([Self.mark(out: 300, width: 30, height: 27)]) == nil)
        // The page moved by hand so that its text runs off at the right, a speck with it.
        let f = try #require(Self.finding([Self.speck]) { $0.destinationOrigin.x += 330 })
        #expect(f.lossKinds == ["overflow", "marks"], "\(f)")
        #expect(f.reasons.contains("box overflows the canvas at the right (0.05 in): what lies past the page edge is cut off"), "\(f.reasons)")
    }

    @Test("The hand-made box that the suggestion gives brings the mark back onto the page")
    func suggestedBoxKeepsTheMark() throws {
        let box = try #require(Self.page([Self.speck]).contentBox)
        let byHand = Detection(
            contentBox: box, mainBodyBox: box, retainedClusters: [Cluster(exactBounds: box, foregroundPixels: 9)], rejectedClusters: [], confidence: 1)
        var pages = (0..<6).map { k in
            MarginHarmonizer.PageInput(pageIndex: k, side: .single, pageSize: Size2I(width: 4200, height: 6000), dpi: 600, detection: Self.page())
        }
        pages[2] = .init(pageIndex: 2, side: .single, pageSize: Size2I(width: 4200, height: 6000), dpi: 600, detection: byHand)
        let plan = MarginHarmonizer().harmonizeBook(pages: pages).pagePlans[2]
        #expect(plan.destinationOrigin.x >= 0 && plan.destinationOrigin.x + box.width <= plan.canvasSize.width)
    }

    @Test("The new plan field round-trips and plans written before it decode")
    func planFieldDecodes() throws {
        let plan = Self.plan([Self.speck])
        #expect(plan.marksWithoutRoom == [Self.speck.exactBounds])
        let data = try JSONEncoder().encode(plan)
        #expect(try JSONDecoder().decode(MarginHarmonizer.PageLayoutPlan.self, from: data) == plan)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["marksWithoutRoom"] = nil
        let old = try JSONDecoder().decode(MarginHarmonizer.PageLayoutPlan.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.marksWithoutRoom == nil)
    }
}

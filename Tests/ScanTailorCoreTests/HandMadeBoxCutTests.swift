import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
@testable import ScanTailorCLI

/// The ink that a content box made by hand cuts or leaves out (`handMadeBoxInk`), and its two lines in "Pages to check".
///
/// The bitmaps are 1000 x 1200 px at 600 DPI with a core height of 36 px; the box is (200, 200) to (800, 1000).
@Suite("Pages to check: what a hand-made box cuts and leaves out")
struct HandMadeBoxCutTests {
    static let box = Rect2I(minX: 200, minY: 200, maxX: 800, maxY: 1000)
    typealias Rejected = ContentBoxDetector.RejectedCluster

    static func bitmap(_ ink: [Rect2I]) -> BinaryBitmap {
        var bitmap = BinaryBitmap(width: 1000, height: 1200)
        for r in ink {
            for y in r.minY..<r.maxY { for x in r.minX..<r.maxX { bitmap[x, y] = true } }
        }
        return bitmap
    }

    static func measure(_ ink: [Rect2I], box: Rect2I = box, rejected: [Rejected] = []) -> HandMadeBoxInk {
        HandMadeBoxInk.measure(bitmap(ink), box: box, core: 36, dpi: 600, rejected: rejected)
    }

    /// A "p" of 44 x 72 px: a bowl, a stem, and a foot serif of 24 x 8 px; `y` is its top.
    static func p(x: Int, y: Int) -> [Rect2I] {
        [Rect2I(x: x + 6, y: y, width: 38, height: 48), Rect2I(x: x + 6, y: y, width: 11, height: 66),
         Rect2I(x: x, y: y + 64, width: 24, height: 8)]
    }

    // MARK: Measuring

    @Test("the foot serif of a letter below the bottom edge is a cut there, with the whole letter's box")
    func cutSerif() {
        // The foot of the letter: 13 rows below the edge, as on torrell.2015 p7.
        let ink = Self.measure(Self.p(x: 500, y: 941))
        let letter = Rect2I(x: 500, y: 941, width: 44, height: 72)
        #expect(ink == HandMadeBoxInk(
            cut: .init(bottom: .init(count: 1, largest: letter)),
            widenedBox: Rect2I(minX: 200, minY: 200, maxX: 800, maxY: 1013)), "\(ink)")
    }

    @Test("each cut piece is counted once, at the side where most of its ink outside lies")
    func cutSides() {
        let top = Rect2I(x: 300, y: 180, width: 40, height: 40), top2 = Rect2I(x: 400, y: 170, width: 50, height: 60)
        let left = Rect2I(x: 170, y: 500, width: 60, height: 40), right = Rect2I(x: 790, y: 500, width: 60, height: 40)
        // Over the corner, more of it left of the box than above it.
        let corner = Rect2I(x: 150, y: 195, width: 80, height: 40)
        let ink = Self.measure([top, top2, left, right, corner])
        #expect(ink.cut == .init(
            top: .init(count: 2, largest: top2), left: .init(count: 2, largest: corner), right: .init(count: 1, largest: right)), "\(ink)")
        #expect(ink.outside == nil)
        #expect(ink.widenedBox == Rect2I(minX: 150, minY: 170, maxX: 850, maxY: 1000))
    }

    @Test("a piece wholly inside, also one that touches the edge, is neither cut nor left out")
    func inside() {
        let ink = Self.measure(Self.p(x: 500, y: 500) + [
            Rect2I(x: 200, y: 200, width: 40, height: 40), Rect2I(x: 760, y: 960, width: 40, height: 40),
        ])
        #expect(ink == HandMadeBoxInk(), "\(ink)")
    }

    @Test("stray pixels across the edge are no cut: under 20 px of ink, or one row deep")
    func floor() {
        #expect(Self.measure([Rect2I(x: 500, y: 960, width: 9, height: 42)]) == HandMadeBoxInk())      // 18 px, 2 rows
        #expect(Self.measure([Rect2I(x: 500, y: 960, width: 40, height: 41)]) == HandMadeBoxInk())     // 40 px, 1 row
        #expect(Self.measure([Rect2I(x: 500, y: 960, width: 10, height: 42)]).cut?.bottom?.count == 1) // 20 px, 2 rows
        // Once a piece is cut, the suggested box holds the stray pixels too.
        let both = Self.measure([Rect2I(x: 300, y: 970, width: 40, height: 40), Rect2I(x: 790, y: 500, width: 11, height: 40)])
        #expect(both.cut?.right == nil && both.widenedBox == Rect2I(minX: 200, minY: 200, maxX: 801, maxY: 1010), "\(both)")
    }

    @Test("print-sized pieces wholly outside are counted by side; a speck is not")
    func outside() {
        let folio = [Rect2I(x: 480, y: 100, width: 30, height: 50), Rect2I(x: 520, y: 100, width: 34, height: 50)]
        let note = Rect2I(x: 850, y: 600, width: 40, height: 40), foot = Rect2I(x: 300, y: 1050, width: 40, height: 40)
        let ink = Self.measure(folio + [note, foot, Rect2I(x: 100, y: 600, width: 12, height: 12), Rect2I(x: 600, y: 1100, width: 60, height: 8)])
        #expect(ink == HandMadeBoxInk(outside: .init(
            top: .init(count: 2, largest: folio[1]), bottom: .init(count: 1, largest: foot), right: .init(count: 1, largest: note)),
            largestOutsideOfLineHeight: folio[1]), "\(ink)")
        // A lone "1", narrower than print-sized, counts as it does beside an automatic box.
        #expect(Self.measure([Rect2I(x: 100, y: 600, width: 10, height: 50)]).outside?.left?.count == 1)
    }

    @Test("of the pieces left out, the largest no taller than a line of text is recorded beside the largest of all")
    func lineHeight() {
        // A folio of two figures beside a page-long shadow and a flat blot taller than a line (1.9 x 36 = 68.4 px).
        let shadow = Rect2I(x: 0, y: 100, width: 90, height: 1000), blot = Rect2I(x: 300, y: 20, width: 400, height: 69)
        let folio = [Rect2I(x: 110, y: 210, width: 34, height: 51), Rect2I(x: 150, y: 210, width: 30, height: 51)]
        let ink = Self.measure([shadow, blot] + folio)
        #expect(ink.outside?.left == .init(count: 3, largest: shadow) && ink.outside?.top == .init(count: 1, largest: blot), "\(ink)")
        #expect(ink.largestOutsideOfLineHeight == folio[0], "\(ink)")
        // One row lower, the blot is as low as a line.
        let low = Rect2I(x: 300, y: 20, width: 400, height: 68)
        #expect(Self.measure([shadow, low] + folio).largestOutsideOfLineHeight == low)
        let none = Self.measure([shadow, blot])
        #expect(none.outside?.all.count == 2 && none.largestOutsideOfLineHeight == nil, "\(none)")
    }

    @Test("a long streak in a cluster taken for a crease, a border line or leaf edges is not left-out print; a glyph there is")
    func streaks() {
        let streak = Rect2I(x: 880, y: 100, width: 100, height: 1000), glyph = Rect2I(x: 900, y: 500, width: 30, height: 50)
        let band = Rect2I(x: 850, y: 50, width: 150, height: 1100)
        #expect(Self.measure([streak]).outside?.right?.count == 1)
        for reason in [ContentBoxDetector.RejectionReason.creaseSliver, .borderLine, .edgeStack] {
            #expect(Self.measure([streak], rejected: [Rejected(box: band, reason: reason)]) == HandMadeBoxInk())
            #expect(Self.measure([glyph], rejected: [Rejected(box: band, reason: reason)]).outside?.right?.count == 1)
        }
        #expect(Self.measure([streak], rejected: [Rejected(box: band, reason: .lineArt)]).outside?.right?.count == 1)
    }

    @Test("a page-long shadow across the edge is a cut, but the suggested box does not take it in")
    func cutShadow() {
        let shadow = Rect2I(x: 100, y: 0, width: 120, height: 1200)
        let ink = Self.measure([shadow])
        #expect(ink == HandMadeBoxInk(cut: .init(left: .init(count: 1, largest: shadow))), "\(ink)")
    }

    @Test("pieces are joined over diagonals and across words, as the component analyzer joins them")
    func labelling() {
        // Pseudo-random blots: the pieces found must be the analyzer's, with ink split by the box as counted by pixel.
        var seed: UInt64 = 7
        func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        var bitmap = BinaryBitmap(width: 203, height: 150)
        for _ in 0..<11_000 { bitmap[random(203), random(150)] = true }
        let box = Rect2I(minX: 60, minY: 40, maxX: 140, maxY: 100)
        let pieces = InkPieces.reachingOutside(box, of: bitmap)
        let expected = ConnectedComponentAnalyzer.extractComponents(from: bitmap, connectivity: .eight)
            .filter { $0.boundingBox.intersection(box) != $0.boundingBox }
        #expect(expected.count > 100)
        func key(_ r: Rect2I, _ n: Int) -> [Int] { [r.minY, r.minX, r.maxY, r.maxX, n] }
        #expect(Set(pieces.map { key($0.box, $0.inside + $0.outside) }) == Set(expected.map { key($0.boundingBox, $0.pixelCount) }))
        #expect(pieces.count == expected.count)
        let inBox = bitmap.cropped(to: box).countBlackPixels()
        #expect(pieces.map(\.outside).reduce(0, +) == bitmap.countBlackPixels() - inBox)
    }

    // MARK: Review

    static func book(_ ink: HandMadeBoxInk?, manual: Bool = true) -> BookProcessingManifest {
        PageReviewLossTests.book {
            var record = PageReviewLossTests.page(2)
            if manual { record.manualOverride = PageManualOverride(overrideContentBox: PageReviewLossTests.box) }
            record.handMadeBoxInk = ink
            $0[2] = record
        }
    }

    @Test("the review prints a line for the cut and one for the ink left out, and suggests the widened box")
    func lines() throws {
        // The box of the book is (600, 600) to (3600, 5400).
        let ink = HandMadeBoxInk(
            cut: .init(bottom: .init(count: 1, largest: Rect2I(x: 1986, y: 5330, width: 54, height: 84))),
            outside: .init(
                top: .init(count: 3, largest: Rect2I(x: 1500, y: 450, width: 186, height: 72)),
                right: .init(count: 1, largest: Rect2I(x: 3700, y: 900, width: 30, height: 50))),
            widenedBox: Rect2I(minX: 600, minY: 600, maxX: 3600, maxY: 5414),
            largestOutsideOfLineHeight: Rect2I(x: 1500, y: 450, width: 186, height: 72))
        let f = try #require(PageReviewLossTests.third(Self.book(ink)))
        #expect(f.lossKinds == ["cut", "outside"])
        #expect(f.reasons == [
            "the hand-made box cuts through 1 piece of ink at its bottom edge (0.09 x 0.14 in, 2.31 in from its left edge): "
                + "the part outside is not drawn; widen the box if it is print",
            "ink left out of the hand-made box and not drawn: 3 print-sized pieces above, 1 right "
                + "(the largest no taller than a line: 0.31 x 0.12 in, 2.50 in from the left and 0.75 in from the top of the page)",
        ], "\(PageReviewLossTests.text(f))")
        #expect(f.suggestion == "\"s3\": { \"contentBox\": { \"rect\": [\"1.00in\", \"1.00in\", \"6.00in\", \"9.03in\"] } }  "
            + "(the hand-made box widened to hold the pieces it cuts; check it against the page)", "\(PageReviewLossTests.text(f))")
    }

    static func outsideLine(_ outside: HandMadeBoxInk.Sides, low: Rect2I?) throws -> String {
        let f = try #require(PageReviewLossTests.third(book(HandMadeBoxInk(outside: outside, largestOutsideOfLineHeight: low))))
        #expect(f.lossKinds == ["outside"] && f.reasons.count == 1)
        return f.reasons[0]
    }

    @Test("the line on ink left out names the largest piece no taller than a line, else the largest of all, and says which")
    func outsideNamesPrint() throws {
        let shadow = Rect2I(x: 60, y: 90, width: 426, height: 948), figure = Rect2I(x: 300, y: 4500, width: 30, height: 54)
        let start = "ink left out of the hand-made box and not drawn: "
        #expect(try Self.outsideLine(.init(left: .init(count: 4, largest: shadow)), low: figure) == start
            + "4 print-sized pieces left (the largest no taller than a line: 0.05 x 0.09 in, 0.50 in from the left and 7.50 in from the top of the page)")
        #expect(try Self.outsideLine(.init(top: .init(count: 1, largest: figure), left: .init(count: 2, largest: shadow)), low: nil) == start
            + "1 print-sized piece above, 2 left (largest 0.71 x 1.58 in, 0.10 in from the left and 0.15 in from the top of the page; none is as low as a line of text)")
        // With one piece there is no choice to explain.
        #expect(try Self.outsideLine(.init(left: .init(count: 1, largest: figure)), low: figure) == start
            + "1 print-sized piece left (0.05 x 0.09 in, 0.50 in from the left and 7.50 in from the top of the page)")
        #expect(try Self.outsideLine(.init(left: .init(count: 1, largest: shadow)), low: nil) == start
            + "1 print-sized piece left (0.71 x 1.58 in, 0.10 in from the left and 0.15 in from the top of the page; it is taller than a line of text)")
    }

    @Test("cuts at several edges name the edge of the largest piece")
    func severalEdges() throws {
        let ink = HandMadeBoxInk(cut: .init(
            top: .init(count: 2, largest: Rect2I(x: 900, y: 570, width: 60, height: 60)),
            left: .init(count: 1, largest: Rect2I(x: 570, y: 1200, width: 90, height: 60))))
        let f = try #require(PageReviewLossTests.third(Self.book(ink)))
        #expect(f.reasons == ["the hand-made box cuts through 2 pieces of ink at its top edge and 1 at its left edge "
            + "(largest 0.15 x 0.10 in at its left edge, 1.00 in from its top edge): the part outside is not drawn; widen the box if they are print"],
            "\(PageReviewLossTests.text(f))")
        #expect(f.suggestion == nil)
    }

    @Test("a hand-made box that cuts and leaves out nothing, and an older manifest without the measure, give no line")
    func silent() {
        #expect(PageReviewLossTests.findings(Self.book(HandMadeBoxInk())).isEmpty)
        #expect(PageReviewLossTests.findings(Self.book(nil)).isEmpty)
        #expect(PageReviewLossTests.findings(Self.book(nil, manual: false)).isEmpty)
    }

    // MARK: Manifest and pipeline

    @Test("the manifest keeps the measure; one without it decodes, and a page without a hand-made box writes no key")
    func roundTrip() throws {
        let ink = Self.measure(Self.p(x: 500, y: 941) + [Rect2I(x: 480, y: 100, width: 30, height: 50)])
        #expect(ink.cut != nil && ink.outside != nil && ink.widenedBox != nil && ink.largestOutsideOfLineHeight != nil)
        let manifest = Self.book(ink)
        let data = try JSONEncoder().encode(manifest)
        #expect(try JSONDecoder().decode(BookProcessingManifest.self, from: data).pages == manifest.pages)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var pages = try #require(object["pages"] as? [[String: Any]])
        #expect(pages.indices.filter { pages[$0]["handMadeBoxInk"] != nil } == [2])
        pages[2]["handMadeBoxInk"] = nil
        object["pages"] = pages
        let old = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.pages[2].handMadeBoxInk == nil && old.pages[2].manualOverride != nil)
    }

    @Test("a run measures the pages with a box made by hand, set or nudged, after the erasures, and no other page")
    func pipeline() async throws {
        typealias Erase = EraseAdjustmentTests
        // Pages of 26 lines of type from (100, 100) to (500, 610) at 300 DPI, `px` of the file being 1/600 in; page 3
        // carries a stamp in the margin and one below the text.
        let plain = try await Erase.run()
        #expect(plain.manifest.pages.allSatisfy { $0.handMadeBoxInk == nil })
        let automatic = try #require(plain.box(4))
        // The box of page 3 stands 6 px clear of the type; that of page 4 ends within its last line; page 5 is nudged so.
        let boxes = #""s3": { "contentBox": { "rect": ["188px","188px","1012px","1240px"] }"# + "%@ }, "
            + #""s4": { "contentBox": { "rect": ["188px","188px","1012px","1212px"] } }, "s5": { "contentBox": { "nudge": { "bottom": "-8px" } } }"#
        func run(_ erase: String) async throws -> Erase.Run {
            try await Erase.run(#"{ "version": 1, "pages": { "# + boxes.replacingOccurrences(of: "%@", with: erase) + " } }")
        }
        let boxed = try await run("")
        #expect(boxed.manifest.pages.indices.filter { boxed.manifest.pages[$0].handMadeBoxInk != nil } == [2, 3, 4])
        let third = try #require(boxed.manifest.pages[2].handMadeBoxInk)
        #expect(third.cut == nil && third.outside?.right?.count == 1 && third.outside?.bottom?.count == 1, "\(third)")
        #expect(boxed.finding(3)?.lossKinds.contains("outside") == true)
        let fourth = try #require(boxed.manifest.pages[3].handMadeBoxInk)
        #expect((fourth.cut?.bottom?.count ?? 0) > 5 && fourth.outside == nil, "\(fourth)")
        #expect(boxed.finding(4)?.lossKinds.contains("cut") == true && boxed.finding(4)?.suggestion?.contains("widened to hold") == true)
        let fifth = try #require(boxed.manifest.pages[4].handMadeBoxInk)
        #expect(boxed.box(5)?.maxY == automatic.maxY - 4 && fifth.cut?.bottom != nil, "\(fifth)")

        let erased = try await run(", " + Erase.entry)
        #expect(erased.manifest.pages[2].handMadeBoxInk == HandMadeBoxInk(), "\(String(describing: erased.manifest.pages[2].handMadeBoxInk))")
    }
}

import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorCLI

/// The "box N in wide, its text block M in" line of "Pages to check", narrowed (session 5, from the diagnosis of
/// `fix-s5b`, where it fired on 51 pages and was right only on the download stamps of boyle.1978).
///
/// Only retained clusters that are not marginal print and lie wholly beside the text block count (no horizontal overlap
/// with it: a cluster that crosses the block's edge is a line, a rule, a heading or a table running on from the block).
/// The line fires when such a cluster is level with the block and stands farther out than side notes stand (junk beside
/// the text: a gutter shadow, scan-edge ink, a blot), or when such a cluster recurs at the same place on at least three
/// other pages (a download stamp kept in the box).
///
/// The book is the one of ``PageReviewLossTests``: six pages at 600 dpi, a text block of 3000 × 4800 px at (600, 600),
/// no marginalia zones, so the reach is 0.25 in (150 px).
@Suite("Pages to check: a piece beside the text block")
struct ReviewBesideTheTextTests {
    typealias L = PageReviewLossTests
    static let text = Rect2I(x: 600, y: 600, width: 3000, height: 4800)

    /// Page `index` with the text block and `beside` retained, its box their union.
    static func page(_ index: Int, _ beside: [Rect2I], marginal: [Rect2I]? = nil) -> PageProcessingRecord {
        let box = beside.reduce(text) { $0.union($1) }
        var record = L.page(index, retained: [text] + beside, box: box)
        record.layoutPlan.textBlockBox = text
        record.layoutPlan.marginaliaBoxes = marginal
        return record
    }

    static func reasons(_ m: BookProcessingManifest) -> [String] { L.findings(m).flatMap(\.reasons) }

    @Test("D3: a retained blot wholly beside the block, level with it and farther out than side notes stand, is listed")
    func junkBesideTheTextIsListed() throws {
        // 0.75 in right of the block, level with its rows.
        let blot = Rect2I(x: 3900, y: 2000, width: 150, height: 150)
        let f = try #require(L.third(L.book { $0[2] = Self.page(2, [blot]) }))
        #expect(f.reasons == ["box 5.75 in wide, its text block 5.00 in: a piece stands 0.75 in beyond the text block at the right, farther than side notes stand"],
                "\(L.text(f))")
        #expect(f.suggestion?.contains("(current box; correct it after looking at the page)") == true)
        // At the left too.
        let left = Rect2I(x: 100, y: 3000, width: 120, height: 200)
        let g = try #require(L.third(L.book { $0[2] = Self.page(2, [left]) }))
        #expect(g.reasons == ["box 5.83 in wide, its text block 5.00 in: a piece stands 0.83 in beyond the text block at the left, farther than side notes stand"],
                "\(L.text(g))")
    }

    @Test("A folio or a running head above the block is not listed")
    func folioAndRunningHeadAreNot() {
        // A folio in the head line, beyond the block's right edge but above its rows.
        let folio = Rect2I(x: 3700, y: 400, width: 120, height: 80)
        #expect(Self.reasons(L.book { $0[2] = Self.page(2, [folio]) }).isEmpty, "\(Self.reasons(L.book { $0[2] = Self.page(2, [folio]) }))")
        // A running head across the block and past its right edge.
        let head = Rect2I(x: 900, y: 400, width: 3000, height: 80)
        #expect(Self.reasons(L.book { $0[2] = Self.page(2, [head]) }).isEmpty, "\(Self.reasons(L.book { $0[2] = Self.page(2, [head]) }))")
    }

    @Test("A line that crosses the block's edge (a long line, a rule, a table) is not listed")
    func lineCrossingTheEdgeIsNot() {
        let line = Rect2I(x: 2400, y: 3000, width: 1500, height: 60)
        #expect(Self.reasons(L.book { $0[2] = Self.page(2, [line]) }).isEmpty, "\(Self.reasons(L.book { $0[2] = Self.page(2, [line]) }))")
    }

    @Test("S: a mark beside the block that recurs at the same place on 4 pages is listed on each; on 3 pages in all it is not")
    func recurringMarkIsListed() throws {
        // Below the block's rows, so only the recurrence can list it; 1 px apart from page to page.
        func stamp(_ k: Int) -> Rect2I { Rect2I(x: 100 + k % 2, y: 5500, width: 300, height: 200) }
        let four = L.book { pages in for k in 0..<4 { pages[k] = Self.page(k, [stamp(k)]) } }
        let found = L.findings(four)
        #expect(found.map(\.page) == [1, 2, 3, 4], "\(found.map { L.text($0) })")
        #expect(found.first?.reasons == ["box 5.83 in wide, its text block 5.00 in: a mark that recurs on 4 pages is drawn beside the text (a download stamp?)"],
                "\(found.map { L.text($0) })")

        let three = L.book { pages in for k in 0..<3 { pages[k] = Self.page(k, [stamp(k)]) } }
        #expect(Self.reasons(three).isEmpty, "\(Self.reasons(three))")
    }

    @Test("Marginal print beside the block is not listed, even far out and level with it")
    func marginaliaAreNot() {
        let note = Rect2I(x: 3900, y: 2000, width: 270, height: 150)
        #expect(Self.reasons(L.book { $0[2] = Self.page(2, [note], marginal: [note]) }).isEmpty)
    }

    @Test("The wide line says what it measures: the text block's width")
    func wideLineNamesTheTextBlock() throws {
        let wideBlock = Rect2I(x: 600, y: 600, width: 3450, height: 4800)
        let m = L.book {
            $0[2] = L.page(2, retained: [wideBlock], box: wideBlock)
            $0[2].layoutPlan.textBlockBox = wideBlock
        }
        let f = try #require(L.third(m))
        #expect(f.reasons == ["text block 5.75 in wide (typical 5.00)"], "\(L.text(f))")
    }
}

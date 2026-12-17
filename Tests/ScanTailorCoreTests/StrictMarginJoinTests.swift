import Testing
import ScanTailorContracts
@testable import ScanTailorCore

/// Finding C4 of the v1.1.0 stress test: on a camera page (strict margins) the body is the heaviest block of the
/// tall closing, and a head or foot paragraph behind a blank line or two is a block of its own. Its lines then had
/// to pass as running headers within 4 % of the body's height, and were erased as desk residue (torrell.2015 p4 to
/// p12, keenan.1993 p1).
@Suite("Strict margins: head and foot paragraphs join the body of a camera page")
struct StrictMarginJoinTests {

    static let strict = ContentBoxDetector(configuration: .init(cleanBordersFirst: false, strictMargins: true))

    // MARK: - The join

    @Test("A head paragraph and a foot section behind a blank line join the body; a desk band and a side block stay out")
    func headAndFootParagraphsJoin() throws {
        var page = BinaryBitmap(width: 3800, height: 4600, initialBlack: false)
        let body = (0..<30).map { glyphs(&page, x: 400, y: 1600 + 70 * $0, width: 2000) }
        // 210 px of white above the body: more than the tall brick (56 px) and than 4 % of the body's height (83 px).
        let head = (0..<6).map { glyphs(&page, x: 400, y: 1000 + 70 * $0, width: 2000) }
        let foot = (0..<4).map { glyphs(&page, x: 400, y: 3880 + 70 * $0, width: 2000) }
        // A folio of three glyphs 80 px under the foot section: no block of text, a footer of the grown body.
        let folio = glyphs(&page, x: 1360, y: foot[3].maxY + 80, width: 60)
        // A solid band 100 px above the head paragraph (a shadow, the edge of the desk): within 4 % of the grown
        // body's height, in its columns, and of one piece.
        let band = Rect2I(minX: 500, minY: 800, maxX: 2300, maxY: 900)
        fill(&page, band)
        // Six lines beside the columns, more than 1 in from them (so no marginal print either): another column or
        // the facing page.
        let side = (0..<6).map { glyphs(&page, x: 3100, y: 1000 + 70 * $0, width: 400) }

        let result = Self.strict.detect(in: page, dpi: 600)
        let retained = result.retainedClusters.map(\.exactBounds)
        for line in body + head + foot { #expect(retained.contains { holds($0, line) }, "line \(line) is retained") }
        #expect(retained.contains { holds($0, folio) }, "the folio \(folio) is retained")
        let box = try #require(result.contentBox)
        #expect(abs(box.minY - head[0].minY) <= 2 && abs(box.maxY - folio.maxY) <= 2, "content box \(box)")

        #expect(!retained.contains { $0.intersection(band) != nil }, "the band is not retained")
        #expect(box.minY > band.maxY)
        #expect(result.rejectedClusters.contains { $0.box == band && $0.reason == .deskResidue })
        #expect(!retained.contains { $0.minX >= 2500 }, "the side block is not retained")
        #expect(box.maxX <= 2410)
        _ = side
    }

    @Test("A paragraph up to 4 in above the body joins it; one farther away stays out", arguments: [3.8, 4.2])
    func joinGapLimit(inches: Double) throws {
        var page = BinaryBitmap(width: 3000, height: 6400, initialBlack: false)
        let bodyTop = 3600
        let body = (0..<30).map { glyphs(&page, x: 400, y: bodyTop + 70 * $0, width: 2000) }
        let headBottom = bodyTop - Int((inches * 600).rounded())
        let head = (0..<6).map { glyphs(&page, x: 400, y: headBottom - 40 - 70 * (5 - $0), width: 2000) }

        let result = Self.strict.detect(in: page, dpi: 600)
        let retained = result.retainedClusters.map(\.exactBounds)
        for line in body { #expect(retained.contains { holds($0, line) }) }
        for line in head {
            #expect(retained.contains { holds($0, line) } == (inches <= 4.0), "head line \(line) at \(inches) in")
        }
    }

    @Test("A block of thin strokes or of large blots does not join: it has to look like type")
    func onlyTextJoins() throws {
        var page = BinaryBitmap(width: 3000, height: 4200, initialBlack: false)
        let body = (0..<30).map { glyphs(&page, x: 400, y: 1600 + 70 * $0, width: 2000) }
        // Above the body: a row of eight blots 180 px tall (too tall for type), 300 px away.
        var blots: [Rect2I] = []
        for k in 0..<8 { let r = Rect2I(x: 500 + 220 * k, y: 1120, width: 120, height: 180); fill(&page, r); blots.append(r) }
        // Below the body: a grid of a cutting mat, one large component (its largest piece holds all its ink).
        let grid = Rect2I(minX: 500, minY: 3900, maxX: 2300, maxY: 4100)
        for y in stride(from: grid.minY, to: grid.maxY, by: 50) { fill(&page, Rect2I(minX: grid.minX, minY: y, maxX: grid.maxX, maxY: y + 8)) }
        for x in stride(from: grid.minX, to: grid.maxX, by: 50) { fill(&page, Rect2I(minX: x, minY: grid.minY, maxX: x + 8, maxY: grid.maxY)) }

        let result = Self.strict.detect(in: page, dpi: 600)
        let box = try #require(result.contentBox)
        #expect(abs(box.minY - body[0].minY) <= 2 && abs(box.maxY - body[29].maxY) <= 2, "content box \(box)")
        let retained = result.retainedClusters.map(\.exactBounds)
        for blot in blots { #expect(!retained.contains { $0.intersection(blot) != nil }) }
        #expect(!retained.contains { $0.intersection(grid) != nil })
    }

    // MARK: - The header test after marginal print

    @Test("A folio above a marginal column of dates is kept (torrell.2015 p1, folio 422)")
    func folioAboveMarginalColumn() throws {
        var page = BinaryBitmap(width: 2800, height: 4000, initialBlack: false)
        let body = (0..<30).map { glyphs(&page, x: 1000, y: 1600 + 70 * $0, width: 1600) }
        // A column of dates 0.88 in left of the body, level with every fourth line: marginal print.
        let dates = stride(from: 0, to: 30, by: 4).map { glyphs(&page, x: 400, y: 1600 + 70 * $0, width: 80) }
        // The running header 80 px above the body, and the folio on its line above the dates: outside the body's
        // columns, so the header test of step 3 rejects it, before the dates are retained.
        let header = glyphs(&page, x: 1200, y: 1480, width: 1200)
        let folio = glyphs(&page, x: 410, y: 1480, width: 60)

        let result = Self.strict.detect(in: page, dpi: 600)
        let retained = result.retainedClusters.map(\.exactBounds)
        for line in body + dates + [header] { #expect(retained.contains { holds($0, line) }, "\(line) is retained") }
        #expect(retained.contains { holds($0, folio) }, "the folio \(folio) is retained")
        let box = try #require(result.contentBox)
        #expect(box.minX <= folio.minX && box.minY <= folio.minY, "content box \(box)")
    }

    @Test("After marginal print, a blot beside the body's rows or above the dates stays out")
    func onlyTypeAboveMarginalColumn() throws {
        var page = BinaryBitmap(width: 2800, height: 4000, initialBlack: false)
        _ = (0..<30).map { glyphs(&page, x: 1000, y: 1600 + 70 * $0, width: 1600) }
        _ = stride(from: 0, to: 30, by: 4).map { glyphs(&page, x: 400, y: 1600 + 70 * $0, width: 80) }
        _ = glyphs(&page, x: 1200, y: 1480, width: 1200)
        // A solid blot where the folio stood (one piece filling its box: no folio), and a sliver 0.3 in tall.
        let blot = Rect2I(x: 410, y: 1470, width: 160, height: 50)
        let sliver = Rect2I(x: 600, y: 1350, width: 12, height: 180)
        fill(&page, blot)
        fill(&page, sliver)

        let result = Self.strict.detect(in: page, dpi: 600)
        let retained = result.retainedClusters.map(\.exactBounds)
        #expect(!retained.contains { $0.intersection(blot) != nil })
        #expect(!retained.contains { $0.intersection(sliver) != nil })
    }

    // MARK: - Helpers

    /// Whether `inner` lies wholly inside `outer`.
    func holds(_ outer: Rect2I, _ inner: Rect2I) -> Bool { outer.intersection(inner) == inner }

    /// Glyphs 14 × 40 px, 20 px apart, from `x` over `width` px; returns the box of their ink.
    @discardableResult
    func glyphs(_ page: inout BinaryBitmap, x: Int, y: Int, width: Int) -> Rect2I {
        var gx = x, maxX = x
        while gx + 14 <= x + width {
            fill(&page, Rect2I(x: gx, y: y, width: 14, height: 40))
            maxX = gx + 14
            gx += 20
        }
        return Rect2I(minX: x, minY: y, maxX: maxX, maxY: y + 40)
    }

    func fill(_ page: inout BinaryBitmap, _ rect: Rect2I) {
        for y in max(0, rect.minY)..<min(page.height, rect.maxY) {
            for x in max(0, rect.minX)..<min(page.width, rect.maxX) { page.setPixel(x: x, y: y, isBlack: true) }
        }
    }
}

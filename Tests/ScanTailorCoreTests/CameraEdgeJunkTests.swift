import Testing
import ScanTailorContracts
@testable import ScanTailorCore

/// Junk at the edge of a camera page that the join of head and foot paragraphs (finding C4) let in, because the
/// text block it is measured against grew (torrell.2015 p11 of session 6).
@Suite("Camera pages: edge junk beside the grown body stays out")
struct CameraEdgeJunkTests {
    static let strict = ContentBoxDetector(configuration: .init(cleanBordersFirst: false, strictMargins: true))

    @Test("A lone piece beside the text block of a camera page is no marginal print without a partner",
          arguments: [Piece.lone, .twoPieces, .partnered])
    func lonePieceNeedsAPartner(piece: Piece) throws {
        var page = BinaryBitmap(width: 3600, height: 5000, initialBlack: false)
        var lines: [Rect2I] = []
        for i in 0..<50 { lines.append(glyphs(&page, x: 800, y: 600 + 70 * i, width: 2000)) }
        // torrell.2015 p11: a fragment of the paper's rim, one piece about 40 × 43 px, level with a line, 0.65 in
        // beside the text block.
        let x = lines[0].maxX + 390
        var marks = [ring(&page, x: x, y: lines[10].minY - 2)]
        switch piece {
        case .lone: break
        case .twoPieces:
            // "1o": a stem 12 px left of the ring.
            let stem = Rect2I(x: x - 22, y: lines[10].minY - 2, width: 10, height: 43)
            fill(&page, stem)
            marks[0] = marks[0].union(stem)
        case .partnered:
            marks.append(ring(&page, x: x, y: lines[14].minY - 2))
        }
        let detection = Self.strict.detect(in: page, dpi: 600)
        let retained = detection.retainedClusters.map(\.exactBounds)
        for mark in marks {
            #expect(retained.contains { $0.intersection(mark) == mark } == (piece != .lone), "mark \(mark)")
        }
    }

    enum Piece: Sendable, CaseIterable { case lone, twoPieces, partnered }

    // MARK: - Helpers

    /// A ring 40 × 43 px, 8 px thick (an "o"): one piece, under three quarters of its box inked.
    @discardableResult
    func ring(_ page: inout BinaryBitmap, x: Int, y: Int) -> Rect2I {
        let box = Rect2I(x: x, y: y, width: 40, height: 43)
        fill(&page, box)
        for yy in (y + 8)..<(y + 35) {
            for xx in (x + 8)..<(x + 32) { page.setPixel(x: xx, y: yy, isBlack: false) }
        }
        return box
    }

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

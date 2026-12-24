import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore

/// Books whose blocks differ in width from page to page for another reason than side notes: the gate of
/// `settleTextBlocks` must stay shut on them (review B of session 9). Every page is drawn and detected.
@Suite("The gate of the column profile stays shut on books without side notes")
struct ColumnProfileGateTests {
    typealias Detection = ContentBoxDetector.DetectionResult

    /// Draws glyphs of 14 x 40 px on each row's stretches (rows 70 px apart, 600 dpi) and detects the page.
    static func page(_ rows: [[(Int, Int)]], width: Int = 3600) -> Detection {
        var p = BinaryBitmap(width: width, height: 3600, initialBlack: false)
        for (i, row) in rows.enumerated() {
            for (from, to) in row {
                for x in stride(from: from, through: to - 14, by: 20) {
                    for y in (400 + 70 * i)..<(440 + 70 * i) { for gx in x..<(x + 14) { p[gx, y] = true } }
                }
            }
        }
        return ContentBoxDetector().detect(in: p, dpi: 600)
    }

    /// Eight pages of hanging entries, by the lines that follow each first line.
    static let follow = [1, 1, 3, 3, 1, 4, 3, 1]
    static func book(_ row: (_ line: Int, _ first: Bool) -> [(Int, Int)]) -> [Detection] {
        follow.map { n in page((0..<42).map { row($0, $0 % (n + 1) == 0) }) }
    }

    /// Books by name: all lengths in px at 600 dpi, the first line of an entry 0.35 in to the left of the others.
    static let kinds: [(String, @Sendable () -> [Detection])] = [
        ("a bibliography with hanging indents", { book { _, first in [(first ? 500 : 710, 3000)] } }),
        ("a bibliography with ragged line ends", { book { line, first in [(first ? 500 : 710, 3000 - 37 * (line * 7 % 6))] } }),
        ("an index in two columns", { book { line, first in
            [(first ? 500 : 710, 1650 - 30 * (line * 5 % 7)), (first ? 1850 : 2060, 3000 - 30 * (line * 3 % 7))]
        } }),
        ("a dictionary in two columns", { book { _, first in [(first ? 500 : 710, 1700), (first ? 1850 : 2060, 3000)] } }),
        ("a poem with indented lines and a number every five lines", { book { line, first in
            [(first ? 700 : 910, 2700 - 40 * (line * 7 % 5))] + (line % 5 == 4 ? [(3100, 3160)] : [])
        } }),
        ("a dialogue, the speakers' names at the left", { book { line, first in
            // Names of three lengths: the longest touch the speech, the others stand free of it.
            first ? [(500, [560, 620, 690][line % 3]), (710, 3000)] : [(710, 3000)]
        } }),
        ("a dialogue with the numbers of the lines at the right", { book { line, first in
            (first ? [(500, [560, 620, 690][line % 3]), (710, 3000)] : [(710, 3000)]) + (line % 5 == 4 ? [(3100, 3160)] : [])
        } }),
        ("a bibliography with numbers of an edition in both margins", { book { line, first in
            [(first ? 500 : 710, 3000)] + (line % 8 == 3 ? [(280, 380), (3120, 3220)] : [])
        } }),
        ("two columns, some pages with a wider table", {
            (0..<8).map { k in page((0..<42).map { line in
                k % 3 == 2 && line % 2 == 0 ? [(400, 3210)] : [(500, 1700), (1850, 3000)]
            }) }
        }),
        ("notes on one side only, fused with the text on some pages", {
            (0..<8).map { k in page((0..<42).map { line in
                line % 4 == 0 ? [(500, 3000), (k % 2 == 0 ? 3030 : 3110, k % 2 == 0 ? 3290 : 3370)] : [(500, 3000)]
            }) }
        }),
    ]

    @Test("The book is returned unchanged", arguments: kinds.map(\.0))
    func staysShut(kind: String) throws {
        let pages = try #require(Self.kinds.first { $0.0 == kind }).1()
        let settled = ContentBoxDetector.settleTextBlocks(pages, dpi: 600)
        let changed = zip(pages, settled).filter { $0 != $1 }.count
        #expect(changed == 0, "\(kind): \(changed) of \(pages.count) blocks changed")
    }
}

import Foundation
import Testing
import ScanTailorCLI
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend

/// Findings of review-g (session 9) on the opening of filled-in shapes, second build.
@Suite("Review G: opening of filled-in shapes")
struct ReviewGOpenerTests {
    /// Letters that come apart are counted on a tint as they are on white paper.
    @Test("Letters that come apart on a printed tint are counted", arguments: [false, true])
    func apartOnATint(onTint: Bool) throws {
        let box = Rect2I(x: 20, y: 20, width: 1160, height: 360)
        var type = BinaryBitmap(width: 1200, height: 400, initialBlack: false), cuts = type
        for k in 0..<12 {
            for y in 150..<210 {
                for x in (80 + 90 * k)..<(140 + 90 * k) {
                    type[x, y] = true
                    if (100..<115).contains(x - 90 * k) { cuts[x, y] = true }    // from top to bottom through the letter
                }
            }
        }
        var tint = BinaryBitmap(width: 1200, height: 400, initialBlack: false)
        if onTint {
            for y in box.minY..<box.maxY { for x in box.minX..<box.maxX where !type[x, y] { tint[x, y] = true } }
        }
        var drawn = type; drawn.formBitwiseOr(tint)
        let page = CounterOpeningPage(
            bitmap: drawn, fillings: PageFillings(cuts, strokeWidth: 20), contentBox: box, coreHeight: 60, tint: onTint ? tint : nil)
        let opened = try #require(page.opened())
        #expect(page.piecesApart(in: opened, dpi: 600) == 12)
    }

    /// The manifest of a run from before the opening existed: its pages were drawn as found, as they are without tints.
    @Test("--apply-manifest with a manifest from before the opening draws the pages as found")
    func manifestFromBefore() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("revg-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try JSONSerialization.data(withJSONObject: ["processingDPI": 600, "pages": [Any]()]).write(to: url)
        let args = ["in.pdf", "-o", "out.pdf", "--page-range", "5", "--apply-manifest", url.path]
        func options(_ more: [String]) throws -> ScanTailorCLI.ProcessOptions {
            try ScanTailorCLI.loadAdjustments(into: ScanTailorCLI.parseProcessOptions(args + more), arguments: args + more)
        }
        #expect(try options([]).tint == .off)
        #expect(try options([]).openCounters == .off)
        #expect(try options(["--open-counters", "auto"]).openCounters == .auto)
    }

    @Test("Pages drawn again by such a manifest are not opened, and the summary gives the manifest as the reason")
    func drawnAsBefore() async throws {
        let page = CounterOpenerTests.textPage(opening: CounterOpenerTests.soft)
        var book = try await CounterOpenerTests.run([page], .off).manifest
        book.counterOpening = nil
        let again = try await CounterOpenerTests.run([page], .off, book: book, applies: true).manifest
        #expect(again.counterOpening?.isOpen == false && again.pages[0].openings?.isOpen == false)
        let line = try #require(ScanTailorCLI.formatOpeningLine(again))
        #expect(line.contains("drawn as found, as in the book whose manifest was given"), "\(line)")
    }
}

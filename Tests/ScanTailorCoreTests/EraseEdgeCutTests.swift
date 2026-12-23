import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend
@testable import ScanTailorCLI

private struct NoWriter: PDFDocumentWriter, ~Copyable {
    mutating func appendPage(
        bitmap: borrowing BinaryBitmap, dpi: Int, pageBoxPoints: Rect2D, ocrLayer: [RecognizedTextObservation]
    ) throws(PDFWriteError) {}
    consuming func finalize() throws(PDFWriteError) {}
}

/// The ink that the edges of `erase` rectangles cut (`eraseEdgeInk`), and its line in "Pages to check".
///
/// The bitmaps are 1000 x 1200 px at 600 DPI.
@Suite("Pages to check: what the edge of an erase rectangle cuts")
struct EraseEdgeCutTests {
    /// Desk at the right of the page, erased by a rectangle from x = 700 down to y = 600.
    static let rect = Rect2I(minX: 700, minY: 0, maxX: 1000, maxY: 600)

    static func cut(_ ink: [Rect2I], by rects: [Rect2I] = [rect]) -> [Rect2I] {
        EraseEdgeInk.pieces(cutBy: rects, of: HandMadeBoxCutTests.bitmap(ink), dpi: 600)
    }

    // MARK: Measuring

    @Test("a comma that the edge of a rectangle runs through is cut, and its whole box is kept")
    func cutGlyph() {
        // As on torrell.2015 p12: a comma of 18 x 28 px, its right half under the rectangle.
        let head = Rect2I(x: 691, y: 400, width: 18, height: 16), tail = Rect2I(x: 700, y: 416, width: 8, height: 12)
        #expect(Self.cut([head, tail]) == [Rect2I(x: 691, y: 400, width: 18, height: 28)])
        #expect(Self.cut([Rect2I(x: 800, y: 580, width: 30, height: 50)]).count == 1)   // the lower edge
    }

    @Test("a piece wholly inside, one wholly outside and one that only touches the edge are not cut")
    func notCut() {
        #expect(Self.cut([Rect2I(x: 750, y: 300, width: 40, height: 50)]).isEmpty)
        #expect(Self.cut([Rect2I(x: 500, y: 300, width: 40, height: 50)]).isEmpty)
        #expect(Self.cut([Rect2I(x: 660, y: 300, width: 40, height: 50)]).isEmpty)      // ends at the edge, outside
        #expect(Self.cut([Rect2I(x: 700, y: 300, width: 40, height: 50)]).isEmpty)      // begins at the edge, inside
    }

    @Test("a piece that runs from one rectangle into an adjoining or overlapping one is not cut; one that leaves both is, once")
    func adjoining() {
        let below = Rect2I(minX: 800, minY: 600, maxX: 1000, maxY: 1200), over = Rect2I(minX: 800, minY: 560, maxX: 1000, maxY: 1200)
        let streak = Rect2I(x: 850, y: 300, width: 60, height: 700)
        #expect(Self.cut([streak]).count == 1)
        #expect(Self.cut([streak], by: [Self.rect, below]).isEmpty)
        #expect(Self.cut([streak], by: [over, Self.rect]).isEmpty)
        let wide = Rect2I(x: 650, y: 550, width: 300, height: 100)
        #expect(Self.cut([wide], by: [Self.rect, below]) == [wide])
        // Side by side, in either order, and one within the other.
        let left = Rect2I(minX: 700, minY: 0, maxX: 800, maxY: 600), right = Rect2I(minX: 800, minY: 0, maxX: 1000, maxY: 600)
        let bar = Rect2I(x: 720, y: 300, width: 200, height: 20)
        #expect(Self.cut([bar], by: [right, left]).isEmpty && Self.cut([bar], by: [Self.rect, left]).isEmpty)
        #expect(Self.cut([bar], by: [right]) == [bar])
    }

    @Test("stray pixels are no cut: the smaller part must hold 20 px and measure 2 px both ways, on either side of the edge")
    func floor() {
        #expect(Self.cut([Rect2I(x: 660, y: 300, width: 41, height: 50)]).isEmpty)      // 1 px column inside
        #expect(Self.cut([Rect2I(x: 699, y: 300, width: 41, height: 50)]).isEmpty)      // 1 px column outside
        #expect(Self.cut([Rect2I(x: 660, y: 300, width: 42, height: 9)]).isEmpty)       // 18 px inside
        #expect(Self.cut([Rect2I(x: 660, y: 300, width: 42, height: 10)]).count == 1)   // 20 px inside
        #expect(Self.cut([Rect2I(x: 698, y: 300, width: 42, height: 10)]).count == 1)   // 20 px outside
    }

    @Test("the record counts the pieces and keeps the largest, and the largest no taller than a line")
    func record() {
        // 1.9 core heights of 36 px are 68.4 px.
        let shadow = Rect2I(x: 600, y: 0, width: 200, height: 900), comma = Rect2I(x: 691, y: 400, width: 18, height: 28)
        let letter = Rect2I(x: 680, y: 500, width: 40, height: 68), tall = Rect2I(x: 680, y: 500, width: 40, height: 69)
        #expect(EraseEdgeInk(cutting: [comma, shadow, letter], core: 36) == EraseEdgeInk(count: 3, largest: shadow, largestOfLineHeight: letter))
        #expect(EraseEdgeInk(cutting: [shadow, tall], core: 36) == EraseEdgeInk(count: 2, largest: shadow, largestOfLineHeight: nil))
        #expect(EraseEdgeInk(cutting: [], core: 36) == EraseEdgeInk())
    }

    // MARK: Review

    static func book(_ ink: EraseEdgeInk?, blank: Bool = false) -> BookProcessingManifest {
        PageReviewLossTests.book {
            var record = PageReviewLossTests.page(2, box: blank ? nil : PageReviewLossTests.box)
            record.eraseEdgeInk = ink
            $0[2] = record
        }
    }

    @Test("the review prints one line, naming the piece that can be type; also on a page drawn blank")
    func line() throws {
        let comma = Rect2I(x: 2166, y: 3852, width: 18, height: 30), shadow = Rect2I(x: 60, y: 90, width: 426, height: 948)
        func reasons(_ ink: EraseEdgeInk, blank: Bool = false) throws -> [String] {
            let f = try #require(PageReviewLossTests.third(Self.book(ink, blank: blank)))
            #expect(f.lossKinds == ["eraseCut"] && f.suggestion == nil)
            return f.reasons
        }
        let one = "an erase rectangle cuts through 1 piece of ink (0.03 x 0.05 in, 3.61 in from the left and 6.42 in from the top of the page): "
            + "the part inside is erased; move the edge if it is print"
        #expect(try reasons(.init(count: 1, largest: comma, largestOfLineHeight: comma)) == [one])
        #expect(try reasons(.init(count: 1, largest: comma, largestOfLineHeight: comma), blank: true) == [one])
        #expect(try reasons(.init(count: 2, largest: shadow, largestOfLineHeight: comma)) == [
            "an erase rectangle cuts through 2 pieces of ink (the largest no taller than a line: 0.03 x 0.05 in, 3.61 in from the left and "
                + "6.42 in from the top of the page): the part inside is erased; move the edge if they are print"])
        #expect(try reasons(.init(count: 2, largest: shadow)) == [
            "an erase rectangle cuts through 2 pieces of ink (largest 0.71 x 1.58 in, 0.10 in from the left and 0.15 in from the top of the page; "
                + "none is as low as a line of text): the part inside is erased; move the edge if they are print"])
    }

    @Test("a page whose rectangles cut nothing, and one without the measure, give no line")
    func silent() {
        #expect(PageReviewLossTests.findings(Self.book(EraseEdgeInk())).isEmpty)
        #expect(PageReviewLossTests.findings(Self.book(nil)).isEmpty)
    }

    // MARK: Manifest and pipeline

    @Test("the manifest keeps the measure; one without it decodes, and a page without erasures writes no key")
    func roundTrip() throws {
        let comma = Rect2I(x: 2166, y: 3852, width: 18, height: 30)
        let manifest = Self.book(EraseEdgeInk(count: 1, largest: comma, largestOfLineHeight: comma))
        let data = try JSONEncoder().encode(manifest)
        #expect(try JSONDecoder().decode(BookProcessingManifest.self, from: data).pages == manifest.pages)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var pages = try #require(object["pages"] as? [[String: Any]])
        #expect(pages.indices.filter { pages[$0]["eraseEdgeInk"] != nil } == [2])
        pages[2]["eraseEdgeInk"] = nil
        object["pages"] = pages
        let old = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.pages[2].eraseEdgeInk == nil)
    }

    @Test("a run measures the pages with erasures, before the ink is gone, and no other page")
    func pipeline() async throws {
        typealias Erase = EraseAdjustmentTests
        // Page 3 has its three stamps erased whole. On page 4 the rectangle runs down through the ends of the lines (the
        // type ends at x = 500 of 600 at 300 DPI; `px` of the file is 1/600 in).
        let run = try await Erase.run(#"{ "version": 1, "pages": { "s3": { "# + Erase.entry
            + #" }, "s4": { "erase": [["988px","0px","1200px","1500px"]] } } }"#)
        #expect(run.manifest.pages.indices.filter { run.manifest.pages[$0].eraseEdgeInk != nil } == [2, 3])
        #expect(run.manifest.pages[2].eraseEdgeInk == EraseEdgeInk())
        #expect(run.finding(3)?.lossKinds.contains("eraseCut") != true)
        let ink = try #require(run.manifest.pages[3].eraseEdgeInk)
        #expect(ink.count >= 5, "\(ink)")
        let named = try #require(ink.largestOfLineHeight)
        #expect(named.minX < 494 && named.maxX > 494, "\(ink)")
        #expect(run.finding(4)?.lossKinds.contains("eraseCut") == true)
    }

    @Test("on a resampled camera page the cut piece is given in the frame of the rectangle")
    func cameraFrame() async throws {
        let pages = [FlatCopyTests.spread(lighting: FlatCopyTests.lamp).image, FlatCopyTests.spread(lighting: FlatCopyTests.lamp, bodyLines: 31).image]
        func run(_ json: String?) async throws -> BookPipelineCoordinator.PipelineOutput {
            var configuration = FlatCopyTests.pipeline().configuration
            configuration.adjustments = try json.map { try AdjustmentsTests.adjustments($0) } ?? .empty
            return try await BookPipelineCoordinator(configuration: configuration).processGrayscalePages(
                pages, writer: NoWriter(), accelerator: PortableComputeAccelerator())
        }
        let plain = try await run(nil)
        let index = try #require(plain.manifest.pages.firstIndex { $0.textBlockScale != nil && $0.splitSide == .rightRecto })
        // A piece of type in the lower half of the page, as it stands on the resampled page; its right half is erased.
        let page = plain.cleanedBitmapsAtProcessingDPI[index]
        let piece = try #require(ConnectedComponentAnalyzer.extractComponents(from: page).map(\.boundingBox)
            .filter { $0.minY > page.height / 2 && $0.height <= 40 && $0.width <= 100 }.max { $0.area < $1.area })
        #expect(piece.width >= 8 && piece.height >= 8, "\(piece)")
        let edges = [piece.minX + piece.width / 2, piece.minY - 1, piece.maxX + 1, piece.maxY + 1]
        // `px` of the file is 1/600 in; the page is at 300 DPI.
        let lengths = edges.map { "\"\($0 * 2)px\"" }.joined(separator: ",")
        let name = plain.manifest.scanReference(of: plain.manifest.pages[index])
        let erased = try await run("{ \"pages\": { \"\(name)\": { \"erase\": [[\(lengths)]] } } }")
        let ink = try #require(erased.manifest.pages[index].eraseEdgeInk)
        #expect(ink.count == 1 && EraseAdjustmentTests.near(ink.largest, piece, 3), "\(ink) for \(piece)")
    }
}

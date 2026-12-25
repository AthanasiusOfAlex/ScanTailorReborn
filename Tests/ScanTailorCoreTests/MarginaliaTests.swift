import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline

/// Print beside the text block (findings A2 and A3 of the v1.1.0 stress test): side notes, marginal references and
/// numbers, contents labels and page numbers, a word of a title that sticks out. The page rule of
/// `ContentBoxDetector.detect` keeps a rejected cluster beside the block that looks like type and stands level with
/// a line or in a column of such clusters; junk (stamps, slivers, webs, gutter dots, blots) stays out.
@Suite("Marginal print is kept when it looks like type; junk beside the text stays out")
struct MarginaliaTests {

    // MARK: - Print that is kept (flatbed)

    @Test("A contents page keeps its six labels 0.23 in left of the titles, five of them wider than 0.75 in")
    func contentsLabelsAreKept() throws {
        var page = BinaryBitmap(width: 3000, height: 4200, initialBlack: false)
        let titleX = 1300
        var labels: [Rect2I] = []
        var y = 500
        for labelWidth in [500, 520, 300, 560, 480, 470] {
            // Three title lines per entry, the label level with the first, 0.23 in (138 px) left of it.
            for line in 0..<3 { glyphs(&page, x: titleX, y: y + 70 * line, width: 1200) }
            labels.append(glyphs(&page, right: titleX - 138, y: y, width: labelWidth))
            y += 3 * 70 + 120
        }
        #expect(labels.filter { $0.width > 450 }.count == 5)

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        for label in labels {
            #expect(result.retainedClusters.contains { $0.exactBounds == label }, "label \(label) is retained")
        }
        let box = try #require(result.contentBox)
        #expect(box.minX == labels.map(\.minX).min())
    }

    @Test("Two references a side 0.15 in from the text and a number of 34 × 27 px, all level with lines, are kept")
    func referencesAndLineNumberAreKept() throws {
        var page = textPage()
        let right = textRight
        // Bekker references, about 0.4 in wide, two on each side, 0.15 in (90 px) from the text.
        let refs = [
            glyphs(&page, right: textLeft - 90, y: lineY(5), width: 240, height: 35),
            glyphs(&page, right: textLeft - 90, y: lineY(30), width: 240, height: 35),
            glyphs(&page, x: right + 90, y: lineY(12), width: 240, height: 35),
            glyphs(&page, x: right + 90, y: lineY(38), width: 240, height: 35),
        ]
        // The line number "75": two digits of 15 × 27 px, 4 px apart, 0.25 in right of the text.
        let numberX = right + 150, numberY = lineY(20) + 7
        fill(&page, Rect2I(x: numberX, y: numberY, width: 15, height: 27))
        fill(&page, Rect2I(x: numberX + 19, y: numberY, width: 15, height: 27))
        let number = Rect2I(x: numberX, y: numberY, width: 34, height: 27)

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        for ref in refs {
            #expect(result.retainedClusters.contains { $0.exactBounds == ref }, "reference \(ref) is retained")
        }
        #expect(result.retainedClusters.contains { $0.exactBounds == number }, "the line number is retained")
    }

    @Test("A column of thirteen page numbers 2.9 in right of short titles is kept, also the two not level with a line; a word 71 px right of the widest title is kept")
    func contentsPageNumbersAndAWordAreKept() throws {
        var page = BinaryBitmap(width: 4000, height: 4200, initialBlack: false)
        let widths = [700, 820, 900, 760, 980, 640, 860, 720, 940, 800, 680, 880, 750]
        // Entries 0 and 1: the title line above, the number between it and the next title (not level with a line).
        // The others: the number level with the title.
        var titles: [Rect2I] = []
        var numberRows: [Int] = []
        for (k, width) in widths.enumerated() {
            let titleY = k < 2 ? 600 + 180 * k : 960 + 180 * (k - 2)
            titles.append(glyphs(&page, x: 500, y: titleY, width: width))
            numberRows.append(k < 2 ? titleY + 90 : titleY)
        }
        let widest = try #require(titles.max { $0.maxX < $1.maxX })
        let numberRight = widest.maxX + 1740
        let numbers = numberRows.map { glyphs(&page, right: numberRight, y: $0, width: 38, glyphWidth: 16, pitch: 22) }
        let word = glyphs(&page, x: widest.maxX + 71, y: widest.minY, width: 94)

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        for number in numbers {
            #expect(result.retainedClusters.contains { $0.exactBounds == number }, "page number \(number) is retained")
        }
        #expect(result.retainedClusters.contains { $0.exactBounds == word }, "the word beside the widest title is retained")
    }

    @Test("A one-digit page number 0.95 in out, in a column of numbers too sparse to stack, is kept; a lone speck 1.3 in out is not")
    func farOnePieceMarksNeedAColumn() throws {
        var page = BinaryBitmap(width: 4200, height: 4200, initialBlack: false)
        for i in 0..<44 { glyphs(&page, x: 1500, y: lineY(i), width: 1600) }
        let right = 1500 + 79 * 20 + 14
        // Contents numbers 3, 25 and 50, right-aligned 0.95 in right of the text, too far apart to stack.
        let end = right + 570 + 38
        let numbers = [(5, 16), (18, 38), (35, 38)].map { glyphs(&page, right: end, y: lineY($0.0), width: $0.1, glyphWidth: 16, pitch: 22) }
        // A speck of glyph size, level with a line, 1.3 in left of the text.
        let speck = Rect2I(x: 1500 - 780 - 24, y: lineY(10), width: 24, height: 40)
        fill(&page, speck)

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        for number in numbers { #expect(result.retainedClusters.contains { $0.exactBounds == number }, "number \(number) is retained") }
        #expect(!result.retainedClusters.contains { $0.exactBounds == speck })
        #expect(result.contentBox?.minX == 1500)
    }

    // MARK: - Junk that stays out (flatbed)

    @Test("A vertical stamp of many pieces down the margin, and a glyph-like speck in its column, stay out")
    func verticalStampAndItsColumnStayOut() throws {
        var page = textPage()
        let x = textRight + 180
        // Twelve letters 30 × 36 px, 8 px apart: one cluster 30 px wide and 520 px tall.
        for k in 0..<12 { fill(&page, Rect2I(x: x, y: 1000 + 44 * k, width: 30, height: 36)) }
        let stamp = Rect2I(x: x, y: 1000, width: 30, height: 12 * 44 - 8)
        let speck = Rect2I(x: x + 3, y: stamp.maxY + 60, width: 24, height: 40)
        fill(&page, speck)

        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        #expect(!result.retainedClusters.contains { $0.exactBounds == stamp })
        #expect(!result.retainedClusters.contains { $0.exactBounds == speck })
        #expect(result.contentBox?.maxX == textRight)
    }

    @Test("A tall sliver level with the lines stays out")
    func tallSliverStaysOut() throws {
        var page = textPage()
        let sliver = Rect2I(x: textLeft - 112, y: lineY(10), width: 12, height: 250)
        fill(&page, sliver)
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        #expect(!result.retainedClusters.contains { $0.exactBounds == sliver })
        #expect(result.contentBox?.minX == textLeft)
    }

    @Test("A sparse web beside the text stays out")
    func sparseWebStaysOut() throws {
        var page = textPage()
        // The outline of a square 300 px a side, 2 px thick: 2.7 % of its box inked.
        let web = Rect2I(x: textLeft - 400, y: lineY(8), width: 300, height: 300)
        fill(&page, Rect2I(x: web.minX, y: web.minY, width: 300, height: 2))
        fill(&page, Rect2I(x: web.minX, y: web.maxY - 2, width: 300, height: 2))
        fill(&page, Rect2I(x: web.minX, y: web.minY, width: 2, height: 300))
        fill(&page, Rect2I(x: web.maxX - 2, y: web.minY, width: 2, height: 300))
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        #expect(!result.retainedClusters.contains { $0.exactBounds == web })
        #expect(result.contentBox?.minX == textLeft)
    }

    @Test("Glyph-sized dots stacked in the strip at the cut of a split page stay out")
    func gutterDotsStayOut() throws {
        var page = BinaryBitmap(width: 2400, height: 3600, initialBlack: false)
        let strip = 96
        for i in 0..<40 { glyphs(&page, x: strip + 300, y: 500 + 70 * i, width: 1600) }
        let dots = (0..<5).map { Rect2I(x: strip - 32, y: 570 + 140 * $0, width: 30, height: 40) }
        for dot in dots { fill(&page, dot) }
        let result = ContentBoxDetector().detect(in: page, dpi: 600, splitSide: .rightRecto)
        for dot in dots { #expect(!result.retainedClusters.contains { $0.exactBounds == dot }) }
        #expect(result.contentBox?.minX == strip + 300)
    }

    @Test("A glyph-sized blot that touches the border of the bitmap stays out")
    func blotAtTheBorderStaysOut() throws {
        var page = textPage()
        let blot = Rect2I(x: 0, y: lineY(10), width: 40, height: 40)
        fill(&page, blot)
        let result = ContentBoxDetector(configuration: .init(cleanBordersFirst: false)).detect(in: page, dpi: 600)
        #expect(!result.retainedClusters.contains { $0.exactBounds == blot })
        #expect(result.contentBox?.minX == textLeft)
    }

    @Test("A glyph-like cluster level with no line and in no column stays out")
    func lonelyGlyphStaysOut() throws {
        // A paragraph break of four lines; the cluster stands in it, 100 px right of the text.
        var page = textPage(skipping: 20..<24)
        let glyph = Rect2I(x: textRight + 100, y: lineY(21) + 20, width: 30, height: 40)
        fill(&page, glyph)
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        #expect(!result.retainedClusters.contains { $0.exactBounds == glyph })
        #expect(result.contentBox?.maxX == textRight)
    }

    // MARK: - Camera pages (strict margins)

    @Test("Camera page: the list number '13.' 0.07 in left of the block, level with its line, is kept")
    func cameraListNumberIsKept() throws {
        var page = BinaryBitmap(width: 2000, height: 2800, initialBlack: false)
        // The item's own line is indented 60 px, so the number does not fuse with it.
        for i in 0..<30 { glyphs(&page, x: i == 12 ? 460 : 400, y: 400 + 70 * i, width: i == 12 ? 1140 : 1200) }
        let y = 400 + 70 * 12
        fill(&page, Rect2I(x: 310, y: y, width: 12, height: 40))
        fill(&page, Rect2I(x: 326, y: y, width: 18, height: 40))
        fill(&page, Rect2I(x: 348, y: y + 32, width: 8, height: 8))
        let number = Rect2I(x: 310, y: y, width: 46, height: 40)

        let result = ContentBoxDetector(configuration: .init(strictMargins: true)).detect(in: page, dpi: 600)
        #expect(result.retainedClusters.contains { $0.exactBounds == number })
    }

    @Test("Camera page: a glyph-like cluster 1.5 in from the block stays desk residue; three stacked ones 1.5 in away stay out")
    func cameraFarClustersStayOut() throws {
        var page = BinaryBitmap(width: 4000, height: 2800, initialBlack: false)
        for i in 0..<30 { glyphs(&page, x: 1400, y: 400 + 70 * i, width: 1200) }
        let left = Rect2I(x: 1400 - 900 - 40, y: 400 + 70 * 5, width: 40, height: 40)
        fill(&page, left)
        let right = 1400 + 1194 + 900
        let stack = [10, 12, 14].map { glyphs(&page, x: right, y: 400 + 70 * $0, width: 38, glyphWidth: 16, pitch: 22) }

        let result = ContentBoxDetector(configuration: .init(strictMargins: true)).detect(in: page, dpi: 600)
        #expect(result.rejectedClusters.first { $0.box == left }?.reason == .deskResidue)
        for item in stack { #expect(!result.retainedClusters.contains { $0.exactBounds == item }) }
    }

    /// simpson.1968 p10 at 161 dpi: a piece of a thumb index, one solid mark with a speck of 1 % of its ink beside it.
    @Test("Camera page: a mark with a crumb beside it is one piece and stays out; a figure with its full stop is two and is kept")
    func cameraMarkWithACrumbIsOnePiece() throws {
        func page(second: Rect2I) -> (BinaryBitmap, Rect2I) {
            var page = BinaryBitmap(width: 2400, height: 2800, initialBlack: false)
            for i in 0..<30 { glyphs(&page, x: 400, y: 400 + 70 * i, width: 1200) }
            // An open mark 40 x 50 px (no blot), 0.4 in right of the text and level with a line.
            let y = 400 + 70 * 12, x = 1840
            fill(&page, Rect2I(x: x, y: y, width: 40, height: 14))
            fill(&page, Rect2I(x: x, y: y, width: 14, height: 50))
            fill(&page, Rect2I(x: x, y: y + 36, width: 40, height: 14))
            let piece = Rect2I(x: x + second.minX, y: y + second.minY, width: second.width, height: second.height)
            fill(&page, piece)
            return (page, Rect2I(x: x, y: y, width: 40, height: 50).union(piece))
        }
        let detector = ContentBoxDetector(configuration: .init(strictMargins: true))
        let (withCrumb, mark) = page(second: Rect2I(x: 44, y: 20, width: 4, height: 6))
        #expect(!detector.detect(in: withCrumb, dpi: 600).retainedClusters.contains { $0.exactBounds == mark })
        let (withStop, figure) = page(second: Rect2I(x: 46, y: 40, width: 10, height: 10))
        #expect(detector.detect(in: withStop, dpi: 600).retainedClusters.contains { $0.exactBounds == figure })
    }

    /// simpson.1968 at 161 dpi: the lines of a photographed page end over 0.6 in, for the page still leans, and the
    /// commonest end, of two lines, lies inside the text. The last words of the lines beyond it are no side notes, and
    /// the page is as wide as the others.
    @Test("Camera page: a commonest line end that few lines share is no edge; the text block ends at the outermost line")
    func leaningTextHasNoEdgeInside() {
        // Thirty lines that start together; each ends 12 px farther out than the one above, but the first six alike.
        let leaning = (0..<30).map { Rect2I(x: 600, y: lineY($0), width: 1800 + 12 * max($0, 5), height: 40) }
        let body = leaning.dropFirst().reduce(leaning[0]) { $0.union($1) }
        let block = ContentBoxDetector.textBlockBox(retained: leaning, body: body, scale: 1, strict: true)
        #expect(block.minX == 600 && block.maxX == body.maxX)
        // A flatbed page keeps the commonest end, and so does a photographed one whose lines share it.
        #expect(ContentBoxDetector.textBlockBox(retained: leaning, body: body, scale: 1).maxX == 600 + 1800 + 60)
        let straight = (0..<30).map { Rect2I(x: 600, y: lineY($0), width: $0 % 3 == 0 ? 1980 : 1800 + 12 * ($0 % 10), height: 40) }
            + [Rect2I(x: 600, y: lineY(30), width: 2200, height: 40)]
        let straightBody = straight.dropFirst().reduce(straight[0]) { $0.union($1) }
        #expect(ContentBoxDetector.textBlockBox(retained: straight, body: straightBody, scale: 1, strict: true).maxX == 2580)
    }

    // MARK: - What the page rule records

    @Test("The text block and the marginal boxes are recorded; the candidates carry their cluster")
    func textBlockAndMarginaliaAreRecorded() throws {
        var page = textPage()
        let ref = glyphs(&page, x: textRight + 90, y: lineY(12), width: 240, height: 35)
        let sliver = Rect2I(x: textLeft - 112, y: lineY(10), width: 12, height: 250)
        fill(&page, sliver)
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        let block = try #require(result.textBlockBox)
        #expect(block.minX == textLeft && block.maxX == textRight)
        #expect(block.minY == result.mainBodyBox?.minY && block.maxY == result.mainBodyBox?.maxY)
        #expect(result.marginaliaBoxes == [ref])
        let line = try #require(result.retainedClusters.first { $0.exactBounds.minX == textLeft })
        #expect(line.pieceCount == 80 && line.pieceHeight == 40 && line.pieceWidth == 14)
        let rejected = try #require(result.rejectedClusters.first { $0.box == sliver })
        #expect(rejected.cluster?.exactBounds == sliver)
        #expect(rejected.passesPositionalTests == true)
    }

    @Test("The ink-weighted median piece height is not moved by dither crumbs")
    func inkWeightedMedianIgnoresCrumbs() {
        // Ten crumbs of 2 px, three letters of 40 px height and 500 px ink.
        let pieces = Array(repeating: (value: 2, ink: 3), count: 10) + Array(repeating: (value: 40, ink: 500), count: 3)
        #expect(ContentBoxDetector.inkWeightedMedian(pieces) == 40)
        #expect(ContentBoxDetector.inkWeightedMedian([]) == nil)
    }

    // MARK: - The book-level marginalia model

    @Test("Side notes 0.07 in out and 0.45 in wide on four of six pages teach a zone; a mark in it is put back, one outside is not")
    func zoneIsLearnedAndApplied() throws {
        let notes = (0..<6).map { k -> ContentBoxDetector.DetectionResult in
            k < 4 ? modelPage(marginal: [note(x: modelRight + 42, y: 900 + 100 * k)]) : modelPage()
        }
        let model = ContentBoxDetector.learnMarginalia(from: notes, dpi: 600)
        let zone = try #require(model.right)
        #expect(model.left == nil)
        #expect(zone.pageCount == 4)
        #expect(abs(zone.fromInches - 0.04) < 0.005)
        #expect(abs(zone.toInches - 0.55) < 0.005)

        // A fifth page: a two-piece mark 0.17 in out, in the paragraph break (level with no line), one 0.67 in out,
        // and a one-piece mark inside the zone, which the zones do not put back (on the corpus such marks were all
        // show-through and paper-edge dots).
        let inside = Rect2I(x: modelRight + 100, y: lineY(13) + 10, width: 30, height: 40)
        let outside = Rect2I(x: modelRight + 400, y: lineY(15) + 50, width: 30, height: 40)
        let speck = Rect2I(x: modelRight + 100, y: lineY(20), width: 30, height: 40)
        let fifth = modelPage(rejected: [mark(inside), mark(outside), mark(speck, pieces: 1)])
        let applied = ContentBoxDetector.applyMarginalia(model, to: fifth, dpi: 600)
        #expect(applied.retainedClusters.contains { $0.exactBounds == inside })
        #expect(applied.marginaliaBoxes == [inside])
        #expect(applied.contentBox?.maxX == inside.maxX)
        #expect(!applied.rejectedClusters.contains { $0.box == inside })
        #expect(applied.rejectedClusters.contains { $0.box == outside })
        #expect(!applied.retainedClusters.contains { $0.exactBounds == outside })
        #expect(applied.confidence > fifth.confidence)
        #expect(!applied.retainedClusters.contains { $0.exactBounds == speck })
        // A mark that failed the positional tests is not put back, even inside the zone.
        let blocked = ContentBoxDetector.applyMarginalia(model, to: modelPage(rejected: [mark(inside, positional: false)]), dpi: 600)
        #expect(!blocked.retainedClusters.contains { $0.exactBounds == inside })
    }

    @Test("A book whose only recurring marginal items are vertical runs learns no zone")
    func verticalRunsTeachNoZone() {
        let pages = (0..<6).map { _ -> ContentBoxDetector.DetectionResult in
            // A download stamp 0.52 in out, and a glyph-sized piece of it standing apart in its column.
            let stamp = ContentBoxDetector.Cluster(
                exactBounds: Rect2I(x: modelRight + 312, y: 800, width: 30, height: 600),
                foregroundPixels: 9000, largestComponentPixels: 900, pieceCount: 12, pieceHeight: 40, pieceWidth: 30)
            let piece = ContentBoxDetector.Cluster(
                exactBounds: Rect2I(x: modelRight + 314, y: 1450, width: 26, height: 40),
                foregroundPixels: 700, largestComponentPixels: 700, pieceCount: 1, pieceHeight: 40, pieceWidth: 26)
            return modelPage(marginal: [stamp, piece])
        }
        #expect(ContentBoxDetector.learnMarginalia(from: pages, dpi: 600).isEmpty)
    }

    @Test("Folios beside the running header, on every page, teach no zone; only items level with the body's lines do")
    func headerRowTeachesNoZone() {
        // A running header line 160 px above the body, and beside it, 0.07 in out, a folio of three digits.
        let header = ContentBoxDetector.Cluster(
            exactBounds: Rect2I(x: 1200, y: 300, width: 600, height: 40), foregroundPixels: 30 * 560,
            largestComponentPixels: 560, pieceCount: 30, pieceHeight: 40, pieceWidth: 14)
        let folio = ContentBoxDetector.Cluster(
            exactBounds: Rect2I(x: modelRight + 42, y: 300, width: 60, height: 40), foregroundPixels: 1500,
            largestComponentPixels: 500, pieceCount: 3, pieceHeight: 40, pieceWidth: 18)
        let pages = (0..<6).map { _ -> ContentBoxDetector.DetectionResult in
            let page = modelPage(marginal: [header, folio])
            // The header is retained, not marginal; the text block spans its rows.
            let block = Rect2I(minX: 600, minY: 300, maxX: modelRight, maxY: page.textBlockBox!.maxY)
            return ContentBoxDetector.DetectionResult(
                contentBox: page.contentBox, mainBodyBox: block, retainedClusters: page.retainedClusters,
                rejectedClusters: [], textBlockBox: block, marginaliaBoxes: [folio.exactBounds], confidence: 0.9)
        }
        #expect(ContentBoxDetector.learnMarginalia(from: pages, dpi: 600).isEmpty)
    }

    @Test("Side notes on two pages teach no zone")
    func twoPagesTeachNoZone() {
        let pages = (0..<6).map { k in k < 2 ? modelPage(marginal: [note(x: modelRight + 42, y: 900)]) : modelPage() }
        #expect(ContentBoxDetector.learnMarginalia(from: pages, dpi: 600).isEmpty)
    }

    @Test("Items beside a text block narrower than 0.92 of the book's median teach no zone (a contents page, a title page)")
    func narrowBlocksTeachNoZone() {
        // Three pages with a block of half the width, each with a note 0.07 in right of it; three full pages.
        let narrowRight = 1500
        let pages = (0..<6).map { k in
            k < 3 ? modelPage(marginal: [note(x: narrowRight + 42, y: 900 + 100 * k)], right: narrowRight) : modelPage()
        }
        #expect(ContentBoxDetector.learnMarginalia(from: pages, dpi: 600).isEmpty)
        // A block at 0.93 of the median teaches.
        let nearlyFull = 600 + (modelRight - 600) * 93 / 100
        let near = (0..<6).map { k in
            k < 3 ? modelPage(marginal: [note(x: nearlyFull + 42, y: 900 + 100 * k)], right: nearlyFull) : modelPage()
        }
        #expect(ContentBoxDetector.learnMarginalia(from: near, dpi: 600).right?.pageCount == 3)
    }

    @Test("In a book of fewer than five pages with a text block, side notes on two pages teach a zone")
    func shortBookTeachesFromTwoPages() throws {
        let two = (0..<2).map { k in modelPage(marginal: [note(x: modelRight + 42, y: 900 + 100 * k)]) }
        let zone = try #require(ContentBoxDetector.learnMarginalia(from: two, dpi: 600).right)
        #expect(zone.pageCount == 2)
        #expect(abs(zone.toInches - 0.55) < 0.005)
        // Four pages, two with notes: a zone; one page with notes: none.
        let four = (0..<4).map { k in k < 2 ? modelPage(marginal: [note(x: modelRight + 42, y: 900)]) : modelPage() }
        #expect(ContentBoxDetector.learnMarginalia(from: four, dpi: 600).right?.pageCount == 2)
        let one = (0..<4).map { k in k < 1 ? modelPage(marginal: [note(x: modelRight + 42, y: 900)]) : modelPage() }
        #expect(ContentBoxDetector.learnMarginalia(from: one, dpi: 600).isEmpty)
    }

    // MARK: - What the wider boxes must not change

    @Test("The box without the marginal print is the union of the other retained clusters")
    func boxWithoutMarginalia() throws {
        let page = modelPage(marginal: [note(x: modelRight + 42, y: 900)])
        #expect(page.contentBox?.maxX == modelRight + 42 + 270)
        #expect(page.contentBoxWithoutMarginalia == page.textBlockBox)
        #expect(modelPage().contentBoxWithoutMarginalia == modelPage().contentBox)
        let plan = MarginHarmonizer.PageLayoutPlan(
            pageIndex: 0, side: .recto, tier: .fullBody, wasOutlierTrimmed: false, sourceContentBox: page.contentBox,
            retainedClusterBoxes: page.retainedClusters.map(\.exactBounds), rejectedClusterBoxes: [],
            marginaliaBoxes: page.marginaliaBoxes, destinationOrigin: Point2I(x: 0, y: 0), canvasSize: Size2I(width: 4000, height: 4000))
        #expect(plan.sourceContentBoxWithoutMarginalia == page.textBlockBox)
    }

    @Test("A page with a side note on one side and a tall printed bracket on the other is not trimmed in a book without notes")
    func sideNoteDoesNotTriggerTheWidthTrim() throws {
        // The bracket: one stroke 12 px wide and 400 px tall, 60 px left of the text (not text-like by itself).
        let bracket = ContentBoxDetector.Cluster(
            exactBounds: Rect2I(x: 528, y: 1000, width: 12, height: 400), foregroundPixels: 4800,
            largestComponentPixels: 4800, pieceCount: 1, pieceHeight: 400, pieceWidth: 12)
        // A narrow note, 0.2 in wide and 0.07 in out: the window of the book's width that holds the most ink takes
        // the lines and the note and leaves the bracket out.
        let narrow = ContentBoxDetector.Cluster(
            exactBounds: Rect2I(x: modelRight + 42, y: 900, width: 120, height: 150), foregroundPixels: 6000,
            largestComponentPixels: 300, pieceCount: 20, pieceHeight: 30, pieceWidth: 14)
        let noted = modelPage(marginal: [narrow])
        let page = ContentBoxDetector.DetectionResult(
            contentBox: noted.contentBox?.union(bracket.exactBounds), mainBodyBox: noted.mainBodyBox,
            retainedClusters: noted.retainedClusters + [bracket], rejectedClusters: [],
            textBlockBox: noted.textBlockBox, marginaliaBoxes: noted.marginaliaBoxes, confidence: 0.9)
        let pages = (0..<6).map { k in
            MarginHarmonizer.PageInput(
                pageIndex: k, side: k % 2 == 0 ? .recto : .verso, pageSize: Size2I(width: 3200, height: 3200), dpi: 600,
                detection: k == 3 ? page : modelPage())
        }
        let book = MarginHarmonizer().harmonizeBook(pages: pages)
        let plan = book.pagePlans[3]
        #expect(!plan.wasOutlierTrimmed)
        #expect(plan.retainedClusterBoxes.contains(bracket.exactBounds))
        #expect(!(plan.rejectedClusters ?? []).contains { $0.reason == .widthTrim })
        #expect(plan.sourceContentBox == page.contentBox)
        // The book's width prior is the text width.
        #expect(MarginHarmonizer().canonicalWidthPrior(pages) == modelRight - 600)
    }

    @Test("A page whose content box is set or nudged by hand neither teaches nor gets the zones")
    func manualBoxesAreLeftOutOfTheModel() {
        var nudged = PageManualOverride()
        nudged.contentBoxNudge = .init(top: 0, left: -100, bottom: 0, right: 0)
        var set = PageManualOverride()
        set.overrideContentBox = Rect2I(x: 0, y: 0, width: 10, height: 10)
        var skew = PageManualOverride()
        skew.overrideSkewDegrees = 0.5
        #expect(nudged.setsContentBox && set.setsContentBox && !skew.setsContentBox)
        #expect(BookPipelineCoordinator.marginaliaModelPages([nil, nudged, set, skew, nil]) == [0, 3, 4])
    }

    @Test("Camera page: a solid block of glyph size level with a line, 0.14 in from the text, is a blot and stays out")
    func cameraSolidGlyphSizedBlockStaysOut() throws {
        var page = BinaryBitmap(width: 1400, height: 1800, initialBlack: false)
        for y in stride(from: 300, through: 1476, by: 42) { glyphs(&page, x: 300, y: y, width: 800, height: 24, glyphWidth: 12, pitch: 18) }
        let block = Rect2I(x: 1180, y: 510, width: 50, height: 100)
        fill(&page, block)
        let result = ContentBoxDetector(configuration: .init(cleanBordersFirst: false, strictMargins: true)).detect(in: page, dpi: 600)
        #expect(!result.retainedClusters.contains { $0.exactBounds == block })
    }

    @Test("A lone sliver and a lone blot level with a line stay out; a stack of blots is no column of numbers")
    func sliversAndBlotsStayOut() throws {
        var page = textPage()
        // One stroke 14 × 70 px (five times as tall as wide), and a solid blot 40 × 44 px, 0.2 in right of the text.
        let sliver = Rect2I(x: textRight + 120, y: lineY(6) - 15, width: 14, height: 70)
        let blot = Rect2I(x: textRight + 120, y: lineY(12), width: 40, height: 44)
        // Three solid blots stacked 0.3 in apart, 0.8 in right of the text, in a paragraph break (level with no line).
        var p2 = textPage(skipping: 20..<30)
        let stack = (0..<3).map { Rect2I(x: textRight + 480, y: lineY(21) + 180 * $0, width: 40, height: 44) }
        for rect in [sliver, blot] { fill(&page, rect) }
        for rect in stack { fill(&p2, rect) }
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        #expect(!result.retainedClusters.contains { $0.exactBounds == sliver })
        #expect(!result.retainedClusters.contains { $0.exactBounds == blot })
        #expect(result.contentBox?.maxX == textRight)
        let stacked = ContentBoxDetector().detect(in: p2, dpi: 600)
        for rect in stack { #expect(!stacked.retainedClusters.contains { $0.exactBounds == rect }) }
        // A one-digit numeral of the same height but 0.025 in wide and half inked is kept.
        var p3 = textPage()
        let one = Rect2I(x: textRight + 120, y: lineY(6) - 5, width: 16, height: 50)
        fill(&p3, Rect2I(x: one.minX + 4, y: one.minY, width: 8, height: 50))
        fill(&p3, Rect2I(x: one.minX, y: one.maxY - 6, width: 16, height: 6))
        #expect(ContentBoxDetector().detect(in: p3, dpi: 600).retainedClusters.contains { $0.exactBounds == one })
    }

    // MARK: - Reading and writing

    @Test("Results and clusters written before the new fields still decode")
    func oldResultsDecode() throws {
        let old = """
        {"contentBox":{"x":10,"y":20,"width":300,"height":400},"mainBodyBox":{"x":10,"y":20,"width":300,"height":400},
         "retainedClusters":[{"exactBounds":{"x":10,"y":20,"width":300,"height":40},"foregroundPixels":900}],
         "rejectedBoxes":[{"x":400,"y":30,"width":20,"height":20}],
         "rejectedClusters":[{"box":{"x":400,"y":30,"width":20,"height":20},"reason":"marginOutlier"}],
         "confidence":0.9}
        """
        let result = try JSONDecoder().decode(ContentBoxDetector.DetectionResult.self, from: Data(old.utf8))
        #expect(result.textBlockBox == nil)
        #expect(result.marginaliaBoxes.isEmpty)
        let cluster = try #require(result.retainedClusters.first)
        #expect(cluster.pieceCount == nil && cluster.pieceHeight == nil && cluster.pieceWidth == nil)
        #expect(!ContentBoxDetector.isGlyphLike(cluster, scale: 1))
        #expect(result.rejectedClusters.first?.cluster == nil)
        #expect(result.rejectedClusters.first?.passesPositionalTests == nil)
    }

    @Test("The new fields round-trip, and the scale normalizer scales them")
    func newFieldsRoundTripAndScale() throws {
        let inside = Rect2I(x: modelRight + 100, y: lineY(13) + 10, width: 30, height: 40)
        let page = modelPage(marginal: [note(x: modelRight + 42, y: 900)], rejected: [mark(inside)])
        let decoded = try JSONDecoder().decode(ContentBoxDetector.DetectionResult.self, from: JSONEncoder().encode(page))
        #expect(decoded == page)
        #expect(decoded.marginaliaBoxes.count == 1)

        let scale = Size2D(width: 0.5, height: 2)
        let bounds = Size2I(width: 4000, height: 9000)
        let scaled = TextBlockScaleNormalizer.scaled(page, by: scale, within: bounds)
        func s(_ r: Rect2I) -> Rect2I { TextBlockScaleNormalizer.scaled(r, by: scale, within: bounds) }
        #expect(scaled.textBlockBox == page.textBlockBox.map(s))
        #expect(scaled.marginaliaBoxes == page.marginaliaBoxes.map(s))
        let line = try #require(scaled.retainedClusters.first)
        #expect(line.pieceCount == 90 && line.pieceHeight == 80 && line.pieceWidth == 7)
        #expect(line.largestComponentPixels == 560)
        let candidate = try #require(scaled.rejectedClusters.first)
        #expect(candidate.cluster?.exactBounds == s(inside))
        #expect(candidate.cluster?.pieceHeight == 80 && candidate.cluster?.pieceWidth == 8)
        #expect(candidate.passesPositionalTests == true)

        let model = ContentBoxDetector.MarginaliaModel(right: .init(fromInches: 0.04, toInches: 0.55, pageCount: 4))
        #expect(try JSONDecoder().decode(ContentBoxDetector.MarginaliaModel.self, from: JSONEncoder().encode(model)) == model)
    }

    @Test("The manifest carries the zones and each plan its text block and marginal boxes; old manifests still decode")
    func manifestCarriesTheModel() throws {
        var manifest = PageReviewLossTests.book { pages in
            pages[2].layoutPlan.textBlockBox = Rect2I(x: 600, y: 600, width: 3000, height: 4800)
            pages[2].layoutPlan.marginaliaBoxes = [Rect2I(x: 3642, y: 900, width: 270, height: 150)]
        }
        manifest.marginaliaModel = ContentBoxDetector.MarginaliaModel(right: .init(fromInches: 0.04, toInches: 0.55, pageCount: 4))
        let data = try JSONEncoder().encode(manifest)
        #expect(try JSONDecoder().decode(BookProcessingManifest.self, from: data) == manifest)

        // Without the new keys (a manifest written before them) the fields read as nil.
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["marginaliaModel"] = nil
        var pages = try #require(json["pages"] as? [[String: Any]])
        for i in pages.indices {
            var plan = try #require(pages[i]["layoutPlan"] as? [String: Any])
            plan["textBlockBox"] = nil
            plan["marginaliaBoxes"] = nil
            pages[i]["layoutPlan"] = plan
        }
        json["pages"] = pages
        let old = try JSONDecoder().decode(BookProcessingManifest.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.marginaliaModel == nil)
        #expect(old.pages[2].layoutPlan.textBlockBox == nil && old.pages[2].layoutPlan.marginaliaBoxes == nil)
    }

    // MARK: - Helpers

    /// Right end of the lines of ``modelPage(marginal:rejected:)``.
    let modelRight = 2400

    /// A stored result (no bitmap) of a page with lines from x = 600 to `right` (default 2400), 70 px apart, with a paragraph break in
    /// place of lines 12 to 15, its text block recorded; `marginal` clusters are retained and listed as marginalia, `rejected` are rejected.
    func modelPage(
        marginal: [ContentBoxDetector.Cluster] = [], rejected: [ContentBoxDetector.RejectedCluster] = [], right: Int? = nil
    ) -> ContentBoxDetector.DetectionResult {
        let right = right ?? modelRight
        let lines = (0..<30).filter { !(12..<16).contains($0) }.map { i in
            ContentBoxDetector.Cluster(
                exactBounds: Rect2I(x: 600, y: lineY(i), width: right - 600, height: 40), foregroundPixels: 90 * 560,
                largestComponentPixels: 560, pieceCount: 90, pieceHeight: 40, pieceWidth: 14)
        }
        let body = lines.dropFirst().reduce(lines[0].exactBounds) { $0.union($1.exactBounds) }
        let retained = lines + marginal
        let box = retained.dropFirst().reduce(retained[0].exactBounds) { $0.union($1.exactBounds) }
        return ContentBoxDetector.DetectionResult(
            contentBox: box, mainBodyBox: body, retainedClusters: retained, rejectedClusters: rejected,
            textBlockBox: body, marginaliaBoxes: marginal.map(\.exactBounds), confidence: 0.9)
    }

    /// A side note of three lines, 0.45 in wide and 0.25 in tall, its left end at `x`.
    func note(x: Int, y: Int) -> ContentBoxDetector.Cluster {
        ContentBoxDetector.Cluster(
            exactBounds: Rect2I(x: x, y: y, width: 270, height: 150), foregroundPixels: 6000,
            largestComponentPixels: 300, pieceCount: 40, pieceHeight: 30, pieceWidth: 14)
    }

    /// A rejected mark of glyph size at `box`, of `pieces` pieces side by side, that carries its cluster.
    func mark(_ box: Rect2I, pieces: Int = 2, positional: Bool = true) -> ContentBoxDetector.RejectedCluster {
        let cluster = ContentBoxDetector.Cluster(
            exactBounds: box, foregroundPixels: box.area, largestComponentPixels: box.area / pieces,
            pieceCount: pieces, pieceHeight: box.height, pieceWidth: box.width / pieces)
        return ContentBoxDetector.RejectedCluster(box: box, reason: .isolatedColumn, cluster: cluster, passesPositionalTests: positional)
    }

    /// Left end of the lines of ``textPage(skipping:)``.
    let textLeft = 700
    /// Right end of the ink of the lines of ``textPage(skipping:)`` (80 glyphs from x = 700).
    let textRight = 700 + 79 * 20 + 14

    /// Top of line `i` of ``textPage(skipping:)``.
    func lineY(_ i: Int) -> Int { 500 + 70 * i }

    /// A page 3000 × 4200 px (5 × 7 in at 600 dpi) with 44 lines of glyphs 14 × 40 px from x = 700 to 2294, 70 px
    /// apart, leaving out the lines in `skipping`.
    func textPage(skipping: Range<Int> = 0..<0) -> BinaryBitmap {
        var page = BinaryBitmap(width: 3000, height: 4200, initialBlack: false)
        for i in 0..<44 where !skipping.contains(i) { glyphs(&page, x: textLeft, y: lineY(i), width: 1600) }
        return page
    }

    /// Glyphs `glyphWidth` × `height` px, `pitch` apart, from `x` over `width` px; returns the box of their ink.
    @discardableResult
    func glyphs(
        _ page: inout BinaryBitmap, x: Int, y: Int, width: Int, height: Int = 40, glyphWidth: Int = 14, pitch: Int = 20
    ) -> Rect2I {
        var gx = x
        var maxX = x
        while gx + glyphWidth <= x + width {
            fill(&page, Rect2I(x: gx, y: y, width: glyphWidth, height: height))
            maxX = gx + glyphWidth
            gx += pitch
        }
        return Rect2I(minX: x, minY: y, maxX: maxX, maxY: y + height)
    }

    /// Glyphs as ``glyphs(_:x:y:width:height:glyphWidth:pitch:)`` whose ink ends at `right`.
    @discardableResult
    func glyphs(
        _ page: inout BinaryBitmap, right: Int, y: Int, width: Int, height: Int = 40, glyphWidth: Int = 14, pitch: Int = 20
    ) -> Rect2I {
        let count = max(1, (width - glyphWidth) / pitch + 1)
        return glyphs(&page, x: right - (count - 1) * pitch - glyphWidth, y: y, width: width, height: height,
                      glyphWidth: glyphWidth, pitch: pitch)
    }

    func fill(_ page: inout BinaryBitmap, _ rect: Rect2I) {
        for y in max(0, rect.minY)..<min(page.height, rect.maxY) {
            for x in max(0, rect.minX)..<min(page.width, rect.maxX) { page.setPixel(x: x, y: y, isBlack: true) }
        }
    }
}

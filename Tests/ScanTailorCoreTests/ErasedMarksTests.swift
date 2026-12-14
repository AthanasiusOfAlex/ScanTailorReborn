import Foundation
import Testing
import ScanTailorContracts
import ScanTailorCore

/// Finding B1 of the v1.1.0 stress test: small marks inside the text block (the full stop after a footnote figure
/// at a line end, quotation marks, dots of i) were erased, because the page was drawn only from the rectangles of
/// the retained clusters. What sets the content box and what is drawn inside it are two questions.
@Suite("Marks inside the content box are drawn; only identified non-print is erased")
struct ErasedMarksTests {

    // MARK: - Reasons

    @Test("Every rejected cluster carries the rule that rejected it")
    func everyRejectedClusterHasAReason() throws {
        var bitmap = textPage()
        // A speck far from every line end, a smudge far out in the margin, a border line at the scan's edge.
        let speck = Rect2I(x: 600, y: 190, width: 6, height: 7)
        let smudge = Rect2I(x: 1090, y: 800, width: 40, height: 20)
        let border = Rect2I(x: 4, y: 100, width: 4, height: 1500)
        for rect in [speck, smudge, border] { fill(&bitmap, rect) }

        // The border cleaner would remove the border line before the detector sees it.
        let result = ContentBoxDetector(configuration: .init(cleanBordersFirst: false)).detect(in: bitmap, dpi: 600)
        #expect(result.rejectedBoxes == result.rejectedClusters.map(\.box))
        #expect(!result.rejectedClusters.contains { $0.reason == .unspecified })
        #expect(result.rejectedClusters.first { $0.box == speck }?.reason == .speck)
        #expect(result.rejectedClusters.first { $0.box == smudge }?.reason == .marginOutlier)
        #expect(result.rejectedClusters.first { $0.box == border }?.reason == .borderLine)
        #expect(ContentBoxDetector.RejectionReason.speck.identifiesNonPrint == false)
        #expect(ContentBoxDetector.RejectionReason.marginOutlier.identifiesNonPrint)
        #expect(ContentBoxDetector.RejectionReason.isolatedColumn.identifiesNonPrint)
        #expect(ContentBoxDetector.RejectionReason.notHeaderOrFooter.identifiesNonPrint == false)
        // Erased inside the box: what is identified as not print, and what is larger than a speck and misplaced.
        let drawn = ContentBoxDetector.RejectionReason.allCases.filter { !$0.erasedInsideBox }
        #expect(Set(drawn) == [.speck, .loneGlyph, .gutterStrip, .blankPage, .unspecified])

        // Strict margins (camera pages): what fails the header test outside the body is desk residue.
        var photo = textPage()
        let residue = Rect2I(x: 300, y: 1700, width: 20, height: 60)
        fill(&photo, residue)
        let strict = ContentBoxDetector(configuration: .init(strictMargins: true)).detect(in: photo, dpi: 600)
        #expect(strict.rejectedClusters.first { $0.box == residue }?.reason == .deskResidue)
    }

    @Test("A folio-sized cluster rejected at the scan's edge is drawn inside the box; a larger one is erased")
    func loneGlyphAtTheEdgeIsDrawn() throws {
        var bitmap = textPage()
        // A running head that crosses the edge strip (the top 63 px) and sets the top of the box; beside it, wholly
        // in the strip, a folio (60 x 22 px) and a stamp-sized cluster (200 x 20 px).
        var x = 400
        while x < 800 { fill(&bitmap, Rect2I(x: x, y: 38, width: 12, height: 42)); x += 18 }
        let folio = Rect2I(x: 222, y: 40, width: 60, height: 22)
        let stamp = Rect2I(x: 900, y: 30, width: 200, height: 20)
        fill(&bitmap, folio)
        fill(&bitmap, stamp)

        let detection = ContentBoxDetector().detect(in: bitmap, dpi: 600)
        #expect(detection.rejectedClusters.first { $0.box == folio }?.reason == .loneGlyph)
        #expect(detection.rejectedClusters.first { $0.box.intersection(stamp) != nil }?.reason == .outerEdge)
        // On a camera page the edge strip holds desk and paper edges: nothing there is taken for a glyph.
        let strict = ContentBoxDetector(configuration: .init(strictMargins: true)).detect(in: bitmap, dpi: 600)
        #expect(strict.rejectedClusters.first { $0.box == folio }?.reason != .loneGlyph)

        let (plan, rendered) = try layOutAndRender(bitmap)
        let box = try #require(plan.sourceContentBox)
        #expect(box.minY <= folio.minY && box.minX <= folio.minX)
        let drawnFolio = Rect2I(
            x: plan.destinationOrigin.x + folio.minX - box.minX, y: plan.destinationOrigin.y + folio.minY - box.minY,
            width: folio.width, height: folio.height
        )
        #expect(inkCount(rendered, drawnFolio) == folio.width * folio.height)
    }

    @Test("Pass 2 names the clusters it trims")
    func widthTrimIsAReason() throws {
        let body = ContentBoxDetector.Cluster(exactBounds: Rect2I(x: 220, y: 240, width: 760, height: 1320), foregroundPixels: 175_000)
        // A tall sliver: the trim drops only clusters that are not text-like.
        let stray = ContentBoxDetector.Cluster(exactBounds: Rect2I(x: 1090, y: 600, width: 30, height: 300), foregroundPixels: 6_000)
        let detection = ContentBoxDetector.DetectionResult(
            contentBox: body.exactBounds.union(stray.exactBounds), mainBodyBox: body.exactBounds,
            retainedClusters: [body, stray], rejectedClusters: [], confidence: 1
        )
        let refined = ContentBoxDetector().refineWithCanonicalWidthPrior(detection, canonicalWidth: 760)
        #expect(refined.rejectedClusters == [.init(box: stray.exactBounds, reason: .widthTrim)])
    }

    @Test("Results and plans written before reasons existed still decode, and new ones keep the old key")
    func reasonsAreOptionalInStoredResults() throws {
        let old = #"{"contentBox":{"x":1,"y":2,"width":30,"height":40},"mainBodyBox":{"x":1,"y":2,"width":30,"height":40},"retainedClusters":[],"rejectedBoxes":[{"x":5,"y":6,"width":7,"height":8}],"confidence":0.9}"#
        let decoded = try JSONDecoder().decode(ContentBoxDetector.DetectionResult.self, from: Data(old.utf8))
        #expect(decoded.rejectedClusters == [.init(box: Rect2I(x: 5, y: 6, width: 7, height: 8), reason: .unspecified)])

        let result = ContentBoxDetector.DetectionResult(
            contentBox: nil, mainBodyBox: nil, retainedClusters: [],
            rejectedClusters: [.init(box: Rect2I(x: 5, y: 6, width: 7, height: 8), reason: .creaseSliver)], confidence: 1
        )
        let json = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        #expect(json.contains("\"rejectedBoxes\""))
        #expect(json.contains("\"creaseSliver\""))
        #expect(try JSONDecoder().decode(ContentBoxDetector.DetectionResult.self, from: Data(json.utf8)) == result)

        // A reason of a later version reads as unspecified instead of failing the whole manifest.
        let later = #"{"box":{"x":5,"y":6,"width":7,"height":8},"reason":"somethingNew"}"#
        #expect(try JSONDecoder().decode(ContentBoxDetector.RejectedCluster.self, from: Data(later.utf8)).reason == .unspecified)

        let plan = MarginHarmonizer.PageLayoutPlan(
            pageIndex: 0, side: .recto, tier: .fullBody, wasOutlierTrimmed: false,
            sourceContentBox: Rect2I(x: 1, y: 2, width: 30, height: 40), retainedClusterBoxes: [], rejectedClusterBoxes: [],
            destinationOrigin: Point2I(x: 0, y: 0), canvasSize: Size2I(width: 100, height: 100)
        )
        let withoutReasons = try JSONEncoder().encode(plan)
        #expect(!String(decoding: withoutReasons, as: UTF8.self).contains("rejectedClusters\""))
        #expect(try JSONDecoder().decode(MarginHarmonizer.PageLayoutPlan.self, from: withoutReasons).rejectedClusters == nil)
    }

    // MARK: - The render

    @Test("Every black pixel of the cleaned page inside the content box is black on the rendered page")
    func renderKeepsEveryMarkInsideTheBox() throws {
        var bitmap = textPage(lastLineWidth: 180)
        // The stop of miranda.2014.01 p2: 12 × 11 px, 67 px after the last letter of a short last line.
        let lastLineEnd = lastInkX(of: bitmap, row: 1468) + 1
        let stop = Rect2I(x: lastLineEnd + 67, y: 1469, width: 12, height: 11)
        // A dot far from every line end (a dot leader, a ditto mark), and one in the white above the last line.
        let leaderDot = Rect2I(x: 760, y: 1470, width: 9, height: 9)
        let loneDot = Rect2I(x: 900, y: 1444, width: 8, height: 8)
        for rect in [stop, leaderDot, loneDot] { fill(&bitmap, rect) }

        let (plan, rendered) = try layOutAndRender(bitmap)
        let box = try #require(plan.sourceContentBox)
        for rect in [stop, leaderDot, loneDot] { #expect(box.intersection(rect) == rect, "the mark lies inside the box") }
        #expect(missingInk(source: bitmap, rendered: rendered, plan: plan) == 0)
        for rect in [stop, leaderDot, loneDot] {
            #expect(inkCount(rendered, rect.offsetBy(dx: plan.destinationOrigin.x - box.minX, dy: plan.destinationOrigin.y - box.minY)) == rect.width * rect.height)
        }
    }

    @Test("Inside the box, only a cluster rejected by a rule that identifies non-print is erased")
    func renderErasesOnlyIdentifiedNonPrint() throws {
        var bitmap = BinaryBitmap(width: 1000, height: 1200, initialBlack: false)
        let upper = Rect2I(x: 100, y: 100, width: 700, height: 200)
        let lower = Rect2I(x: 100, y: 400, width: 700, height: 600)
        fill(&bitmap, Rect2I(x: 130, y: 120, width: 600, height: 150))
        fill(&bitmap, Rect2I(x: 130, y: 430, width: 600, height: 500))
        // A crease sliver that runs through the upper block and the white between the blocks, and a speck there.
        let sliver = Rect2I(x: 104, y: 250, width: 8, height: 130)
        let speck = Rect2I(x: 500, y: 340, width: 12, height: 11)
        fill(&bitmap, sliver)
        fill(&bitmap, speck)

        let box = upper.union(lower)
        let plan = MarginHarmonizer.PageLayoutPlan(
            pageIndex: 0, side: .recto, tier: .fullBody, wasOutlierTrimmed: false,
            sourceContentBox: box, retainedClusterBoxes: [upper, lower],
            rejectedClusterBoxes: [sliver, speck],
            rejectedClusters: [.init(box: sliver, reason: .creaseSliver), .init(box: speck, reason: .speck)],
            destinationOrigin: Point2I(x: 50, y: 60), canvasSize: Size2I(width: 1000, height: 1200)
        )
        let rendered = MarginHarmonizer().renderPage(from: bitmap, plan: plan)
        let shift = (dx: 50 - box.minX, dy: 60 - box.minY)

        // The speck is drawn. The sliver is erased in the white between the blocks, and kept, as before, where a
        // retained rectangle covers it: there the page is drawn as the retained cluster stands.
        #expect(inkCount(rendered, speck.offsetBy(dx: shift.dx, dy: shift.dy)) == 12 * 11)
        let sliverBetween = Rect2I(x: 104, y: 300, width: 8, height: 80)
        #expect(inkCount(rendered, sliverBetween.offsetBy(dx: shift.dx, dy: shift.dy)) == 0)
        let sliverInUpper = Rect2I(x: 104, y: 250, width: 8, height: 50)
        #expect(inkCount(rendered, sliverInUpper.offsetBy(dx: shift.dx, dy: shift.dy)) == 8 * 50)
        // The text is whole.
        #expect(inkCount(rendered, Rect2I(x: 130, y: 430, width: 600, height: 500).offsetBy(dx: shift.dx, dy: shift.dy)) == 600 * 500)
    }

    @Test("A drawn mark under the rectangle of an erased cluster stays: a rim's rectangle is mostly empty")
    func drawnMarkUnderErasedRectangleStays() throws {
        var bitmap = BinaryBitmap(width: 1000, height: 1200, initialBlack: false)
        let block = Rect2I(x: 100, y: 400, width: 700, height: 600)
        fill(&bitmap, Rect2I(x: 130, y: 430, width: 600, height: 500))
        // An L-shaped rim at the top right, trimmed in pass 2; its rectangle covers a speck and a lone glyph.
        let rim = Rect2I(x: 300, y: 100, width: 500, height: 250)
        fill(&bitmap, Rect2I(x: 300, y: 100, width: 500, height: 8))
        fill(&bitmap, Rect2I(x: 792, y: 100, width: 8, height: 250))
        let speck = Rect2I(x: 500, y: 200, width: 12, height: 11)
        let glyph = Rect2I(x: 600, y: 190, width: 60, height: 40)
        fill(&bitmap, speck)
        fill(&bitmap, glyph)

        let box = Rect2I(x: 100, y: 100, width: 700, height: 900)
        let plan = MarginHarmonizer.PageLayoutPlan(
            pageIndex: 0, side: .recto, tier: .fullBody, wasOutlierTrimmed: true,
            sourceContentBox: box, retainedClusterBoxes: [block],
            rejectedClusterBoxes: [rim, speck, glyph],
            rejectedClusters: [
                .init(box: rim, reason: .widthTrim), .init(box: speck, reason: .speck), .init(box: glyph, reason: .loneGlyph),
            ],
            destinationOrigin: Point2I(x: 50, y: 60), canvasSize: Size2I(width: 1000, height: 1200)
        )
        let rendered = MarginHarmonizer().renderPage(from: bitmap, plan: plan)
        let shift = (dx: 50 - box.minX, dy: 60 - box.minY)
        #expect(inkCount(rendered, speck.offsetBy(dx: shift.dx, dy: shift.dy)) == 12 * 11)
        #expect(inkCount(rendered, glyph.offsetBy(dx: shift.dx, dy: shift.dy)) == 60 * 40)
        // The rim itself is erased.
        #expect(inkCount(rendered, Rect2I(x: 300, y: 100, width: 500, height: 8).offsetBy(dx: shift.dx, dy: shift.dy)) == 0)
    }

    @Test("A plan without reasons erases nothing inside the box")
    func planWithoutReasonsDrawsTheWholeBox() throws {
        var bitmap = BinaryBitmap(width: 400, height: 400, initialBlack: false)
        fill(&bitmap, Rect2I(x: 50, y: 50, width: 200, height: 40))
        fill(&bitmap, Rect2I(x: 300, y: 200, width: 10, height: 10))
        let box = Rect2I(x: 50, y: 50, width: 300, height: 300)
        let plan = MarginHarmonizer.PageLayoutPlan(
            pageIndex: 0, side: .recto, tier: .fullBody, wasOutlierTrimmed: false,
            sourceContentBox: box, retainedClusterBoxes: [Rect2I(x: 50, y: 50, width: 200, height: 40)],
            rejectedClusterBoxes: [Rect2I(x: 300, y: 200, width: 10, height: 10)],
            destinationOrigin: Point2I(x: 50, y: 50), canvasSize: Size2I(width: 400, height: 400)
        )
        let rendered = MarginHarmonizer().renderPage(from: bitmap, plan: plan)
        #expect(inkCount(rendered, Rect2I(x: 300, y: 200, width: 10, height: 10)) == 100)
    }

    // MARK: - Marks at a line end

    @Test("A mark outside the box, level with a line and within 0.2 in of its end, is drawn and leaves the box alone",
          arguments: [70, 100, 118])
    func hangingMarkIsDrawnWithItsLine(gap: Int) throws {
        let plain = textPage()
        var bitmap = textPage()
        let clean = try #require(ContentBoxDetector().detect(in: plain, dpi: 600).contentBox)
        // A full stop hanging past the right edge of the block, and an opening quotation mark before its left edge.
        let stop = Rect2I(x: clean.maxX + gap, y: 713, width: 12, height: 11)
        let quote = Rect2I(x: clean.minX - gap - 10, y: 868, width: 10, height: 14)
        fill(&bitmap, stop)
        fill(&bitmap, quote)

        let result = ContentBoxDetector().detect(in: bitmap, dpi: 600)
        #expect(result.contentBox == clean)
        #expect(Set(result.hangingMarks.map { [$0.minX, $0.minY, $0.maxX, $0.maxY] })
            == Set([stop, quote].map { [$0.minX, $0.minY, $0.maxX, $0.maxY] }))
        #expect(!result.rejectedBoxes.contains(stop) && !result.rejectedBoxes.contains(quote))

        // The layout is that of the page without the marks; the marks are drawn in the margin, where they stand.
        let (plainPlan, _) = try layOutAndRender(plain)
        let (plan, rendered) = try layOutAndRender(bitmap)
        #expect(plan.sourceContentBox == plainPlan.sourceContentBox)
        #expect(plan.destinationOrigin == plainPlan.destinationOrigin && plan.canvasSize == plainPlan.canvasSize)
        #expect(rendered.countBlackPixels() == bitmap.countBlackPixels())
        let shift = (dx: plan.destinationOrigin.x - clean.minX, dy: plan.destinationOrigin.y - clean.minY)
        #expect(inkCount(rendered, stop.offsetBy(dx: shift.dx, dy: shift.dy)) == 12 * 11)
        #expect(inkCount(rendered, quote.offsetBy(dx: shift.dx, dy: shift.dy)) == 10 * 14)
    }

    @Test("Specks do not chain outwards; a blanked page keeps no hanging marks; a mark goes with a trimmed cluster")
    func hangingMarksStayWithinReach() throws {
        var trail = textPage()
        let clean = try #require(ContentBoxDetector().detect(in: trail, dpi: 600).contentBox)
        let first = Rect2I(x: clean.maxX + 70, y: 713, width: 12, height: 11)
        let second = Rect2I(x: clean.maxX + 180, y: 713, width: 12, height: 11)
        fill(&trail, first)
        fill(&trail, second)
        let result = ContentBoxDetector().detect(in: trail, dpi: 600)
        #expect(result.hangingMarks == [first])
        #expect(result.rejectedClusters.first { $0.box == second }?.reason == .speck)
        #expect(result.blanked.hangingMarks.isEmpty)

        let json = try JSONEncoder().encode(result)
        #expect(try JSONDecoder().decode(ContentBoxDetector.DetectionResult.self, from: json) == result)

        // Pass 2 trims a stray cluster: the mark that hung from it goes too, the mark of the body stays.
        let body = ContentBoxDetector.Cluster(exactBounds: Rect2I(x: 220, y: 240, width: 760, height: 1320), foregroundPixels: 175_000)
        // A tall sliver: the trim drops only clusters that are not text-like.
        let stray = ContentBoxDetector.Cluster(exactBounds: Rect2I(x: 1090, y: 600, width: 30, height: 300), foregroundPixels: 6_000)
        let ofBody = Rect2I(x: 150, y: 900, width: 12, height: 11)
        let ofStray = Rect2I(x: 1130, y: 713, width: 12, height: 11)
        let detection = ContentBoxDetector.DetectionResult(
            contentBox: body.exactBounds.union(stray.exactBounds), mainBodyBox: body.exactBounds,
            retainedClusters: [body, stray], rejectedClusters: [], hangingMarks: [ofBody, ofStray], confidence: 1
        )
        let refined = ContentBoxDetector().refineWithCanonicalWidthPrior(detection, canonicalWidth: 760)
        #expect(refined.contentBox == body.exactBounds)
        #expect(refined.hangingMarks == [ofBody])
    }

    @Test("A speck farther from a line end, or level with no line, does not join and does not widen the box")
    func distantSpecksDoNotJoin() throws {
        var bitmap = textPage()
        let clean = try #require(ContentBoxDetector().detect(in: bitmap, dpi: 600).contentBox)
        let far = Rect2I(x: clean.maxX + 160, y: 713, width: 12, height: 11)
        let above = Rect2I(x: 600, y: clean.minY - 90, width: 12, height: 11)
        let below = Rect2I(x: clean.maxX + 40, y: clean.maxY + 60, width: 12, height: 11)
        for rect in [far, above, below] { fill(&bitmap, rect) }

        let result = ContentBoxDetector().detect(in: bitmap, dpi: 600)
        #expect(result.contentBox == clean)
        for rect in [far, above, below] {
            #expect(result.rejectedClusters.first { $0.box == rect }?.reason == .speck)
        }
    }

    // MARK: - Helpers

    /// A page of 1200 × 1800 px: lines of "type" from x = 220 to 980, 24 px tall, every 42 px from y = 280.
    private func textPage(lastLineWidth: Int = 760) -> BinaryBitmap {
        var bitmap = BinaryBitmap(width: 1200, height: 1800, initialBlack: false)
        let lines = Array(stride(from: 280, through: 1456, by: 42))
        for (index, y) in lines.enumerated() {
            let width = index == lines.count - 1 ? lastLineWidth : 760
            var x = 220
            while x < 220 + width {
                fill(&bitmap, Rect2I(x: x, y: y, width: min(12, 220 + width - x), height: 24))
                x += 18
            }
        }
        return bitmap
    }

    private func fill(_ bitmap: inout BinaryBitmap, _ rect: Rect2I) {
        for y in max(0, rect.minY)..<min(bitmap.height, rect.maxY) {
            for x in max(0, rect.minX)..<min(bitmap.width, rect.maxX) { bitmap.setPixel(x: x, y: y, isBlack: true) }
        }
    }

    private func inkCount(_ bitmap: borrowing BinaryBitmap, _ rect: Rect2I) -> Int {
        bitmap.cropped(to: rect).countBlackPixels()
    }

    private func lastInkX(of bitmap: borrowing BinaryBitmap, row: Int) -> Int {
        var last = -1
        for x in 0..<bitmap.width where bitmap.isBlack(x: x, y: row) == true { last = x }
        return last
    }

    /// Detects, lays out as a one-page book and renders.
    private func layOutAndRender(_ bitmap: borrowing BinaryBitmap) throws -> (MarginHarmonizer.PageLayoutPlan, BinaryBitmap) {
        let detection = ContentBoxDetector().detect(in: bitmap, dpi: 600)
        let harmonizer = MarginHarmonizer()
        let model = harmonizer.harmonizeBook(pages: [
            MarginHarmonizer.PageInput(
                pageIndex: 0, side: .recto, pageSize: Size2I(width: bitmap.width, height: bitmap.height), dpi: 600,
                detection: detection
            )
        ])
        let plan = try #require(model.pagePlans.first)
        return (plan, harmonizer.renderPage(from: bitmap, plan: plan))
    }

    /// Black pixels of the source inside the content box that are white on the rendered page, not counting ink
    /// inside a cluster that a rule identified as not print.
    private func missingInk(source: borrowing BinaryBitmap, rendered: borrowing BinaryBitmap, plan: MarginHarmonizer.PageLayoutPlan) -> Int {
        guard let box = plan.sourceContentBox else { return 0 }
        let erased = (plan.rejectedClusters ?? []).filter(\.reason.erasedInsideBox).map(\.box)
        var missing = 0
        for y in box.minY..<box.maxY {
            for x in box.minX..<box.maxX where source.isBlack(x: x, y: y) == true {
                if erased.contains(where: { $0.contains(x: x, y: y) }) { continue }
                let dx = plan.destinationOrigin.x + x - box.minX
                let dy = plan.destinationOrigin.y + y - box.minY
                if rendered.isBlack(x: dx, y: dy) != true { missing += 1 }
            }
        }
        return missing
    }
}

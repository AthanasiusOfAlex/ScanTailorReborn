import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorCLI

/// The loss guard of `reviewFindings`: pages that may have lost printed content are listed under "Pages to check".
///
/// The book is built by hand: six single pages at 600 DPI, a 5 x 8 in text block at (1 in, 1 in) on a 7 x 10 in
/// canvas with 1 in margins all round, and a body core height of 36 px (0.06 in). A cluster is print-sized from
/// 21.6 px to 216 px high and from 14.4 px wide.
@Suite("Pages to check: the loss guard")
struct PageReviewLossTests {
    typealias Cluster = ContentBoxDetector.RejectedCluster
    static let box = Rect2I(x: 600, y: 600, width: 3000, height: 4800)
    static let canvas = Size2I(width: 4200, height: 6000)

    static func page(
        _ index: Int,
        rejected: [Cluster]? = [],
        retained: [Rect2I] = [],
        hanging: [Rect2I]? = nil,
        creaseJoined: [Rect2I]? = nil,
        origin: Point2I = Point2I(x: 600, y: 600),
        box: Rect2I? = box
    ) -> PageProcessingRecord {
        let plan = MarginHarmonizer.PageLayoutPlan(
            pageIndex: index, side: .single, tier: .fullBody, wasOutlierTrimmed: false,
            sourceContentBox: box, retainedClusterBoxes: retained,
            rejectedClusterBoxes: (rejected ?? []).map(\.box), rejectedClusters: rejected, hangingMarkBoxes: hanging,
            creaseJoinedPieceBoxes: creaseJoined, destinationOrigin: origin, canvasSize: canvas
        )
        return PageProcessingRecord(
            outputPageIndex: index, sourcePageIndex: index, splitSide: .single, bookSide: .single,
            skewAngleDegrees: 0, skewConfidence: 1, dewarpApplied: false, dewarpVerticalSagPixels: 0,
            dewarpResidualRMSPixels: 0, tracedLineCount: 0, tracedLines: [], layoutPlan: plan,
            overallConfidence: 1, flaggedLowConfidence: false
        )
    }

    /// A book of six clean pages; `edit` changes them before the manifest is built.
    static func book(
        core: Double? = 36,
        masked: [Int: Double] = [:],
        _ edit: (inout [PageProcessingRecord]) -> Void = { _ in }
    ) -> BookProcessingManifest {
        var pages = (0..<6).map { page($0) }
        edit(&pages)
        let side = RunningHeaderModel.SideSummary(
            side: .single, pageCount: 6, headerPageCount: 0, footerFolioCount: 0, bodyLinePitchPixels: nil,
            bodyCoreHeightPixels: core, headerOffsetPitches: nil, headerHeightRatio: nil, hasRunningHeaders: false
        )
        let geometry = masked.map { index, fraction in
            SourcePageGeometryRecord(
                sourcePageIndex: index, rasterSize: canvas, detection: nil, rectified: false, plan: nil,
                deskMask: DeskMaskResult(mode: .full, maskedFraction: fraction)
            )
        }
        return BookProcessingManifest(
            processingDPI: 600, outputDPI: 600, canonicalCanvasSizeAtProcessingDPI: canvas,
            versoCanonicalFrame: box, rectoCanonicalFrame: box, sourcePageSplits: [], pages: pages,
            sourcePageGeometry: geometry, runningHeaderModel: RunningHeaderModel(sides: [side])
        )
    }

    static func findings(_ manifest: BookProcessingManifest) -> [ScanTailorCLI.PageReviewFinding] {
        ScanTailorCLI.reviewFindings(manifest)
    }

    /// The finding for output page 3 (index 2), the page the tests change.
    static func third(_ manifest: BookProcessingManifest) -> ScanTailorCLI.PageReviewFinding? {
        findings(manifest).first { $0.page == 3 }
    }

    static func text(_ finding: ScanTailorCLI.PageReviewFinding?) -> String {
        finding.map { ($0.reasons + [$0.suggestion ?? ""]).joined(separator: " | ") } ?? "no finding"
    }

    /// A piece of a header above the box: 0.83 x 0.15 in.
    static let above = Rect2I(x: 1500, y: 450, width: 500, height: 90)

    @Test("filled: a page whose small shapes filled in, where they were not opened")
    func filledShapes() throws {
        func listed(_ filled: Int, of pieces: Int, isOpen: Bool = false) -> ScanTailorCLI.PageReviewFinding? {
            Self.third(Self.book {
                $0[2].openings = PageOpenings(census: .init(filledOpenings: filled, pieces: pieces), isOpen: isOpen)
            })
        }
        let finding = try #require(listed(45, of: 1000))
        #expect(finding.lossKinds == ["filled"])
        #expect(Self.text(finding).contains("small shapes are filled in on this page"), "\(Self.text(finding))")
        #expect(Self.text(finding).contains("about 45 ") && Self.text(finding).contains("45 for every 1000 pieces") && Self.text(finding).contains("--open-counters on"))
        #expect(finding.suggestion == nil)
        #expect(listed(9, of: 1000) == nil)
        #expect(listed(10, of: 1000) != nil)
        // Few in number, on a page with next to no type.
        #expect(listed(4, of: 60) == nil)
        #expect(Self.text(finding).contains("it redraws the whole book"))
        // On a page with little type the count says it, not a rate.
        let short = try #require(listed(5, of: 121))
        #expect(Self.text(short).contains("a stamp or a title may be the cause") && !Self.text(short).contains("for every 1000"), "\(Self.text(short))")
        // An opened page, with a manifest that does not say what stayed filled.
        #expect(listed(400, of: 1000, isOpen: true) == nil)
    }

    @Test("filled: a page whose small shapes stayed filled although the book was opened")
    func stayedFilled() throws {
        func listed(_ still: Int, of pieces: Int) -> ScanTailorCLI.PageReviewFinding? {
            Self.third(Self.book {
                $0[2].openings = PageOpenings(census: .init(filledOpenings: 400, pieces: pieces), isOpen: true, stillFilled: still)
            })
        }
        let finding = try #require(listed(220, of: 2000)), text = Self.text(finding)
        #expect(finding.lossKinds == ["filled"])
        #expect(text.contains("stayed filled in on this page, although the book was opened: about 220 ") && text.contains("110 for every 1000 pieces"), "\(text)")
        #expect(text.contains("compare the figures and the small letters with the scan") && !text.contains("--open-counters"))
        #expect(listed(190, of: 2000) == nil && listed(4, of: 60) == nil)
    }

    @Test("filled: in a soft book throughout only the pages well above its median are listed, and the summary has the total")
    func stayedFilledInASoftBook() throws {
        let still = [107, 96, 110, 104, 190, 126]
        let book = Self.book {
            for i in $0.indices { $0[i].openings = PageOpenings(census: .init(filledOpenings: 300, pieces: 1000), isOpen: true, stillFilled: still[i]) }
        }
        let listed = ScanTailorCLI.reviewFindings(book).filter { $0.lossKinds.contains("filled") }
        #expect(listed.map(\.page) == [5], "\(listed)")
        var opened = book
        opened.counterOpening = CounterOpeningReport(mode: .auto, isOpen: true, medianPerThousand: 300, pagesMeasured: 6)
        #expect(ScanTailorCLI.formatOpeningLine(opened)?.contains("About 733 of 1800 filled-in shapes stayed filled, on 6 pages.") == true)
    }

    @Test("apart: a page where letters came apart when it was opened")
    func piecesApart() throws {
        func listed(_ apart: Int?, of pieces: Int) -> ScanTailorCLI.PageReviewFinding? {
            Self.third(Self.book {
                $0[2].openings = PageOpenings(census: .init(filledOpenings: 400, pieces: pieces), isOpen: true, piecesApart: apart)
            })
        }
        let finding = try #require(listed(37, of: 1200))
        #expect(finding.lossKinds == ["apart"])
        #expect(Self.text(finding).contains("37 of 1200 pieces of type came apart") && Self.text(finding).contains("--open-counters off"),
                "\(Self.text(finding))")
        #expect(listed(30, of: 1000) != nil && listed(29, of: 1000) == nil && listed(nil, of: 1000) == nil)
        #expect(listed(7, of: 60) == nil)
    }

    @Test("solid: words that are bars of ink")
    func solidWords() throws {
        func listed(_ words: [Rect2I]?) -> ScanTailorCLI.PageReviewFinding? {
            Self.third(Self.book {
                $0[2].openings = PageOpenings(census: .init(filledOpenings: 400, pieces: 1000), isOpen: true, solidWords: words)
            })
        }
        #expect(listed(nil) == nil && listed([]) == nil)
        let one = try #require(listed([Rect2I(x: 900, y: 1200, width: 240, height: 48)]))
        #expect(one.lossKinds == ["solid"])
        // The page is drawn with its box where it lay on the scan.
        #expect(Self.text(one).contains("1 word or bar is solid ink (0.40 x 0.08 in, 1.50 in from the left and 2.00 in from the top of the page)"),
                "\(Self.text(one))")
        let two = try #require(listed([Rect2I(x: 900, y: 1200, width: 240, height: 48), Rect2I(x: 900, y: 2400, width: 360, height: 48)]))
        #expect(Self.text(two).contains("2 words or bars are solid ink (largest 0.60 x 0.08 in"), "\(Self.text(two))")
    }

    @Test("a clean book has nothing to check")
    func cleanBook() {
        #expect(Self.findings(Self.book()).isEmpty, "\(Self.findings(Self.book()))")
    }

    @Test("outside: print-sized ink left out of the box is reported with its side and size; a shorter piece is not")
    func outside() throws {
        let m = Self.book { $0[2] = Self.page(2, rejected: [Cluster(box: Self.above, reason: .notHeaderOrFooter)]) }
        let f = try #require(Self.third(m))
        #expect(f.lossKinds == ["outside"])
        #expect(f.reasons.contains("ink left out of the box and not drawn: 1 piece above (largest 0.83 x 0.15 in); "
            + "a running header, a folio or a caption may be missing"), "\(Self.text(f))")

        let short = Rect2I(x: 1500, y: 450, width: 500, height: 21)
        #expect(Self.findings(Self.book { $0[2] = Self.page(2, rejected: [Cluster(box: short, reason: .notHeaderOrFooter)]) }).isEmpty)
    }

    @Test("outside: pieces at the side name side notes; pieces above and at the side name both")
    func outsideHints() throws {
        let right = Rect2I(x: 3700, y: 2000, width: 100, height: 40)
        let left = Rect2I(x: 300, y: 2000, width: 100, height: 40)
        let sideOnly = try #require(Self.third(Self.book {
            $0[2] = Self.page(2, rejected: [Cluster(box: right, reason: .outerEdge), Cluster(box: left, reason: .outerEdge),
                                            Cluster(box: right.offsetBy(dx: 0, dy: 100), reason: .outerEdge)])
        }))
        #expect(Self.text(sideOnly).contains("1 piece left, 2 pieces right (largest 0.17 x 0.07 in); side notes, numbers or line ends may be missing"),
                "\(Self.text(sideOnly))")
        let mixed = try #require(Self.third(Self.book {
            $0[2] = Self.page(2, rejected: [Cluster(box: right, reason: .outerEdge), Cluster(box: Self.above, reason: .notHeaderOrFooter)])
        }))
        #expect(Self.text(mixed).contains("1 piece above, 1 piece right (largest 0.83 x 0.15 in); a header, a folio, side notes or line ends may be missing"),
                "\(Self.text(mixed))")
    }

    @Test("trim: a text-sized piece cut off by the width trim is reported at its side; a thinner one is not")
    func trim() throws {
        let cut = Rect2I(x: 3400, y: 2000, width: 600, height: 60)
        let f = try #require(Self.third(Self.book { $0[2] = Self.page(2, rejected: [Cluster(box: cut, reason: .widthTrim)]) }))
        #expect(f.lossKinds == ["trim"])
        #expect(f.reasons.contains("the box was trimmed to the book's text width: 1 text-sized piece cut off at the right "
            + "(largest 1.00 x 0.10 in); it was taken for a rim, a rule or line art, and print joined to it (a folio, a line end) may be missing"), "\(Self.text(f))")

        let thin = Rect2I(x: 3590, y: 2000, width: 14, height: 60)
        #expect(Self.findings(Self.book { $0[2] = Self.page(2, rejected: [Cluster(box: thin, reason: .widthTrim)]) }).isEmpty)
    }

    @Test("erased: a print-sized piece erased inside the box is reported with its place; one under a retained box is not")
    func erased() throws {
        let piece = Rect2I(x: 3000, y: 1950, width: 216, height: 48)
        let f = try #require(Self.third(Self.book { $0[2] = Self.page(2, rejected: [Cluster(box: piece, reason: .marginOutlier)]) }))
        #expect(f.lossKinds == ["erased"])
        #expect(f.reasons.contains("1 text-sized piece erased inside the box (largest 0.36 x 0.08 in, 4.00 in from its left edge, "
            + "2.25 in from its top); a side note, a number or a word may be missing"), "\(Self.text(f))")
        #expect(f.suggestion?.contains("(current box; correct it after looking at the page)") == true, "\(Self.text(f))")

        let covered = Self.book {
            $0[2] = Self.page(2, rejected: [Cluster(box: piece, reason: .marginOutlier)], retained: [Rect2I(x: 2900, y: 1900, width: 400, height: 200)])
        }
        #expect(Self.findings(covered).isEmpty)
    }

    @Test("gutter: three gutter fragments of text-line height level with the box are reported; two are not")
    func gutter() throws {
        // The box ends at x = 3600; the pieces stand beyond it.
        let strips = (0..<3).map { Cluster(box: Rect2I(x: 3610, y: 1000 + 100 * $0, width: 50, height: 40), reason: .gutterStrip) }
        let f = try #require(Self.third(Self.book { $0[2] = Self.page(2, rejected: strips) }))
        #expect(f.lossKinds == ["gutter"])
        #expect(f.reasons.contains("3 pieces of ink the height of a text line left out of the box in the gutter strip, at its right edge; "
                + "line ends or line starts may be missing"),
                "\(Self.text(f))")

        #expect(Self.findings(Self.book { $0[2] = Self.page(2, rejected: Array(strips.prefix(2))) }).isEmpty)
        // Inside the box they are drawn: nothing to report.
        let insideBox = strips.map { Cluster(box: $0.box.offsetBy(dx: -60, dy: 0), reason: .gutterStrip) }
        #expect(Self.findings(Self.book { $0[2] = Self.page(2, rejected: insideBox) }).isEmpty)
        let belowBox = strips.map { Cluster(box: $0.box.offsetBy(dx: 0, dy: 4500), reason: .gutterStrip) }
        #expect(Self.findings(Self.book { $0[2] = Self.page(2, rejected: belowBox) }).isEmpty)
    }

    @Test("crease: three pieces of print freed from the crease level with the box are reported with the edge; two are not")
    func crease() throws {
        // Letters joined to a crease at the left edge of the box (x = 600), freed when its spine was erased.
        let pieces = (0..<3).map { Rect2I(x: 600, y: 1000 + 100 * $0, width: 30, height: 40) }
        let f = try #require(Self.third(Self.book { $0[2] = Self.page(2, creaseJoined: pieces) }))
        #expect(f.lossKinds == ["crease"])
        #expect(f.reasons.contains("3 pieces of print were joined to the crease at the gutter, at the left edge of the box; "
            + "the letters beside it may be shaved"), "\(Self.text(f))")

        #expect(Self.findings(Self.book { $0[2] = Self.page(2, creaseJoined: Array(pieces.prefix(2))) }).isEmpty)
        // Below the box they are not level with it.
        let below = pieces.map { $0.offsetBy(dx: 0, dy: 4500) }
        #expect(Self.findings(Self.book { $0[2] = Self.page(2, creaseJoined: below) }).isEmpty)
        let right = pieces.map { $0.offsetBy(dx: 2980, dy: 0) }
        #expect(Self.third(Self.book { $0[2] = Self.page(2, creaseJoined: right) })?.reasons
            .contains { $0.contains("at the right edge of the box") } == true)
        // A page without the field (a plan written before it existed) gives nothing.
        #expect(Self.findings(Self.book { $0[2] = Self.page(2, creaseJoined: nil) }).isEmpty)
    }

    @Test("overflow: a box past the canvas by more than 0.01 in is reported with the side; 6 px past is only flush")
    func overflow() throws {
        let f = try #require(Self.third(Self.book { $0[2] = Self.page(2, origin: Point2I(x: 1542, y: 600)) }))
        #expect(f.lossKinds == ["overflow"])
        #expect(f.reasons.contains("box overflows the canvas at the right (0.57 in): what lies past the page edge is cut off"), "\(Self.text(f))")
        #expect(!f.reasons.contains("box overflows the canvas"))
        #expect(f.suggestion?.contains("(current box; correct it after looking at the page)") == true)

        let both = try #require(Self.third(Self.book { $0[2] = Self.page(2, origin: Point2I(x: 1542, y: -100)) }))
        #expect(both.reasons.contains("box overflows the canvas at the top and right (0.57 in): what lies past the page edge is cut off"),
                "\(Self.text(both))")

        let just = try #require(Self.third(Self.book { $0[2] = Self.page(2, origin: Point2I(x: 1206, y: 600)) }))
        #expect(just.lossKinds == ["flush"])
    }

    @Test("flush: a margin of 2 px is reported with the side; 3 px at a side is not (head and foot: see rule F1)")
    func flush() throws {
        let f = try #require(Self.third(Self.book { $0[2] = Self.page(2, origin: Point2I(x: 600, y: 1198)) }))
        #expect(f.lossKinds == ["flush"])
        #expect(f.reasons.contains("the text block touches the bottom edge of the page: it may have been pushed in to fit"), "\(Self.text(f))")
        #expect(Self.findings(Self.book { $0[2] = Self.page(2, origin: Point2I(x: 1197, y: 600)) }).isEmpty)
    }

    @Test("hang: a mark at a line end drawn past the canvas is reported; one that ends on the edge is not")
    func hang() throws {
        let f = try #require(Self.third(Self.book { $0[2] = Self.page(2, hanging: [Rect2I(x: 4180, y: 2000, width: 30, height: 40)]) }))
        #expect(f.lossKinds == ["hang"])
        #expect(f.reasons.contains("1 mark at a line end falls off the page"), "\(Self.text(f))")
        #expect(f.suggestion == nil)
        let two = try #require(Self.third(Self.book {
            $0[2] = Self.page(2, hanging: [Rect2I(x: 4180, y: 2000, width: 30, height: 40), Rect2I(x: 4180, y: 2100, width: 30, height: 40)])
        }))
        #expect(two.reasons.contains("2 marks at a line end fall off the page"), "\(Self.text(two))")
        #expect(Self.findings(Self.book { $0[2] = Self.page(2, hanging: [Rect2I(x: 4170, y: 2000, width: 30, height: 40)]) }).isEmpty)
    }

    @Test("desk: a desk mask over 55 % of the scan is reported; 54 % is not")
    func desk() throws {
        let f = try #require(Self.third(Self.book(masked: [2: 0.74])))
        #expect(f.lossKinds == ["desk"])
        #expect(f.reasons.contains("the desk mask removed 74 % of the scan: print may have been masked with the desk"), "\(Self.text(f))")
        #expect(f.suggestion == nil)
        #expect(Self.third(Self.book(masked: [2: 0.55]))?.lossKinds == ["desk"])
        #expect(Self.findings(Self.book(masked: [2: 0.54])).isEmpty)
    }

    @Test("stamps: a box within 1 px on exactly 3 other pages is not reported; on 2 other pages, or 2 px apart, it is")
    func stamps() {
        let stamp = { (dx: Int) in Cluster(box: Self.above.offsetBy(dx: dx, dy: -dx), reason: .notHeaderOrFooter) }
        let four = Self.book { pages in for i in 0..<4 { pages[i] = Self.page(i, rejected: [stamp(i % 2)]) } }
        #expect(Self.findings(four).isEmpty, "\(Self.findings(four))")
        let three = Self.book { pages in for i in 0..<3 { pages[i] = Self.page(i, rejected: [stamp(0)]) } }
        #expect(Self.findings(three).map(\.page) == [1, 2, 3])
        #expect(Self.findings(three).allSatisfy { $0.lossKinds == ["outside"] })
        let apart = Self.book { pages in for i in 0..<4 { pages[i] = Self.page(i, rejected: [stamp(2 * i)]) } }
        #expect(Self.findings(apart).map(\.page) == [1, 2, 3, 4])
    }

    @Test("recurring marks: what the stamp rule hides is summed up in one line and does not make a finding")
    func recurringMarks() throws {
        let stamp = Cluster(box: Self.above, reason: .notHeaderOrFooter)
        let small = Cluster(box: Rect2I(x: 3700, y: 2000, width: 40, height: 40), reason: .outerEdge)
        let m = Self.book { pages in for i in [0, 1, 2, 4] { pages[i] = Self.page(i, rejected: [stamp, small]) } }
        #expect(Self.findings(m).isEmpty, "\(Self.findings(m))")
        let marks = try #require(ScanTailorCLI.recurringMarks(m))
        #expect(marks.count == 2 && marks.pages == [1, 2, 3, 5] && marks.largest == Self.above, "\(marks)")
        let line = ScanTailorCLI.formatRecurringMarks(marks)
        #expect(line == "Recurring marks not drawn (taken for stamps): 2 marks, each at the same place on 4 or more pages "
            + "(pages 1-3, 5); the largest 0.83 x 0.15 in, 2.50 in from the left and 0.75 in from the top of the scan. "
            + "If one of them is print, set contentBox on those pages.", "\(line ?? "nil")")
        #expect(ScanTailorCLI.formatPageTable(m).contains("Recurring marks not drawn (taken for stamps): 2 marks"))

        // Specks that recur are not print-sized: nothing to say.
        let speckSized = Cluster(box: Rect2I(x: 3700, y: 2000, width: 10, height: 10), reason: .outerEdge)
        let quiet = Self.book { pages in for i in 0..<4 { pages[i] = Self.page(i, rejected: [speckSized]) } }
        #expect(ScanTailorCLI.recurringMarks(quiet) == nil)
        #expect(ScanTailorCLI.formatRecurringMarks(nil) == nil)
        #expect(!ScanTailorCLI.formatPageTable(quiet).contains("Recurring marks"))
    }

    @Test("blank: a page drawn blank with print-sized ink on it is reported; a speck or a stamp is not")
    func blank() throws {
        let ink = Rect2I(x: 1000, y: 1000, width: 720, height: 240)
        let f = try #require(Self.third(Self.book {
            $0[2] = Self.page(2, rejected: [Cluster(box: ink, reason: .blankPage), Cluster(box: Self.above, reason: .blankPage)], box: nil)
        }))
        #expect(f.lossKinds == ["blank"])
        #expect(f.reasons == ["the page is drawn blank, but 2 print-sized pieces of ink were found on it (largest 1.20 x 0.40 in); "
            + "print may be missing"], "\(Self.text(f))")
        #expect(f.suggestion == nil)
        let desk = try #require(Self.third(Self.book(masked: [2: 0.6]) { $0[2] = Self.page(2, rejected: [Cluster(box: ink, reason: .blankPage)], box: nil) }))
        #expect(desk.lossKinds == ["desk", "blank"])
        #expect(desk.reasons.last?.hasPrefix("the page is drawn blank, but 1 print-sized piece of ink was found on it") == true, "\(Self.text(desk))")

        #expect(Self.findings(Self.book { $0[2] = Self.page(2, rejected: [Cluster(box: ink, reason: .speck)], box: nil) }).isEmpty)
        let stamped = Self.book { pages in
            for i in 0..<3 { pages[i] = Self.page(i, rejected: [Cluster(box: ink, reason: .notHeaderOrFooter)]) }
            pages[3] = Self.page(3, rejected: [Cluster(box: ink, reason: .blankPage)], box: nil)
        }
        #expect(Self.findings(stamped).allSatisfy { !$0.lossKinds.contains("blank") }, "\(Self.findings(stamped))")
    }

    @Test("a block taller than 6 core heights is print-sized from 2.5 core heights wide")
    func tallBlock() throws {
        let wide = Rect2I(x: 3700, y: 1000, width: 90, height: 600)
        #expect(Self.third(Self.book { $0[2] = Self.page(2, rejected: [Cluster(box: wide, reason: .isolatedColumn)]) })?.lossKinds == ["outside"])
        let narrow = Rect2I(x: 3700, y: 1000, width: 89, height: 600)
        #expect(Self.findings(Self.book { $0[2] = Self.page(2, rejected: [Cluster(box: narrow, reason: .isolatedColumn)]) }).isEmpty)
    }

    @Test("erased: a lone glyph under the rectangle of an erased cluster is drawn and does not count")
    func loneGlyphUnderEraser() throws {
        let glyph = Cluster(box: Rect2I(x: 2000, y: 2000, width: 100, height: 40), reason: .loneGlyph)
        // A speck-sized smudge whose rectangle crosses the glyph: the renderer blanks the smudge and keeps the glyph.
        let smudge = Cluster(box: Rect2I(x: 2090, y: 2030, width: 10, height: 10), reason: .marginOutlier)
        #expect(Self.findings(Self.book { $0[2] = Self.page(2, rejected: [glyph, smudge]) }).isEmpty)
        #expect(Self.findings(Self.book { $0[2] = Self.page(2, rejected: [glyph]) }).isEmpty)
    }

    @Test("outside: a piece is on the side of the box it sticks out of most, so a header across the top edge is above")
    func outsideSideByOverhang() throws {
        let header = Rect2I(x: 1500, y: 560, width: 500, height: 90)
        let f = try #require(Self.third(Self.book { $0[2] = Self.page(2, rejected: [Cluster(box: header, reason: .notHeaderOrFooter)]) }))
        #expect(f.reasons.contains { $0.contains("1 piece above (largest") && $0.hasSuffix("a running header, a folio or a caption may be missing") },
                "\(Self.text(f))")
        let corner = Rect2I(x: 3550, y: 580, width: 250, height: 60)
        let g = try #require(Self.third(Self.book { $0[2] = Self.page(2, rejected: [Cluster(box: corner, reason: .outerEdge)]) }))
        #expect(g.reasons.contains { $0.contains("1 piece right (largest") }, "\(Self.text(g))")
        let tie = Rect2I(x: 3550, y: 550, width: 100, height: 60)
        let h = try #require(Self.third(Self.book { $0[2] = Self.page(2, rejected: [Cluster(box: tie, reason: .outerEdge)]) }))
        #expect(h.reasons.contains { $0.contains("1 piece above (largest") }, "\(Self.text(h))")
    }

    @Test("specks and lone glyphs inside the box are not reported")
    func specksAndLoneGlyphs() {
        let speck = Self.book { $0[2] = Self.page(2, rejected: [Cluster(box: Rect2I(x: 1500, y: 1000, width: 500, height: 90), reason: .speck)]) }
        #expect(Self.findings(speck).isEmpty)
        let glyph = Self.book { $0[2] = Self.page(2, rejected: [Cluster(box: Rect2I(x: 600, y: 600, width: 60, height: 60), reason: .loneGlyph)]) }
        #expect(Self.findings(glyph).isEmpty)
    }

    @Test("a manual box silences the cluster kinds but not overflow, and gets no suggestion")
    func manualBox() throws {
        let m = Self.book {
            var record = Self.page(2, rejected: [Cluster(box: Self.above, reason: .notHeaderOrFooter)], origin: Point2I(x: 1542, y: 600))
            record.manualOverride = PageManualOverride(overrideContentBox: Self.box)
            $0[2] = record
        }
        let f = try #require(Self.third(m))
        #expect(f.lossKinds == ["overflow"])
        #expect(f.suggestion == nil)
    }

    @Test("outside and trim widen the suggested box to the ink left out")
    func widenedSuggestion() throws {
        let cut = Rect2I(x: 3400, y: 2000, width: 600, height: 60)
        let f = try #require(Self.third(Self.book {
            $0[2] = Self.page(2, rejected: [Cluster(box: Self.above, reason: .notHeaderOrFooter), Cluster(box: cut, reason: .widthTrim)])
        }))
        #expect(f.lossKinds == ["outside", "trim"])
        #expect(f.suggestion == "\"s3\": { \"contentBox\": { \"rect\": [\"1.00in\", \"0.75in\", \"6.67in\", \"9.00in\"] } }  "
            + "(the box widened to take in the ink left out; check it against the page)", "\(Self.text(f))")
    }

    @Test("an old manifest without rejection reasons yields no cluster kinds")
    func oldManifest() throws {
        let m = Self.book {
            var record = Self.page(2, rejected: nil, origin: Point2I(x: 1542, y: 600))
            record.layoutPlan = MarginHarmonizer.PageLayoutPlan(
                pageIndex: 2, side: .single, tier: .fullBody, wasOutlierTrimmed: false, sourceContentBox: Self.box,
                retainedClusterBoxes: [], rejectedClusterBoxes: [Self.above], destinationOrigin: Point2I(x: 1542, y: 600), canvasSize: Self.canvas
            )
            $0[2] = record
        }
        #expect(Self.third(m)?.lossKinds == ["overflow"])
    }

    @Test("a box larger than the book's page that got a page of its own is listed, with no loss kind")
    func ownCanvas() throws {
        let tall = Rect2I(x: 600, y: 100, width: 3000, height: 6300)
        let m = Self.book {
            var record = Self.page(2, box: tall)
            record.layoutPlan.canvasSize = Size2I(width: 4200, height: 6300 + 1200)
            record.layoutPlan.ownCanvasReason = MarginHarmonizer.PageLayoutPlan.boxLargerThanCanvas
            $0[2] = record
        }
        let f = try #require(Self.third(m))
        #expect(f.lossKinds.isEmpty, "\(Self.text(f))")
        #expect(f.reasons.contains("box larger than the book's page (5.00 x 10.50 in against 7.00 x 10.00 in): the page got a page "
            + "of its own (7.00 x 12.50 in); check that the box holds only print"), "\(Self.text(f))")
        #expect(f.suggestion?.contains("(current box; correct it after looking at the page)") == true, "\(Self.text(f))")
    }

    @Test("a lone stroke beside the box, narrower than print-sized, that the marginal rule took for a sliver is listed")
    func loneStrokeIsListed() throws {
        let stroke = Rect2I(x: 3700, y: 2000, width: 9, height: 50)
        let cluster = ContentBoxDetector.Cluster(
            exactBounds: stroke, foregroundPixels: 400, largestComponentPixels: 400, pieceCount: 1, pieceHeight: 50, pieceWidth: 9)
        let f = try #require(Self.third(Self.book {
            $0[2] = Self.page(2, rejected: [Cluster(box: stroke, reason: .marginOutlier, cluster: cluster, passesPositionalTests: true)])
        }))
        #expect(f.lossKinds == ["outside"], "\(Self.text(f))")
    }

    @Test("a box wider than the book's only by its side notes is not listed as wide")
    func sideNotesDoNotMakeTheBoxWide() throws {
        let wide = Rect2I(x: 600, y: 600, width: 3450, height: 4800)
        let text = Rect2I(x: 600, y: 600, width: 3000, height: 4800)
        let note = Rect2I(x: 3780, y: 1200, width: 270, height: 150)
        let m = Self.book {
            $0[2] = Self.page(2, retained: [text, note], box: wide)
            $0[2].layoutPlan.marginaliaBoxes = [note]
        }
        #expect(Self.third(m) == nil)
    }

    @Test("a box wider than the book's (as the width trim now leaves a page with text beside the block) is listed as wide")
    func wideBoxAfterTrim() throws {
        let wide = Rect2I(x: 600, y: 600, width: 3450, height: 4800)
        let f = try #require(Self.third(Self.book { $0[2] = Self.page(2, box: wide) }))
        #expect(f.lossKinds.isEmpty, "\(Self.text(f))")
        #expect(f.reasons == ["box 5.75 in wide (typical 5.00)"], "\(Self.text(f))")
        #expect(f.suggestion?.contains("(current box; correct it after looking at the page)") == true, "\(Self.text(f))")
    }

    @Test("trim: a tall sliver trimmed in pass 2 (a paper-edge line) is not reported; a trimmed block is")
    func trimmedSliverIsNotReported() throws {
        let sliver = Cluster(box: Rect2I(x: 3700, y: 700, width: 500, height: 4500), reason: .widthTrim)
        #expect(Self.findings(Self.book { $0[2] = Self.page(2, rejected: [sliver]) }).isEmpty)
        let block = Cluster(box: Rect2I(x: 3700, y: 700, width: 500, height: 600), reason: .widthTrim)
        #expect(Self.third(Self.book { $0[2] = Self.page(2, rejected: [block]) })?.lossKinds == ["trim"])
    }

    @Test("erased: a blot only partly under the rectangle of a rule's chain is erased, and the page is listed (finding 1.2)")
    func partlyUnderARuleChainIsListed() throws {
        // The page of `PrintedRuleTests.chainRectangleStaysDrawn` with a running head above, and the blot 27 px out of
        // the chain's rectangle (which starts at the rule across, x = 707): it stays a margin smudge and is erased.
        let helpers = PrintedRuleTests()
        var scan = BinaryBitmap(width: 3000, height: 4200, initialBlack: false)
        for i in 0..<44 { helpers.glyphs(&scan, x: 1300, y: helpers.lineY(i), width: 1400) }
        helpers.glyphs(&scan, x: 600, y: 300, width: 600)
        helpers.fill(&scan, Rect2I(x: 1267, y: helpers.lineY(0), width: 3, height: helpers.lineY(43) + 40 - helpers.lineY(0)))
        helpers.fill(&scan, Rect2I(x: 707, y: helpers.lineY(0), width: 550, height: 4))
        let blot = Rect2I(x: 680, y: helpers.lineY(20), width: 40, height: 44)
        helpers.fill(&scan, blot)

        let detection = ContentBoxDetector().detect(in: scan, dpi: 600)
        let rejected = try #require(detection.rejectedClusters.first { $0.box == blot })
        #expect(rejected.reason.erasedInsideBox, "the blot is erased (\(rejected.reason))")
        let retained = detection.retainedClusters.map(\.exactBounds)
        #expect(!retained.contains { $0.intersection(blot) == blot })
        let box = try #require(detection.contentBox)
        #expect(box.intersection(blot) == blot, "the head line puts the blot inside the box \(box)")
        let m = Self.book {
            $0[2] = Self.page(2, rejected: detection.rejectedClusters, retained: retained, box: box)
        }
        let finding = try #require(Self.third(m))
        #expect(finding.lossKinds == ["erased"], "\(Self.text(finding))")
    }

    @Test("the body core height falls back to 0.06 in when it is out of range")
    func coreHeightFallback() throws {
        let piece = Rect2I(x: 1500, y: 450, width: 500, height: 30)
        let m = Self.book(core: 200) { $0[2] = Self.page(2, rejected: [Cluster(box: piece, reason: .notHeaderOrFooter)]) }
        #expect(Self.third(m)?.lossKinds == ["outside"])
        let typical = Self.book(core: 60) { $0[2] = Self.page(2, rejected: [Cluster(box: piece, reason: .notHeaderOrFooter)]) }
        #expect(Self.findings(typical).isEmpty)
    }

    @Test("the review text suggests the current box without asking to tighten it, and old findings still decode")
    func reviewText() throws {
        let m = Self.book { $0[2] = Self.page(2, origin: Point2I(x: 1542, y: 600)) }
        let text = ScanTailorCLI.formatReview(Self.findings(m))
        #expect(text.contains("page 3 (s3)") && !text.contains("tighten"), "\(text)")

        let old = Data(#"{"page": 4, "scan": "s4", "reasons": ["box touches the top edge of the scan"]}"#.utf8)
        let decoded = try JSONDecoder().decode(ScanTailorCLI.PageReviewFinding.self, from: old)
        #expect(decoded.lossKinds.isEmpty && decoded.page == 4)
    }
}

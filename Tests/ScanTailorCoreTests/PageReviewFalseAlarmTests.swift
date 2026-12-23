import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorCLI

/// False alarms of "Pages to check" (session 7, from the diagnosis of `fix-s6c`), each with neighbouring cases that
/// must still be listed. The book is the one of ``PageReviewLossTests``: six pages at 600 dpi, a box of 3000 x 4800 px
/// at (600, 600), a body core height of 36 px.
@Suite("Pages to check: false alarms")
struct PageReviewFalseAlarmTests {
    typealias L = PageReviewLossTests
    typealias Cluster = ContentBoxDetector.RejectedCluster

    // MARK: Leaf edges

    /// A rejected cluster whose connected components have the median size `pw` x `ph` px and fill `fill` of its box.
    static func pieces(
        _ box: Rect2I, _ n: Int, _ pw: Int, _ ph: Int, fill: Double = 0.1, reason: ContentBoxDetector.RejectionReason = .isolatedColumn
    ) -> Cluster {
        let ink = Int((fill * Double(box.area)).rounded())
        return Cluster(box: box, reason: reason, cluster: ContentBoxDetector.Cluster(
            exactBounds: box, foregroundPixels: ink, largestComponentPixels: ink / max(1, n), pieceCount: n, pieceHeight: ph, pieceWidth: pw))
    }

    static func book(_ clusters: [Cluster], zones: ContentBoxDetector.MarginaliaModel? = nil) -> BookProcessingManifest {
        var manifest = L.book { $0[2] = L.page(2, rejected: clusters) }
        manifest.marginaliaModel = zones
        return manifest
    }

    static func listed(_ cluster: Cluster, zones: ContentBoxDetector.MarginaliaModel? = nil) -> Bool {
        L.third(book([cluster], zones: zones))?.lossKinds == ["outside"]
    }

    /// 0.17 x 1.67 in, 0.17 in right of the box and level with it.
    static let column = Rect2I(x: 3700, y: 1000, width: 100, height: 1000)

    @Test("leaf edges: hairlines beside the box are listed: a marginal number may be fused with one (review-a 1.3)")
    func hairlines() throws {
        // A printed "12" (two figures of 25 x 45 px) fused with one hairline of 6 x 1000 px: the hairline outweighs the
        // figures in the median piece.
        let number = Self.pieces(Rect2I(x: 3700, y: 1400, width: 120, height: 1000), 3, 6, 1000, fill: 5900.0 / 120_000)
        #expect(Self.listed(number))
        #expect(try #require(L.third(Self.book([number]))).reasons.joined().contains("1 piece right (largest 0.20 x 1.67 in); side notes, numbers"))
        #expect(Self.listed(Self.pieces(Self.column, 3, 6, 150)))
        #expect(Self.listed(Self.pieces(Self.column.offsetBy(dx: -3500, dy: 0), 1, 7, 1000, fill: 0.07)), "a lone hairline")
        #expect(Self.listed(Self.pieces(Self.column, 19, 6, 400)), "one piece short of a stack")
    }

    @Test("leaf edges: a stack of 20 or more thin streaks beside the box is not listed; fewer, wider, shorter or fuller ones are")
    func stackOfStreaks() {
        #expect(L.findings(Self.book([Self.pieces(Self.column, 20, 14, 140, fill: 0.2)])).isEmpty)
        #expect(Self.listed(Self.pieces(Self.column, 19, 14, 140, fill: 0.2)))
        #expect(Self.listed(Self.pieces(Self.column, 20, 19, 190, fill: 0.2)))
        #expect(Self.listed(Self.pieces(Self.column, 20, 14, 139, fill: 0.2)))
        #expect(Self.listed(Self.pieces(Self.column, 20, 14, 140, fill: 0.21)))
    }

    @Test("leaf edges: a glyph-sized piece, a lone small 1, and a cluster without piece statistics are still listed")
    func glyphsBesideTheBox() {
        #expect(Self.listed(Self.pieces(Rect2I(x: 3700, y: 2000, width: 90, height: 40), 3, 25, 38, fill: 0.3)))
        #expect(Self.listed(Self.pieces(Rect2I(x: 3700, y: 2000, width: 20, height: 45), 1, 7, 45, fill: 0.3)), "a lone thin 1 of small type")
        #expect(Self.listed(Cluster(box: Self.column, reason: .isolatedColumn)))
    }

    @Test("leaf edges: pieces in the side-note zone of their side are still listed; outside it, or with a zone on the other side only, not")
    func sideNoteZone() {
        let zone = ContentBoxDetector.MarginaliaZone(fromInches: 0.1, toInches: 0.5, pageCount: 4)
        let stack = Self.pieces(Self.column, 20, 6, 400)
        #expect(Self.listed(stack, zones: .init(right: zone)))
        #expect(L.findings(Self.book([stack], zones: .init(left: zone))).isEmpty)
        // 0.52 in beyond the block.
        let farther = Self.pieces(Self.column.offsetBy(dx: 210, dy: 0), 20, 6, 400)
        #expect(L.findings(Self.book([farther], zones: .init(right: zone))).isEmpty)
        // The gap is measured from the text block, not from the box: a block 0.2 in narrower than the box.
        var narrow = Self.book([stack], zones: .init(right: .init(fromInches: 0.1, toInches: 0.3, pageCount: 4)))
        #expect(L.third(narrow) != nil)
        narrow.pages[2].layoutPlan.textBlockBox = Rect2I(x: 600, y: 600, width: 2880, height: 4800)
        #expect(L.third(narrow) == nil, "\(L.text(L.third(narrow)))")
    }

    @Test("leaf edges: streaks that reach over the box's edge, or stand above it, are still listed")
    func notBesideTheBox() {
        #expect(Self.listed(Self.pieces(Rect2I(x: 3599, y: 1000, width: 100, height: 1000), 30, 6, 400)))
        #expect(Self.listed(Self.pieces(Rect2I(x: 1500, y: 300, width: 100, height: 250), 30, 6, 200)))
    }

    @Test("leaf edges: they leave the message and the suggested rect of a page listed for another piece")
    func leafEdgesLeaveTheSuggestion() throws {
        let f = try #require(L.third(Self.book([
            Cluster(box: L.above, reason: .notHeaderOrFooter), Self.pieces(Self.column, 20, 6, 400),
        ])))
        #expect(f.reasons == ["ink left out of the box and not drawn: 1 piece above (largest 0.83 x 0.15 in); "
            + "a running header, a folio or a caption may be missing"], "\(L.text(f))")
        #expect(f.suggestion?.contains("[\"1.00in\", \"0.75in\", \"6.00in\", \"9.00in\"]") == true, "\(L.text(f))")
    }

    // MARK: The side name

    @Test("side: a piece beside the box that shares rows with it is left or right, however far it runs past the head or foot")
    func sideOfAPieceBesideTheBox() throws {
        func reason(_ r: Rect2I) throws -> String {
            try #require(L.third(Self.book([Cluster(box: r, reason: .isolatedColumn)]))).reasons.joined()
        }
        // 0.33 in left of the box, 0.83 in past its foot.
        #expect(try reason(Rect2I(x: 400, y: 1000, width: 200, height: 4900)).contains("1 piece left (largest 0.33 x 8.17 in); side notes, numbers or line ends"))
        // Right of the box, 0.67 in above its head.
        #expect(try reason(Rect2I(x: 3600, y: 200, width: 100, height: 1000)).contains("1 piece right (largest"))
        // Sharing no row with the box, or not wholly beside it: the side it sticks out of most, as before.
        #expect(try reason(Rect2I(x: 400, y: 5400, width: 200, height: 400)).contains("1 piece below (largest"))
        #expect(try reason(Rect2I(x: 400, y: 300, width: 200, height: 300)).contains("1 piece above (largest"))
        #expect(try reason(Rect2I(x: 500, y: 5000, width: 200, height: 900)).contains("1 piece below (largest"))
    }

    // MARK: The suggested rect

    @Test("suggested rect: rounded outward, so that it cuts nothing of the box (pellegrino.1988 p4)")
    func outwardRounding() throws {
        func rect(_ box: Rect2I) throws -> String {
            let m = L.book { $0[2] = L.page(2, origin: Point2I(x: -100, y: 600), box: box) }
            let s = try #require(L.third(m)?.suggestion)
            let start = try #require(s.firstIndex(of: "[")), end = try #require(s.firstIndex(of: "]"))
            return String(s[start...end])
        }
        // 3.095, 0.455, 6.632, 1.795 in.
        #expect(try rect(Rect2I(minX: 1857, minY: 273, maxX: 3979, maxY: 1077)) == "[\"3.09in\", \"0.45in\", \"6.64in\", \"1.80in\"]")
        // An edge on a hundredth of an inch stays there (0.57 and 1.14 in have no exact binary value).
        #expect(try rect(Rect2I(minX: 342, minY: 684, maxX: 3480, maxY: 4926)) == "[\"0.57in\", \"1.14in\", \"5.80in\", \"8.21in\"]")
    }

    @Test("suggested rect: the widened box is rounded outward too")
    func outwardRoundingOfTheWidenedBox() throws {
        let f = try #require(L.third(Self.book([Cluster(box: Rect2I(x: 301, y: 2000, width: 100, height: 40), reason: .outerEdge)])))
        #expect(f.suggestion?.contains("[\"0.50in\", \"1.00in\", \"6.00in\", \"9.00in\"]") == true, "\(L.text(f))")
        let g = try #require(L.third(Self.book([Cluster(box: Rect2I(x: 3700, y: 2000, width: 101, height: 40), reason: .outerEdge)])))
        #expect(g.suggestion?.contains("[\"1.00in\", \"1.00in\", \"6.34in\", \"9.00in\"]") == true, "\(L.text(g))")
    }

    // MARK: shiftTooLarge

    static func registered(_ anchor: PageTopAnchor?, flags: [String] = ["registration:shiftTooLarge"]) -> [String] {
        var manifest = L.book {
            $0[2].registration = PageVerticalRegistration(method: .boxTop, flags: flags)
            $0[2].topAnchor = anchor
        }
        manifest.verticalRegistration = VerticalRegistrationSummary(mode: .automatic, headerPageCount: 3)
        return L.third(manifest)?.reasons ?? []
    }

    @Test("shiftTooLarge: not listed when the running header it was measured from stands more than a quarter down the box")
    func shiftFromAMidPageHeader() {
        func header(_ y: Int) -> PageTopAnchor { PageTopAnchor(kind: .runningHeader, anchorY: y, headerBaselineY: y, confidence: 0.6) }
        // The box is 4800 px tall and starts at 600: a quarter down is 1800.
        #expect(Self.registered(header(1801)).isEmpty)
        #expect(Self.registered(header(1800)) == ["registration: shiftTooLarge"])
        #expect(Self.registered(header(660)) == ["registration: shiftTooLarge"], "a header at the head")
        #expect(Self.registered(PageTopAnchor(kind: .bodyBaseline, anchorY: 3000, firstBodyBaselineY: 3000, confidence: 0.6))
            == ["registration: shiftTooLarge"], "a body line")
        #expect(Self.registered(nil) == ["registration: shiftTooLarge"])
        #expect(Self.registered(header(3000), flags: ["registration:ambiguousTop", "registration:shiftTooLarge"]) == ["registration: ambiguousTop"])
    }

    @Test("shiftTooLarge: a true header on a short page is still listed (review-a 1.6)")
    func shiftOnAShortPage() {
        // Three lines and a mark above the head: a box 1400 px (2.33 in) tall from y = 600, the header 480 px (0.80 in) down.
        func reasons(headerDown: Int) -> [String] {
            var manifest = L.book {
                $0[2] = L.page(2, box: Rect2I(x: 600, y: 600, width: 3000, height: 1400))
                $0[2].registration = PageVerticalRegistration(method: .boxTop, flags: ["registration:shiftTooLarge"])
                let y = 600 + headerDown
                $0[2].topAnchor = PageTopAnchor(kind: .runningHeader, anchorY: y, headerBaselineY: y, confidence: 0.9)
            }
            manifest.verticalRegistration = VerticalRegistrationSummary(mode: .automatic, headerPageCount: 3)
            return (L.third(manifest)?.reasons ?? []).filter { $0.hasPrefix("registration") }
        }
        #expect(reasons(headerDown: 480) == ["registration: shiftTooLarge"])
        #expect(reasons(headerDown: 600) == ["registration: shiftTooLarge"], "exactly 1.0 in down")
        #expect(reasons(headerDown: 601).isEmpty, "more than 1.0 in and more than a quarter down")
    }

    // MARK: A hair on a blank page

    static func blank(_ box: Rect2I, reason: ContentBoxDetector.RejectionReason = .blankPage, evidence: BlankEvidence? = specks) -> [String] {
        L.third(L.book {
            $0[2] = L.page(2, rejected: [Cluster(box: box, reason: reason)], box: nil)
            $0[2].blankEvidence = evidence
        })?.lossKinds ?? []
    }
    /// What the blank check records of a page of 7 x 10 in with nothing but specks and streaks.
    static let specks = BlankEvidence(glyphCount: 0, longestLine: 0, pictureCount: 0, edgeBandMarks: 1, pageSize: L.canvas)

    @Test("blank: a piece lower than 0.045 in where the blank check looked is a hair or a speck and is not listed (long.2015 s3L)")
    func hairOnABlankPage() {
        #expect(Self.blank(Rect2I(x: 2000, y: 1000, width: 32, height: 23)).isEmpty)
        #expect(Self.blank(Rect2I(x: 60, y: 60, width: 32, height: 26)).isEmpty)
        #expect(Self.blank(Rect2I(x: 2000, y: 1000, width: 32, height: 30)) == ["blank"], "0.05 in tall")
        #expect(Self.blank(Rect2I(x: 2000, y: 1000, width: 32, height: 27)) == ["blank"], "0.045 in tall")
        #expect(Self.blank(Rect2I(x: 59, y: 1000, width: 32, height: 23)) == ["blank"], "reaches into the edge band")
        #expect(Self.blank(Rect2I(x: 2000, y: 5920, width: 32, height: 23)) == ["blank"], "reaches into the band at the foot")
        #expect(Self.blank(Rect2I(x: 2000, y: 1000, width: 32, height: 23), reason: .outerEdge) == ["blank"])
        #expect(Self.blank(Rect2I(x: 2000, y: 1000, width: 32, height: 23), evidence: nil) == ["blank"], "no blank check")
        #expect(Self.blank(Rect2I(x: 2000, y: 1000, width: 32, height: 23), evidence: BlankEvidence(glyphCount: 0, longestLine: 0, pictureCount: 0))
            == ["blank"], "the measured area is not recorded")
    }
}

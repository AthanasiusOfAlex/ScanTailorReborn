import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore

/// Tight two-column books with side notes (vasquez.1631, vasquez.1614): whole paragraphs fuse with the notes beside
/// them, so the ends of the wide clusters give another text block on every page, while the column profile shows
/// columns of one width.
@Suite("The text block from the column profile, behind a book gate")
struct ColumnProfileBlockTests {
    typealias Detection = ContentBoxDetector.DetectionResult
    typealias Profile = ContentBoxDetector.ColumnProfile
    typealias Cluster = ContentBoxDetector.Cluster

    /// 600 dpi, strips of 12 px. The columns are 3000 px (5.00 in) wide; the page is 4200 px.
    static let strip = 12
    static let pageWidth = 4200
    static let body = 3000

    /// A page whose columns are `width` px wide from `x`, ink on 70 % of the rows there, notes with ink on `noteShare`
    /// of the rows over 300 px beside them, and the released text block `block` (left and right end). Unless `free` is
    /// false, a word of a note stands by itself on each side of the columns.
    static func page(
        x: Int = 600, width: Int = 3000, notes: (left: Bool, right: Bool) = (false, false), noteShare: Double = 0.2,
        block: (Int, Int)? = nil, height: Int = 3600, profile: Bool = true, share: Double = 0.7,
        extra: [Cluster] = [], free: Bool = true
    ) -> Detection {
        let rows = 300...(299 + height)
        var inked = [Int](repeating: 0, count: pageWidth / strip)
        for k in inked.indices {
            let at = k * strip
            if at >= x && at < x + width { inked[k] = Int(share * Double(height)) }
            if notes.left && at >= x - 312 && at < x - 12 { inked[k] = Int(noteShare * Double(height)) }
            if notes.right && at >= x + width + 12 && at < x + width + 312 { inked[k] = Int(noteShare * Double(height)) }
        }
        let ends = block ?? (notes.left ? x - 312 : x, notes.right ? x + width + 312 : x + width)
        let released = Rect2I(minX: ends.0, minY: rows.lowerBound, maxX: ends.1, maxY: rows.upperBound + 1)
        let clusters = [Cluster(exactBounds: released, foregroundPixels: 2_000_000, largestComponentPixels: 900, pieceCount: 5000, pieceHeight: 40, pieceWidth: 20)] + extra
            + (free ? [x - 150, x + width + 30].map(word) : [])
        let box = clusters.dropFirst().reduce(released) { $0.union($1.exactBounds) }
        return Detection(
            contentBox: box, mainBodyBox: released, retainedClusters: clusters, rejectedClusters: [], textBlockBox: released,
            columnProfile: profile ? Profile(strip: strip, rows: height, inked: inked) : nil, confidence: 0.9)
    }

    static func word(x: Int) -> Cluster {
        Cluster(exactBounds: Rect2I(x: x, y: 2000, width: 120, height: 40), foregroundPixels: 2000, largestComponentPixels: 500, pieceCount: 5, pieceHeight: 30, pieceWidth: 18)
    }

    /// Six pages of a tight book: notes left, right, on both sides and on none, the columns at another place on each.
    static func tightBook() -> [Detection] {
        [
            page(x: 600, notes: (true, false)), page(x: 480, notes: (false, true)), page(x: 720, notes: (true, true)),
            page(x: 612), page(x: 540, notes: (true, true)), page(x: 660, notes: (false, true)),
        ]
    }

    /// Whether a block's columns are those of width 3000 from `x`, to one strip (0.02 in): with notes on one side the
    /// window may lean a strip off them, where the white strip between text and note counts as its outside.
    static func isOnColumns(_ block: Rect2I?, x: Int, width: Int = 3000, tolerance: Int = strip) -> Bool {
        guard let block else { return false }
        return block.width == width && abs(block.minX - x) <= tolerance
    }

    static func settle(_ pages: [Detection]) -> [Detection] { ContentBoxDetector.settleTextBlocks(pages, dpi: 600) }

    @Test("Notes fused left, right and on both sides: every page gets the columns, one width; the rows stay")
    func fusedNotesGiveOneWidth() throws {
        let pages = Self.tightBook()
        let settled = Self.settle(pages)
        for (k, x) in [600, 480, 720, 612, 540, 660].enumerated() {
            let block = try #require(settled[k].textBlockBox)
            #expect(Self.isOnColumns(block, x: x), "page \(k + 1): \(block)")
            #expect(block.minY == pages[k].textBlockBox?.minY && block.maxY == pages[k].textBlockBox?.maxY)
            #expect(settled[k].contentBox == pages[k].contentBox, "the box stays")
            #expect(settled[k].retainedClusters == pages[k].retainedClusters)
        }
        #expect(settled[3] == pages[3], "a page whose block is right is returned as it is")
    }

    @Test("The marginal boxes follow the new block: a note beside the columns that the old block covered is listed")
    func marginaliaFollowTheBlock() throws {
        // A note of its own within the released block, and one under a rule's chain that the detector did not list.
        let note = Cluster(exactBounds: Rect2I(x: 3630, y: 1000, width: 240, height: 120), foregroundPixels: 5000, pieceCount: 20, pieceHeight: 35, pieceWidth: 18)
        let covered = Cluster(exactBounds: Rect2I(x: 3950, y: 1500, width: 60, height: 60), foregroundPixels: 900, pieceCount: 1, pieceHeight: 60, pieceWidth: 60)
        var pages = Self.tightBook()
        pages[0] = Self.page(x: 600, notes: (false, true), extra: [note, covered], free: false)
        #expect(pages[0].marginaliaBoxes.isEmpty)
        let settled = Self.settle(pages)
        #expect(Self.isOnColumns(settled[0].textBlockBox, x: 600))
        #expect(settled[0].marginaliaBoxes == [note.exactBounds], "\(settled[0].marginaliaBoxes)")
    }

    @Test("A book of even widths is returned unchanged")
    func evenBookIsUntouched() {
        let pages = (0..<8).map { Self.page(x: 480 + 24 * $0, notes: (true, true), block: (480 + 24 * $0, 3480 + 24 * $0)) }
        #expect(Self.settle(pages) == pages)
    }

    @Test("A book with a title page and pages of two measures is returned unchanged: its columns are not one width")
    func twoMeasuresAreUntouched() {
        let pages = [Self.page(x: 1200, width: 1800)] + (0..<4).map { _ in Self.page(width: 3000) }
            + (0..<4).map { _ in Self.page(x: 900, width: 2400) }
        #expect(Self.settle(pages) == pages)
    }

    @Test("Four pages are too few, and so are pages whose body is under 4 in tall")
    func fewPagesAreUntouched() {
        let four = Array(Self.tightBook().prefix(4))
        #expect(Self.settle(four) == four)
        let short = four + [Self.page(notes: (true, false), height: 2340), Self.page(notes: (false, true), height: 2340)]
        #expect(Self.settle(short) == short)
    }

    @Test("Without free pieces of notes, or with them on one side only, the book is returned unchanged")
    func booksWithoutNotesOnBothSidesAreUntouched() {
        let bare = [(true, false), (false, true), (true, true), (false, false), (true, true), (false, true)].map { Self.page(notes: $0, free: false) }
        #expect(Self.settle(bare) == bare)
        let right = [(true, false), (false, true), (true, true), (false, false), (true, true), (false, true)].map {
            Self.page(notes: $0, extra: [Self.word(x: 3630)], free: false)
        }
        #expect(Self.settle(right) == right)
    }

    @Test("Where the ink beside the columns crosses the strip next to them, the book is returned unchanged")
    func outdentedLinesAreNotNotes() throws {
        // The columns' neighbours hold ink on half as many rows as the columns, right up to them.
        let pages = Self.tightBook().map { page -> Detection in
            var profile = page.columnProfile!
            let columns = ContentBoxDetector.profileColumns(of: profile, block: page.textBlockBox!)!
            for k in (columns.lowerBound - 12)..<columns.lowerBound { profile.inked[k] = 1260 }
            for k in columns.upperBound..<(columns.upperBound + 12) { profile.inked[k] = 1260 }
            return Detection(
                contentBox: page.contentBox, mainBodyBox: page.mainBodyBox, retainedClusters: page.retainedClusters, rejectedClusters: [],
                textBlockBox: page.textBlockBox, marginaliaBoxes: page.marginaliaBoxes, columnProfile: profile, confidence: 0.9)
        }
        #expect(Self.settle(pages) == pages)
    }

    @Test("A camera page (no profile) neither counts for the gate nor changes")
    func cameraPageIsUntouched() {
        let camera = Self.page(notes: (true, true), profile: false)
        let mixed = Self.settle(Self.tightBook() + [camera])
        #expect(mixed[6] == camera)
        #expect(Self.isOnColumns(mixed[0].textBlockBox, x: 600), "the other pages are settled")
        let four = Array(Self.tightBook().prefix(4)) + [camera, camera]
        #expect(Self.settle(four) == four)
    }

    @Test("A page with no step at the columns' width keeps its block, and so does a page narrower than it")
    func pageWithoutTheColumnsKeepsItsBlock() {
        // An index of even ink from edge to edge, wider than the columns; a chapter ending in a narrow measure.
        let even = Self.page(x: 300, width: 3600, free: false)
        let narrow = Self.page(x: 900, width: 2400, height: 1200, free: false)
        let settled = Self.settle(Self.tightBook() + Self.tightBook() + [even, narrow])
        #expect(settled[12] == even)
        #expect(settled[13] == narrow)
        #expect(Self.isOnColumns(settled[0].textBlockBox, x: 600), "the gate is open")
    }

    @Test("Lengths follow the resolution: the same book at 300 dpi gets the same columns")
    func lengthsFollowTheResolution() throws {
        let pages = Self.tightBook().map { page -> Detection in
            let half = { (r: Rect2I) in Rect2I(minX: r.minX / 2, minY: r.minY / 2, maxX: r.maxX / 2, maxY: r.maxY / 2) }
            let block = half(page.textBlockBox!)
            return Detection(
                contentBox: block, mainBodyBox: block,
                retainedClusters: page.retainedClusters.map {
                    Cluster(exactBounds: half($0.exactBounds), foregroundPixels: $0.foregroundPixels / 4, largestComponentPixels: 200,
                            pieceCount: $0.pieceCount, pieceHeight: 18, pieceWidth: 9)
                },
                rejectedClusters: [], textBlockBox: block,
                columnProfile: Profile(strip: 6, rows: 1800, inked: page.columnProfile!.inked.map { $0 / 2 }), confidence: 0.9)
        }
        let settled = ContentBoxDetector.settleTextBlocks(pages, dpi: 300)
        for (page, x) in zip(settled, [300, 240, 360, 306, 270, 330]) {
            #expect(Self.isOnColumns(page.textBlockBox, x: x, width: 1500, tolerance: 6), "\(page.textBlockBox!)")
        }
    }

    // MARK: - The profile

    @Test("The profile counts the body's rows with ink per strip, across word borders, and drops a narrow last strip")
    func profileCountsRows() throws {
        var bitmap = BinaryBitmap(width: 200, height: 50, initialBlack: false)
        // One pixel in strip 5 (60-71, across the border of the first word) on rows 10 to 19, a bar over strips 0 and 1
        // on row 12, ink outside the rows, and a pixel in the last 8 px, which make no strip.
        for y in 10..<20 { bitmap[71, y] = true }
        for x in 5..<15 { bitmap[x, 12] = true }
        bitmap[60, 5] = true
        bitmap[195, 12] = true
        let profile = try #require(Profile.measure(bitmap, body: Rect2I(minX: 0, minY: 8, maxX: 100, maxY: 40), scale: 1))
        #expect(profile.strip == 12 && profile.rows == 32 && profile.inked.count == 16)
        #expect(profile.inked == [1, 1, 0, 0, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
    }

    @Test("Tight pages drawn and detected: the released blocks take in the notes, the settled ones are the columns")
    func drawnBook() throws {
        /// Two columns of lines 12 px apart (they fuse), with notes 30 px beside them on every line of a passage.
        func draw(x: Int, left: Bool, right: Bool) -> BinaryBitmap {
            var page = BinaryBitmap(width: 4200, height: 3400, initialBlack: false)
            func glyphs(_ x: Int, _ y: Int, _ width: Int) {
                for gx in stride(from: x, to: x + width - 13, by: 20) {
                    for y in y..<(y + 40) { for x in gx..<(gx + 14) { page[x, y] = true } }
                }
            }
            for line in 0..<52 {
                let y = 300 + 52 * line
                glyphs(x, y, 1474)
                glyphs(x + 1520, y, 1474)
                if line % 12 < 4 {
                    if left { glyphs(x - 30 - 294, y, 294) }
                    if right { glyphs(x + 2994 + 30, y, 294) }
                }
                // Words of notes farther out, which stand free of the text.
                if line % 12 == 8 {
                    glyphs(x - 90 - 114, y, 114)
                    glyphs(x + 2994 + 90, y, 114)
                }
            }
            return page
        }
        let places = [(600, true, false), (480, false, true), (720, true, true), (612, false, false), (540, true, true), (660, false, true)]
        let found = places.map { ContentBoxDetector().detect(in: draw(x: $0.0, left: $0.1, right: $0.2), dpi: 600) }
        #expect(found[2].textBlockBox!.width > 3500, "the notes are fused with the columns: \(found[2].textBlockBox!)")
        let settled = Self.settle(found)
        for (k, place) in places.enumerated() {
            let block = try #require(settled[k].textBlockBox)
            #expect(abs(block.minX - place.0) <= 24 && abs(block.maxX - place.0 - 2994) <= 24, "page \(k + 1): \(block)")
        }
    }

    @Test("A camera page records no profile; the profile round-trips, and results without one decode")
    func profileIsStored() throws {
        var page = BinaryBitmap(width: 2400, height: 2400, initialBlack: false)
        for line in 0..<20 {
            for gx in stride(from: 400, to: 2000, by: 20) {
                for y in (300 + 70 * line)..<(340 + 70 * line) { for x in gx..<(gx + 14) { page[x, y] = true } }
            }
        }
        let strict = ContentBoxDetector(configuration: .init(strictMargins: true)).detect(in: page, dpi: 600)
        #expect(strict.textBlockBox != nil && strict.columnProfile == nil)
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        let profile = try #require(result.columnProfile)
        #expect(profile.rows == result.mainBodyBox?.height)
        let data = try JSONEncoder().encode(result)
        #expect(try JSONDecoder().decode(Detection.self, from: data) == result)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["columnProfile"] = nil
        let old = try JSONDecoder().decode(Detection.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.columnProfile == nil && old.textBlockBox == result.textBlockBox)
    }
}

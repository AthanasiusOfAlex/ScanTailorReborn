import Testing
import ScanTailorContracts
@testable import ScanTailorCore

/// Pass 2's width trim (`refineWithCanonicalWidthPrior`) drops only clusters that are not text-like: losing print is
/// worse than keeping a little junk.
///
/// The page is built by hand at 600 dpi: a body block 1500 × 2700 px at (600, 300), in a book whose text block is
/// 1500 px wide, so a box wider than 1650 px is trimmed to a window 1650 px wide that holds the body.
@Suite("Pass 2 width trim keeps text")
struct WidthTrimTests {
    typealias Cluster = ContentBoxDetector.Cluster

    static let body = Cluster(
        exactBounds: Rect2I(x: 600, y: 300, width: 1500, height: 2700), foregroundPixels: 900_000, largestComponentPixels: 2_000
    )

    static func detection(_ extra: [Cluster], body: Cluster = body) -> ContentBoxDetector.DetectionResult {
        let clusters = [body] + extra
        let box = clusters.dropFirst().reduce(body.exactBounds) { $0.union($1.exactBounds) }
        return ContentBoxDetector.DetectionResult(
            contentBox: box, mainBodyBox: body.exactBounds, retainedClusters: clusters, rejectedClusters: [], confidence: 1
        )
    }

    static func refine(_ detection: ContentBoxDetector.DetectionResult, dpi: Int = 600) -> ContentBoxDetector.DetectionResult {
        ContentBoxDetector().refineWithCanonicalWidthPrior(detection, canonicalWidth: 1500, dpi: dpi)
    }

    static func trimmedBoxes(_ result: ContentBoxDetector.DetectionResult) -> [Rect2I] {
        result.rejectedClusters.filter { $0.reason == .widthTrim }.map(\.box)
    }

    @Test("a text line that sticks out of the window stays, and the detection comes back unchanged")
    func overlongLineStays() {
        let line = Cluster(exactBounds: Rect2I(x: 560, y: 3040, width: 1730, height: 63), foregroundPixels: 30_000, largestComponentPixels: 400)
        let detection = Self.detection([line])
        #expect(Self.refine(detection) == detection)
    }

    @Test("a column of marginal numbers beside the text stays, even when each number is one component")
    func marginalNumbersStay() {
        // Four numbers 96 × 48 px, 280 px left of the text.
        let numbers = (0..<4).map { k in
            Cluster(exactBounds: Rect2I(x: 224, y: 500 + 600 * k, width: 96, height: 48), foregroundPixels: 1_800, largestComponentPixels: 1_800)
        }
        let detection = Self.detection(numbers)
        #expect(Self.refine(detection) == detection)
    }

    @Test("a caption straddling the window edge stays")
    func captionStays() {
        let caption = Cluster(exactBounds: Rect2I(x: 1900, y: 3060, width: 437, height: 41), foregroundPixels: 6_000, largestComponentPixels: 150)
        let detection = Self.detection([caption])
        #expect(Self.refine(detection) == detection)
    }

    @Test("a paper-corner rim (one dominant component) is trimmed; the folio beside it stays and keeps the box wide")
    func rimTrimmedFolioStays() throws {
        let rim = Cluster(exactBounds: Rect2I(x: 2300, y: 3100, width: 652, height: 538), foregroundPixels: 35_000, largestComponentPixels: 30_000)
        let folio = Cluster(exactBounds: Rect2I(x: 2200, y: 3100, width: 90, height: 60), foregroundPixels: 1_500, largestComponentPixels: 800)
        let result = Self.refine(Self.detection([rim, folio]))
        #expect(Self.trimmedBoxes(result) == [rim.exactBounds])
        #expect(result.retainedClusters == [Self.body, folio])
        let box = Self.body.exactBounds.union(folio.exactBounds)
        #expect(result.contentBox == box)
        #expect(result.mainBodyBox == box)
    }

    @Test("a tall sliver outside the window is trimmed; the limits scale with the resolution")
    func tallSliverTrimmed() {
        let sliver = Cluster(exactBounds: Rect2I(x: 2400, y: 1000, width: 30, height: 400), foregroundPixels: 9_600)
        let result = Self.refine(Self.detection([sliver]))
        #expect(Self.trimmedBoxes(result) == [sliver.exactBounds])
        #expect(result.contentBox == Self.body.exactBounds)

        // 15 × 200 px: shorter than 0.35 in at 600 dpi (kept), taller at 300 dpi (trimmed).
        let short = Cluster(exactBounds: Rect2I(x: 2400, y: 1000, width: 15, height: 200), foregroundPixels: 2_400)
        let detection = Self.detection([short])
        #expect(Self.refine(detection, dpi: 600) == detection)
        #expect(Self.trimmedBoxes(Self.refine(detection, dpi: 300)) == [short.exactBounds])
    }

    @Test("a thin border line is trimmed")
    func thinLineTrimmed() {
        let rule = Cluster(exactBounds: Rect2I(x: 2000, y: 3100, width: 400, height: 10), foregroundPixels: 3_000)
        let result = Self.refine(Self.detection([rule]))
        #expect(Self.trimmedBoxes(result) == [rule.exactBounds])
    }

    @Test("sparse line art beside the text is trimmed")
    func sparseLineArtTrimmed() {
        let art = Cluster(exactBounds: Rect2I(x: 2300, y: 1000, width: 600, height: 600), foregroundPixels: 5_000, largestComponentPixels: 1_000)
        let result = Self.refine(Self.detection([art]))
        #expect(Self.trimmedBoxes(result) == [art.exactBounds])
    }

    @Test("without a known largest component a large block is kept; with a dominant one it is trimmed")
    func unknownComponentKeepsBlock() {
        let unknown = Cluster(exactBounds: Rect2I(x: 2200, y: 1000, width: 1141, height: 600), foregroundPixels: 120_000)
        let detection = Self.detection([unknown])
        #expect(Self.refine(detection) == detection)

        let blot = Cluster(exactBounds: unknown.exactBounds, foregroundPixels: 120_000, largestComponentPixels: 100_000)
        #expect(Self.trimmedBoxes(Self.refine(Self.detection([blot]))) == [blot.exactBounds])
    }

    @Test("the 80 % gate still holds: a window with too little of the ink trims nothing")
    func gateStillHolds() {
        let blot = Cluster(exactBounds: Rect2I(x: 2200, y: 1000, width: 700, height: 700), foregroundPixels: 400_000, largestComponentPixels: 400_000)
        let detection = Self.detection([blot])
        #expect(Self.refine(detection) == detection)
    }
}

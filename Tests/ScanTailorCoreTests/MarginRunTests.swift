import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorCLI

/// A download stamp turned 90 degrees in the side margin (boyle.1978, timmermann.2015). Its words are clusters of their
/// own; the rule for a column of numbers kept the short ones and dropped the long ones, so half the stamp was drawn and
/// the box grew by it. The pieces that stand in the columns of a run down the margin are no column of numbers.
@Suite("Writing that runs down the side margin is left out whole, and the run says so")
struct MarginRunTests {
    typealias Rejected = ContentBoxDetector.RejectedCluster

    // MARK: - The detector

    @Test("A stamp down the margin in the outer edge strip: neither its long words nor its short ones are kept")
    func stampInTheEdgeStrip() throws {
        var page = Self.textPage(left: 330)
        // The edge strip of a page 3000 px wide is 105 px: the stamp stands wholly in it (boyle.1978).
        let stamp = Self.stamp(&page, x: 52, y: 1500)
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        for word in stamp.short + stamp.long {
            #expect(!result.retainedClusters.contains { $0.exactBounds == word }, "\(word) is left out")
        }
        #expect(result.contentBox?.minX == 330)
        #expect(Self.runPieces(result) == Set(stamp.short))
    }

    @Test("A stamp down the margin inside the page, cut off by an empty gap: the same")
    func stampBehindAGap() throws {
        var page = Self.textPage(left: 700)
        let stamp = Self.stamp(&page, x: 520, y: 1500)
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        for word in stamp.short + stamp.long {
            #expect(!result.retainedClusters.contains { $0.exactBounds == word }, "\(word) is left out")
        }
        #expect(result.contentBox?.minX == 700)
        #expect(Self.runPieces(result) == Set(stamp.short))
    }

    @Test("Marginal numbers between the stamp and the text are kept; a column of numbers alone is kept, with no word of a run")
    func numbersBesideTheStamp() throws {
        for withStamp in [true, false] {
            var page = Self.textPage(left: 700)
            // Two digits, 40 px tall, between the lines of the text (level with none), 0.13 in from it.
            let numbers = [6, 14, 22, 30].map { line -> Rect2I in
                let y = Self.lineY(line)
                Self.fill(&page, Rect2I(x: 580, y: y, width: 16, height: 40))
                Self.fill(&page, Rect2I(x: 602, y: y, width: 16, height: 40))
                return Rect2I(x: 580, y: y, width: 38, height: 40)
            }
            if withStamp { Self.stamp(&page, x: 420, y: 1500) }
            let result = ContentBoxDetector().detect(in: page, dpi: 600)
            for number in numbers {
                #expect(result.retainedClusters.contains { $0.exactBounds == number }, "\(number) is kept (stamp: \(withStamp))")
            }
            #expect(result.contentBox?.minX == 580, "stamp: \(withStamp)")
            if !withStamp { #expect(Self.runPieces(result).isEmpty) }
        }
    }

    // MARK: - What the tool says

    @Test("Pieces left out are listed in Pages to check, unless they stand at the same place on three pages")
    func theList() throws {
        // `places`: page index -> top of the piece left out there. 30 px tall: smaller than print by the loss guard's size.
        func book(_ places: [Int: Int], height: Int = 30) -> BookProcessingManifest {
            PageReviewLossTests.book { pages in
                for (i, y) in places {
                    pages[i] = PageReviewLossTests.page(i, rejected: [Rejected(box: Rect2I(x: 300, y: y, width: 48, height: height), reason: .marginRun)])
                }
            }
        }
        for height in [30, 140] {
            #expect(ScanTailorCLI.reviewFindings(book([0: 2000, 2: 2000, 4: 2001], height: height)).isEmpty)
            #expect(ScanTailorCLI.reviewFindings(book([0: 2000, 2: 2000], height: height)).map(\.page) == [1, 3])
            let some = ScanTailorCLI.reviewFindings(book([0: 2000, 2: 2000, 4: 2000, 5: 2300], height: height))
            #expect(some.map(\.page) == [6])
            #expect(some.first?.lossKinds == ["run"])
            #expect(some.first?.suggestion?.contains("widened") == true, "the box suggested takes the piece in")
        }
    }

    @Test("One line names the pages")
    func theLine() throws {
        let piece = Rect2I(x: 300, y: 2000, width: 60, height: 140)   // print-sized, on no other page at this place
        func book(_ indices: [Int], box: Rect2I? = PageReviewLossTests.box) -> BookProcessingManifest {
            PageReviewLossTests.book { pages in
                for i in indices {
                    pages[i] = PageReviewLossTests.page(
                        i, rejected: [Rejected(box: Rect2I(x: 300, y: 2000 + 40 * i, width: 60, height: 140), reason: .marginRun)], box: box)
                }
            }
        }
        let m = book([0, 2, 3, 4])
        #expect(ScanTailorCLI.reviewFindings(m).map(\.page) == [1, 3, 4, 5], "each piece stands at a place of its own")
        let line = "Left out: writing or marks that run down the side margin on pages 1, 3-5 (a download stamp?). "
            + "If it is print, set contentBox on those pages."
        #expect(ScanTailorCLI.formatPageTable(m).contains(line))
        #expect(ScanTailorCLI.formatReviewSummary(m)?.contains(line) == true)
        #expect(ScanTailorCLI.formatPageTable(book([1])).contains(
            "Left out: writing or marks that run down the side margin on page 2 (a download stamp?). If it is print, set contentBox on that page."))

        #expect(!ScanTailorCLI.formatPageTable(book([])).contains("Left out:"))
        // A blank page draws nothing at all; a box set by hand draws what it holds.
        #expect(!ScanTailorCLI.formatPageTable(book([1], box: nil)).contains("Left out:"))
        // The same piece left out for another reason is listed, as before.
        let other = PageReviewLossTests.book { $0[2] = PageReviewLossTests.page(2, rejected: [Rejected(box: piece, reason: .isolatedColumn)]) }
        #expect(ScanTailorCLI.reviewFindings(other).map(\.page) == [3])
    }

    // MARK: - Helpers

    static func runPieces(_ result: ContentBoxDetector.DetectionResult) -> Set<Rect2I> {
        Set(result.rejectedClusters.filter { $0.reason == .marginRun }.map(\.box))
    }

    static func lineY(_ i: Int) -> Int { 500 + 70 * i }

    /// A page 3000 x 4200 px (600 dpi) with 44 lines of glyphs 14 x 40 px from x = `left` to 2294 or a little more.
    static func textPage(left: Int) -> BinaryBitmap {
        var page = BinaryBitmap(width: 3000, height: 4200, initialBlack: false)
        for i in 0..<44 {
            for x in stride(from: left, to: 2300, by: 20) { fill(&page, Rect2I(x: x, y: lineY(i), width: 14, height: 40)) }
        }
        return page
    }

    /// Eight words of a stamp that reads from bottom to top, from `y` down, 40 px between words: letters 48 px wide
    /// and 30 px tall, 8 px apart. Words of three letters (106 px) and of seven (258 px) by turns.
    @discardableResult
    static func stamp(_ page: inout BinaryBitmap, x: Int, y: Int) -> (short: [Rect2I], long: [Rect2I]) {
        var short: [Rect2I] = [], long: [Rect2I] = []
        var top = y
        for word in 0..<8 {
            let letters = word % 2 == 0 ? 3 : 7
            for k in 0..<letters { fill(&page, Rect2I(x: x, y: top + 38 * k, width: 48, height: 30)) }
            let box = Rect2I(x: x, y: top, width: 48, height: 38 * letters - 8)
            if letters == 3 { short.append(box) } else { long.append(box) }
            top = box.maxY + 40
        }
        return (short, long)
    }

    static func fill(_ page: inout BinaryBitmap, _ rect: Rect2I) {
        for y in rect.minY..<rect.maxY { for x in rect.minX..<rect.maxX { page.setPixel(x: x, y: y, isBlack: true) } }
    }
}

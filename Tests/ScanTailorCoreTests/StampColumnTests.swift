import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore

/// Line numbers that stand in the columns of a sideways download stamp (review I of session 9, F-B1), and the stamp's
/// own short words, which must not come back with them.
@Suite("Line numbers in the columns of a sideways stamp")
struct StampColumnTests {
    /// Line numbers 5, 10, 15 of an edition stand in the columns of a download stamp, well above it. The stamp goes; the
    /// numbers are print. As they stand at one place on every page, no page would be listed for them.
    @Test("Line numbers in the columns of a stamp farther down are kept; the stamp's own short words are not", arguments: [1500, 1340])
    func lineNumbersAboveAStamp(stampTop: Int) {
        var page = MarginRunTests.textPage(left: 700)
        let numbers = [0, 5, 10].map { Self.number(&page, y: MarginRunTests.lineY($0)) }   // the last ends at y = 1240
        let stamp = MarginRunTests.stamp(&page, x: 515, y: stampTop)
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        for number in numbers { #expect(Self.isKept(number, result), "\(number) is kept") }
        for word in stamp.short + stamp.long { #expect(!Self.isKept(word, result), "\(word) is left out") }
        #expect(MarginRunTests.runPieces(result) == Set(stamp.short))
    }

    /// Numbers stand every five lines, so one of them easily comes to stand at a word space from the stamp. Two figures
    /// side by side are no word turned 90 degrees, whose letters stand one below the other.
    @Test("A number of two figures at a word space above the stamp is kept")
    func numberCloseToTheStamp() {
        var page = MarginRunTests.textPage(left: 700)
        let numbers = [0, 5, 10].map { Self.number(&page, y: MarginRunTests.lineY($0)) }
        let stamp = MarginRunTests.stamp(&page, x: 515, y: 1280)
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        for number in numbers { #expect(Self.isKept(number, result), "\(number) is kept") }
        for word in stamp.short + stamp.long { #expect(!Self.isKept(word, result), "\(word) is left out") }
    }

    /// As in timmermann.2015: between a run and the last short words stands a word of five letters, 170 px tall, too
    /// short for a run (0.3 in) and too tall for a number.
    @Test("The short words behind a middling one go with the stamp")
    func wordsBehindAMiddlingWord() {
        var page = MarginRunTests.textPage(left: 700)
        let short = Self.words([7, 3, 5, 3, 3], spaces: [40, 40, 40, 40], in: &page)
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        #expect(result.contentBox?.minX == 700)
        for word in short { #expect(!Self.isKept(word, result), "\(word) is left out") }
    }

    /// A stamp of several fields ("Brought to you by ...      Download date ...") has gaps wider than a word space.
    @Test("The short words behind a wide gap in the stamp go with it: their letters lie on their side")
    func wordsBehindAWideGap() {
        var page = MarginRunTests.textPage(left: 700)
        let short = Self.words([7, 3, 5, 3, 5, 3], spaces: [200, 40, 40, 40, 40], in: &page)
        let result = ContentBoxDetector().detect(in: page, dpi: 600)
        #expect(result.contentBox?.minX == 700)
        for word in short { #expect(!Self.isKept(word, result), "\(word) is left out") }
    }

    // MARK: - Helpers

    static func isKept(_ box: Rect2I, _ result: ContentBoxDetector.DetectionResult) -> Bool {
        result.retainedClusters.contains { $0.exactBounds == box }
    }

    /// Two figures side by side, each 16 x 40 px, in the columns of a stamp at x = 515.
    static func number(_ page: inout BinaryBitmap, y: Int) -> Rect2I {
        MarginRunTests.fill(&page, Rect2I(x: 520, y: y, width: 16, height: 40))
        MarginRunTests.fill(&page, Rect2I(x: 542, y: y, width: 16, height: 40))
        return Rect2I(x: 520, y: y, width: 38, height: 40)
    }

    /// Words turned 90 degrees, one below the other from y = 1500: letters 48 px wide and 30 px tall, 5 px apart.
    /// - Returns: The words of three letters.
    static func words(_ letters: [Int], spaces: [Int], in page: inout BinaryBitmap) -> [Rect2I] {
        var top = 1500
        var short: [Rect2I] = []
        for (i, n) in letters.enumerated() {
            for k in 0..<n { MarginRunTests.fill(&page, Rect2I(x: 520, y: top + 35 * k, width: 48, height: 30)) }
            let box = Rect2I(x: 520, y: top, width: 48, height: 35 * n - 5)
            if n == 3 { short.append(box) }
            top = box.maxY + (i < spaces.count ? spaces[i] : 0)
        }
        return short
    }
}

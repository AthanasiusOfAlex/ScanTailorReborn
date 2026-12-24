import Foundation
import Testing
import ScanTailorContracts
import ScanTailorPipeline
import ScanTailorPortableBackend
@testable import ScanTailorCore

/// `auto` opens only what ink encloses: a letter whose hairline is too faint to see must not turn into another letter.
@Suite("Only eyes are opened by auto")
struct CounterEyesTests {
    static func fill(_ b: inout BinaryBitmap, _ x: Range<Int>, _ y: Range<Int>) { for v in y { for u in x { b[u, v] = true } } }

    @Test("Ink reached from the paper outside stays, but for a rim; an enclosed shape is opened in full")
    func rule() {
        var page = BinaryBitmap(width: 200, height: 120), eye = BinaryBitmap(width: 200, height: 120), notch = eye
        Self.fill(&page, 40..<160, 30..<90)
        Self.fill(&eye, 60..<75, 50..<65)
        Self.fill(&notch, 130..<160, 50..<65)
        #expect(CounterOpener.eyes(in: eye, of: page, strokeWidth: 10) == eye)
        let left = CounterOpener.eyes(in: notch, of: page, strokeWidth: 10)
        #expect(left.words.reduce(0) { $0 + $1.nonzeroBitCount } == 15, "\(left.words.reduce(0) { $0 + $1.nonzeroBitCount })")
        var both = eye
        both.formBitwiseOr(notch)
        #expect(CounterOpener.eyes(in: both, of: page, strokeWidth: 10).words.reduce(0) { $0 + $1.nonzeroBitCount } == eye.words.reduce(0) { $0 + $1.nonzeroBitCount } + 15)
    }

    /// The bar of the "e" and the slant of the "4" of Bodoni leave no ridge of their own in the gray of a soft scan.
    @Test("A soft e or 4 of a face with hairlines loses no ink from the outside")
    func hairlines() throws {
        let accelerator = PortableComputeAccelerator(), text = "eeee4444"
        let sharp = try CounterBaysTests.letters(text, font: "Bodoni 72.ttc", points: 9)
        var deepBefore = 0
        for blur in [3.0, 3.5, 4.0, 4.5] {
            let trace = ThresholdTrace()
            let binarizer = AdaptiveBinarizer(configuration: .init(method: .wolfJolion, backgroundNormalization: .init(), smoothing: .both, supersampling: 1))
            let before = binarizer.binarize(accelerator.gaussianBlur(sharp, sigma: blur), accelerator: accelerator, trace: trace)
            let ink = try #require(CounterOpener.fillings(of: before, trace: trace, accelerator: accelerator)).ink
            let eyes = CounterOpener.eyes(in: ink, of: before, strokeWidth: trace.strokeWidth)
            #expect(eyes.subtracting(ink).isEmpty)
            func deep(_ taken: borrowing BinaryBitmap) -> Int {
                let outside = InkRuns(before.subtracting(taken).inverted(), diagonal: false)
                let core = BinaryMorphology.erodeBrick(before, width: 5, height: 5)
                var n = 0
                for run in outside.runs where outside.pieces[Int(run.piece)].minX == 0 {
                    for x in Int(run.start)..<Int(run.end) where core[x, Int(run.y)] { n += 1 }
                }
                return n
            }
            deepBefore += deep(ink)
            #expect(deep(eyes) == 0, "blur \(blur): \(deep(eyes)) pixels")
        }
        #expect(deepBefore > 100, "the case is gone: \(deepBefore)")
    }

    @Test("A choice made by hand for one run does not decide a later run of nearly the whole book")
    func handMadeChoice() async throws {
        let soft = CounterOpenerTests.textPage(opening: CounterOpenerTests.soft)
        let off = try await CounterOpenerTests.run([soft, soft, soft], .off).manifest
        let fewer = try await CounterOpenerTests.run([soft, soft], .auto, book: off).manifest
        #expect(fewer.counterOpening?.isOpen == true && fewer.counterOpening?.isFromManifest == nil)
        // A page drawn again still follows its book.
        let part = try await CounterOpenerTests.run([soft], .auto, range: 1...1, book: off).manifest
        #expect(part.counterOpening?.isOpen == false && part.counterOpening?.isFromManifest == true)
    }
}

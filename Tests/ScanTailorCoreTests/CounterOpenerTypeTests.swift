import CoreGraphics
import CoreText
import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
@testable import ScanTailorPipeline
import ScanTailorPortableBackend

/// The opening of filled-in shapes on pages of real type, set with CoreText and scanned as a scanner would: in focus,
/// where nothing is filled in, and out of focus.
@Suite("Opening of filled-in shapes on pages of type")
struct CounterOpenerTypeTests {
    struct MissingFont: Error { var file: String }

    struct Page: Sendable, CustomTestStringConvertible {
        /// A file in the folder of the system's fonts: a font asked for by name goes through the font server, on which
        /// tests that run side by side have hung.
        var font: String
        var points: Double, dpi: Int
        /// Blur in pixels of the scan.
        var blur: Double
        var greek = false
        var testDescription: String { "\(font) \(points) pt at \(dpi) DPI, blur \(blur)" }

        static let latin = "The first of these questions, as the reader will see, is whether a man can will the evil that he does not intend; for it is said in the third article that the act takes its species from the object: see note 3, p. 186; cf. q. 64, a. 7, ad 4. "
        static let greekText = "ἐν ἀρχῇ ἦν ὁ λόγος, καὶ ὁ λόγος ἦν πρὸς τὸν θεόν, καὶ θεὸς ἦν ὁ λόγος. οὗτος ἦν ἐν ἀρχῇ πρὸς τὸν θεόν. πάντα δι᾽ αὐτοῦ ἐγένετο, καὶ χωρὶς αὐτοῦ ἐγένετο οὐδὲ ἕν ὃ γέγονεν· ἐν αὐτῷ ζωὴ ἦν. "

        /// 3.5 x 2 in at 600 DPI.
        func scanned() throws -> GrayscaleBuffer {
            func draw(_ w: Int, _ h: Int, _ body: (CGContext) -> Void) -> [UInt8] {
                var pixels = [UInt8](repeating: 0, count: w * h)
                pixels.withUnsafeMutableBytes { raw in
                    let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
                    c.map(body)
                }
                return pixels
            }
            let w = 7 * dpi / 2, h = 2 * dpi, perPoint = Double(dpi) / 72
            let file = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/" + font) as CFURL
            guard let face = CGDataProvider(url: file).flatMap(CGFont.init) else { throw MissingFont(file: font) }
            let text = String(repeating: greek ? Self.greekText : Self.latin, count: 12)
            let small = draw(w, h) { c in
                c.setFillColor(gray: 235 / 255, alpha: 1)
                c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                c.setShouldSmoothFonts(false)    // it thickens the letters
                let type = NSAttributedString(string: text, attributes: [
                    .init(kCTFontAttributeName as String): CTFontCreateWithGraphicsFont(face, points * perPoint, nil, nil),
                    .init(kCTForegroundColorAttributeName as String): CGColor(gray: 45 / 255, alpha: 1),
                ])
                let box = CGPath(rect: CGRect(x: 0.25 * Double(dpi), y: 0.2 * Double(dpi), width: 3 * Double(dpi), height: 1.6 * Double(dpi)), transform: nil)
                CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(type), CFRange(), box, nil), c)
            }
            var scan = GrayscaleBuffer(width: w, height: h, dpi: dpi, initialValue: 235)
            for i in small.indices { scan.pixels[i] = small[i] }
            scan = PortableComputeAccelerator().gaussianBlur(scan, sigma: blur)
            var page = GrayscaleBuffer(width: 2100, height: 1200, dpi: 600, initialValue: 235)
            guard let data = CGDataProvider(data: Data(scan.pixels) as CFData),
                  let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            else { return page }
            let large = draw(2100, 1200) { c in
                c.interpolationQuality = .high
                c.draw(image, in: CGRect(x: 0, y: 0, width: 2100, height: 1200))
            }
            for i in large.indices { page.pixels[i] = large[i] }
            return page
        }

        /// About the x-height of the type, in pixels at 600 DPI.
        var coreHeight: Double { 0.45 * points * 600 / 72 }
    }

    struct Result {
        var before: BinaryBitmap
        var after: BinaryBitmap
        var census: CounterOpener.Census
        /// The openings of the census that are filled after it.
        var stillFilled: Int
        var apart: Int
    }

    static func open(_ page: Page) throws -> Result {
        let trace = ThresholdTrace(), accelerator = PortableComputeAccelerator()
        let binarizer = AdaptiveBinarizer(configuration: .init(method: .wolfJolion, backgroundNormalization: .init(), smoothing: .both, supersampling: 1))
        let before = try binarizer.binarize(page.scanned(), accelerator: accelerator, trace: trace)
        let fillings = try #require(CounterOpener.fillings(of: before, trace: trace, accelerator: accelerator))
        let after = CounterOpener.open(before, removing: fillings.ink, coreHeight: page.coreHeight, strokeWidth: trace.strokeWidth)
        let box = Rect2I(x: 0, y: 0, width: before.width, height: before.height)
        return Result(
            before: before, after: after,
            census: CounterOpener.census(of: before, fillings: fillings.found, in: box, coreHeight: page.coreHeight, strokeWidth: trace.strokeWidth, dpi: 600),
            stillFilled: CounterOpener.census(
                of: before, fillings: fillings.found, in: box, coreHeight: page.coreHeight, strokeWidth: trace.strokeWidth, dpi: 600, drawn: after).filledOpenings,
            apart: CounterOpener.piecesApart(from: before, to: after, in: box, coreHeight: page.coreHeight, strokeWidth: trace.strokeWidth, dpi: 600))
    }

    /// Small, bold, Greek and blackletter type has much ink that the second look takes, and no eye that is filled in.
    static let inFocus: [Page] = [
        Page(font: "Times New Roman.ttf", points: 10, dpi: 200, blur: 0.5),
        Page(font: "Times New Roman.ttf", points: 7, dpi: 300, blur: 0.5),
        Page(font: "Times New Roman Bold.ttf", points: 8, dpi: 200, blur: 0.5),
        Page(font: "Times New Roman Bold.ttf", points: 10, dpi: 300, blur: 0.5),
        Page(font: "Times New Roman Italic.ttf", points: 8, dpi: 200, blur: 0.5),
        Page(font: "Times New Roman.ttf", points: 10, dpi: 200, blur: 0.5, greek: true),
        Page(font: "Times New Roman.ttf", points: 10, dpi: 300, blur: 0.5, greek: true),
        Page(font: "Luminari.ttf", points: 10, dpi: 200, blur: 0.5),
        Page(font: "Luminari.ttf", points: 8, dpi: 300, blur: 0.5),
        Page(font: "Didot.ttc", points: 10, dpi: 200, blur: 0.5),
    ]
    static let outOfFocus: [Page] = [
        Page(font: "Times New Roman.ttf", points: 7, dpi: 200, blur: 1.2),
        Page(font: "Times New Roman Bold.ttf", points: 9, dpi: 200, blur: 1.2),
        Page(font: "Times New Roman Italic.ttf", points: 8, dpi: 150, blur: 0.8),
        Page(font: "Times New Roman.ttf", points: 9, dpi: 200, blur: 1.2, greek: true),
        Page(font: "Luminari.ttf", points: 9, dpi: 200, blur: 1.2),
        Page(font: "Didot.ttc", points: 10, dpi: 200, blur: 1),
    ]

    @Test("A page in focus has no filled eye, whatever its type, and does not open a book", arguments: inFocus)
    func staysShut(page: Page) throws {
        let result = try Self.open(page)
        #expect(result.census.pieces > 100, "\(result.census)")
        #expect(result.census.perThousand < 10, "\(result.census)")
        #expect(!CounterOpeningReport.decide(.auto, pages: [result.census]).isOpen)
    }

    @Test("Small type out of focus is opened", arguments: [outOfFocus[0], outOfFocus[1]])
    func isOpened(page: Page) throws {
        let result = try Self.open(page)
        #expect(result.census.perThousand > 2 * CounterOpeningReport.threshold, "\(result.census)")
        // The gaps between letters open to the paper beside them, and what is not seen to be an eye stays filled.
        #expect(result.stillFilled < result.census.filledOpenings, "\(result.stillFilled) of \(result.census.filledOpenings)")
    }

    @Test("The opening breaks no wall: no piece of type vanishes or comes apart, and every eye stays closed off", arguments: inFocus + outOfFocus)
    func breaksNoWall(page: Page) throws {
        let result = try Self.open(page)
        #expect(result.after.subtracting(result.before).isEmpty)
        #expect(CounterOpenerTests.compare(result.before, result.after) == (0, 0))
        // Every eye of the page before is an eye of its own after it: paper that shares sides only with paper of its own.
        let paper = InkRuns(result.after.inverted(), diagonal: false), eyes = InkRuns(result.before.inverted(), diagonal: false)
        var into = [Int32](repeating: -1, count: paper.pieces.count), joined = Set<Int32>()
        for run in eyes.runs {
            guard let p = paper.piece(atX: Int(run.start), y: Int(run.y)) else { continue }
            if into[p] >= 0, into[p] != run.piece { joined.insert(max(into[p], run.piece)) }
            into[p] = run.piece
        }
        #expect(joined.isEmpty, "\(joined.count) eyes ran into other paper")
        // At the resolution of the output letters, dots and accents that had run into one another may part.
        #expect(result.apart * 1000 < 30 * result.census.pieces, "\(result.apart) of \(result.census.pieces)")
    }
}

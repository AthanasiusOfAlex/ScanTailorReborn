import CoreGraphics
import CoreText
import Foundation
import Testing
import ScanTailorContracts
@testable import ScanTailorCore
import ScanTailorPortableBackend

/// A letter whose bay ran shut must not come out of the opening with an eye there: the "6" would read "8", the "s" "8".
@Suite("Eyes and bays of filled-in letters")
struct CounterBaysTests {
    static let cell = 130

    /// The letters of `text` in cells of their own, set with CoreText, black on white at 600 DPI.
    static func letters(_ text: String, font: String, points: Double) throws -> GrayscaleBuffer {
        let file = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/" + font) as CFURL
        let face = try #require(CGDataProvider(url: file).flatMap(CGFont.init))
        let type = CTFontCreateWithGraphicsFont(face, points * 600 / 72, nil, nil)
        let w = cell * text.count, h = cell + 40
        var pixels = [UInt8](repeating: 0, count: w * h)
        pixels.withUnsafeMutableBytes { raw in
            guard let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            c.setFillColor(gray: 235 / 255, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.setShouldSmoothFonts(false)
            for (i, letter) in text.enumerated() {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(letter), attributes: [
                    .init(kCTFontAttributeName as String): type,
                    .init(kCTForegroundColorAttributeName as String): CGColor(gray: 45 / 255, alpha: 1),
                ]))
                c.textPosition = CGPoint(x: 30 + cell * i, y: 60)
                CTLineDraw(line, c)
            }
        }
        var page = GrayscaleBuffer(width: w, height: h, dpi: 600, initialValue: 235)
        for i in pixels.indices { page.pixels[i] = pixels[i] }
        return page
    }

    /// The eyes of at least 4 px in every cell.
    static func eyes(_ bitmap: BinaryBitmap, _ count: Int) -> [Int] {
        var result = [Int](repeating: 0, count: count)
        for p in InkRuns(bitmap.inverted(), diagonal: false).pieces
        where p.minX > 0 && p.minY > 0 && p.maxX < bitmap.width && p.maxY < bitmap.height && p.ink >= 4 {
            result[(p.minX + p.maxX) / 2 / cell] += 1
        }
        return result
    }

    static let text = "0123456789abcdefghkmnopqrsuvwxyzABCDEFGHKLMNPQRS"

    @Test("The opening gives no letter more eyes than it has in print, and still opens the eyes that filled in",
          arguments: ["Times New Roman.ttf", "Times New Roman Italic.ttf", "Georgia.ttf"], [6.0, 7, 8, 10, 12])
    func noEyeInABay(font: String, points: Double) throws {
        let accelerator = PortableComputeAccelerator(), count = Self.text.count
        let sharp = try Self.letters(Self.text, font: font, points: points)
        var model = BinaryBitmap(width: sharp.width, height: sharp.height)
        for y in 0..<sharp.height { for x in 0..<sharp.width where sharp[x, y] < 140 { model[x, y] = true } }
        let print = Self.eyes(model, count)
        var wrong = [String](), cutOpen = [String](), filled = 0, opened = 0
        for blur in [2.0, 3.0, 4.0] {
            let trace = ThresholdTrace()
            let binarizer = AdaptiveBinarizer(configuration: .init(method: .wolfJolion, backgroundNormalization: .init(), smoothing: .both, supersampling: 1))
            let before = binarizer.binarize(accelerator.gaussianBlur(sharp, sigma: blur), accelerator: accelerator, trace: trace)
            let fillings = try #require(CounterOpener.fillings(of: before, trace: trace, accelerator: accelerator))
            let after = CounterOpener.open(before, removing: fillings.ink, coreHeight: 0.45 * points * 600 / 72, strokeWidth: trace.strokeWidth)
            #expect(after.subtracting(before).isEmpty)
            let first = Self.eyes(before, count), second = Self.eyes(after, count)
            for (i, letter) in Self.text.enumerated() {
                if second[i] > print[i], second[i] > first[i] { wrong.append("\(letter) blur \(blur): \(print[i]) in print, \(first[i]) then \(second[i])") }
                if min(print[i], second[i]) < min(print[i], first[i]) { cutOpen.append("\(letter) blur \(blur)") }
                filled += max(0, print[i] - first[i])
                opened += max(0, min(print[i], second[i]) - first[i])
            }
        }
        #expect(cutOpen.isEmpty, "an eye that was open lost its wall: \(cutOpen)")
        // One in forty: letters whose bay is all but closed in print (the 4, the a), and pits in the smallest type.
        #expect(wrong.count * 40 <= 3 * count, "\(wrong)")
        if filled >= 20 { #expect(opened * 4 >= filled, "\(opened) of \(filled) filled eyes opened") }
    }
}

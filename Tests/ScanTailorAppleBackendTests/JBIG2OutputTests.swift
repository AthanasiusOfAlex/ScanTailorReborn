import CoreGraphics
import Foundation
import PDFKit
@testable import ScanTailorAppleBackend
import ScanTailorContracts
import ScanTailorCore
import Testing

/// Test bitmaps and the independent decoder (Quartz) used to check the JBIG2 output pixel by pixel.
enum JBIG2TestSupport {

    /// A deterministic pseudo-random generator (SplitMix64), so every run builds the same bitmaps.
    struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    static func irregular(width: Int, height: Int) -> BinaryBitmap {
        var bitmap = BinaryBitmap(width: width, height: height)
        for y in 0..<height {
            for x in 0..<width where (x * 7 + y * 3 + x * y) % 5 == 0 || (x + 2 * y) % 11 == 3 {
                bitmap[x, y] = true
            }
        }
        return bitmap
    }

    static func noise(width: Int, height: Int, seed: UInt64) -> BinaryBitmap {
        var generator = SeededGenerator(state: seed)
        var bitmap = BinaryBitmap(width: width, height: height)
        for y in 0..<height {
            for x in 0..<width where generator.next() & 1 == 1 {
                bitmap[x, y] = true
            }
        }
        return bitmap
    }

    /// Rows of small rectangles (glyphs) with gaps (words), plus isolated single pixels (dots).
    static func textLike(width: Int, height: Int, seed: UInt64) -> BinaryBitmap {
        var generator = SeededGenerator(state: seed)
        var bitmap = BinaryBitmap(width: width, height: height)
        var lineTop = 60
        while lineTop + 30 < height - 60 {
            var x = 70
            while x < width - 80 {
                let glyphWidth = 6 + Int(generator.next() % 12)
                let glyphHeight = 14 + Int(generator.next() % 10)
                let top = lineTop + 22 - glyphHeight
                for gy in top..<(top + glyphHeight) {
                    for gx in x..<min(width, x + glyphWidth) where generator.next() % 9 != 0 {
                        bitmap[gx, gy] = true
                    }
                }
                x += glyphWidth + 2 + Int(generator.next() % 3)
                if generator.next() % 6 == 0 { x += 12 }
            }
            lineTop += 38
        }
        for _ in 0..<400 {
            let x = Int(generator.next() % UInt64(width))
            let y = Int(generator.next() % UInt64(height))
            bitmap[x, y] = true
        }
        return bitmap
    }

    static func blackBorder(width: Int, height: Int) -> BinaryBitmap {
        var bitmap = BinaryBitmap(width: width, height: height)
        for x in 0..<width {
            bitmap[x, 0] = true
            bitmap[x, height - 1] = true
        }
        for y in 0..<height {
            bitmap[0, y] = true
            bitmap[width - 1, y] = true
        }
        bitmap[width / 2, height / 2] = true
        return bitmap
    }

    /// A one-page PDF whose page is `width` × `height` points and draws the JBIG2 stream over all of it.
    static func minimalPDF(jbig2: Data, width: Int, height: Int) -> Data {
        var pdf = Data("%PDF-1.4\n%\u{E2}\u{E3}\u{CF}\u{D3}\n".utf8)
        var offsets: [Int] = []
        func object(_ number: Int, _ body: Data) {
            offsets.append(pdf.count)
            pdf.append(Data("\(number) 0 obj\n".utf8))
            pdf.append(body)
            pdf.append(Data("\nendobj\n".utf8))
        }
        object(1, Data("<< /Type /Catalog /Pages 2 0 R >>".utf8))
        object(2, Data("<< /Type /Pages /Kids [3 0 R] /Count 1 >>".utf8))
        object(3, Data("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(width) \(height)] /Resources << /XObject << /Im0 4 0 R >> >> /Contents 5 0 R >>".utf8))
        var image = Data("<< /Type /XObject /Subtype /Image /Width \(width) /Height \(height) /ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /JBIG2Decode /Length \(jbig2.count) >>\nstream\n".utf8)
        image.append(jbig2)
        image.append(Data("\nendstream".utf8))
        object(4, image)
        let content = Data("q \(width) 0 0 \(height) 0 0 cm /Im0 Do Q".utf8)
        var contentObject = Data("<< /Length \(content.count) >>\nstream\n".utf8)
        contentObject.append(content)
        contentObject.append(Data("\nendstream".utf8))
        object(5, contentObject)
        let xrefOffset = pdf.count
        var xref = "xref\n0 6\n0000000000 65535 f \n"
        for offset in offsets { xref += String(format: "%010d 00000 n \n", offset) }
        xref += "trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n\(xrefOffset)\n%%EOF\n"
        pdf.append(Data(xref.utf8))
        return pdf
    }

    /// Renders page `pageIndex` (0-based) at one device pixel per point, without interpolation or
    /// antialiasing, into an 8-bit gray raster (row 0 at the top).
    static func render(_ document: CGPDFDocument, pageIndex: Int) -> (width: Int, height: Int, pixels: [UInt8])? {
        guard let page = document.page(at: pageIndex + 1) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        let width = Int(box.width.rounded())
        let height = Int(box.height.rounded())
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .none
            context.setShouldAntialias(false)
            context.translateBy(x: -box.minX, y: -box.minY)
            context.drawPDFPage(page)
            return true
        }
        return drawn ? (width, height, pixels) : nil
    }

    /// Pixels of the rendering that differ from `bitmap` (black must render 0, white 255; anything
    /// else counts as a difference too).
    static func mismatches(rendered: (width: Int, height: Int, pixels: [UInt8]), bitmap: BinaryBitmap) -> Int {
        guard rendered.width == bitmap.width && rendered.height == bitmap.height else { return Int.max }
        var count = 0
        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width {
                let expected: UInt8 = bitmap[x, y] ? 0 : 255
                if rendered.pixels[y * bitmap.width + x] != expected { count += 1 }
            }
        }
        return count
    }

    static func temporaryURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("jbig2-\(name)-\(UUID().uuidString).pdf")
    }
}

@Suite("JBIG2 generic region encoder: round trip through Quartz")
struct JBIG2GenericRegionEncoderTests {

    static let cases: [(String, BinaryBitmap)] = [
        ("1x1 white", BinaryBitmap(width: 1, height: 1)),
        ("1x1 black", BinaryBitmap(width: 1, height: 1, initialBlack: true)),
        ("all white 200x300", BinaryBitmap(width: 200, height: 300)),
        ("all black 64x64", BinaryBitmap(width: 64, height: 64, initialBlack: true)),
        ("irregular 13x7", JBIG2TestSupport.irregular(width: 13, height: 7)),
        ("irregular 17x9", JBIG2TestSupport.irregular(width: 17, height: 9)),
        ("noise 257x129", JBIG2TestSupport.noise(width: 257, height: 129, seed: 42)),
        ("text-like 1000x1400", JBIG2TestSupport.textLike(width: 1000, height: 1400, seed: 7)),
        ("black border 131x67", JBIG2TestSupport.blackBorder(width: 131, height: 67)),
    ]

    @Test("Quartz decodes the encoder's output to exactly the source bitmap", arguments: 0..<cases.count)
    func roundTrip(caseIndex: Int) throws {
        let (name, bitmap) = Self.cases[caseIndex]
        let encoded = JBIG2GenericRegionEncoder.encodeEmbeddedPage(bitmap, dpi: 300)
        let pdf = JBIG2TestSupport.minimalPDF(jbig2: encoded, width: bitmap.width, height: bitmap.height)
        let provider = try #require(CGDataProvider(data: pdf as CFData))
        let document = try #require(CGPDFDocument(provider))
        let rendered = try #require(JBIG2TestSupport.render(document, pageIndex: 0))
        let mismatches = JBIG2TestSupport.mismatches(rendered: rendered, bitmap: bitmap)
        #expect(mismatches == 0, "\(name): \(mismatches) pixel(s) differ")
    }

    @Test("The stream holds a page information segment and an immediate generic region segment, nothing else")
    func segmentLayout() {
        let bitmap = JBIG2TestSupport.irregular(width: 13, height: 7)
        let data = [UInt8](JBIG2GenericRegionEncoder.encodeEmbeddedPage(bitmap, dpi: 300))
        // Page information: number 0, type 48, no referred-to segments, page 1, 19 data bytes.
        #expect(Array(data[0..<11]) == [0, 0, 0, 0, 48, 0, 1, 0, 0, 0, 19])
        #expect(Array(data[11..<19]) == [0, 0, 0, 13, 0, 0, 0, 7])
        // 300 dpi is 11 811 pixels per metre.
        #expect(Array(data[19..<27]) == [0, 0, 0x2E, 0x23, 0, 0, 0x2E, 0x23])
        #expect(data[27] & 1 == 1, "the page is lossless")
        #expect(data[27] & 0b100 == 0, "the default pixel is white")
        // Immediate generic region: number 1, type 38, page 1.
        let region = 30
        #expect(Array(data[region..<(region + 7)]) == [0, 0, 0, 1, 38, 0, 1])
        let length = data[(region + 7)..<(region + 11)].reduce(0) { $0 << 8 | Int($1) }
        #expect(region + 11 + length == data.count)
        let body = region + 11
        #expect(Array(data[body..<(body + 16)]) == [0, 0, 0, 13, 0, 0, 0, 7, 0, 0, 0, 0, 0, 0, 0, 0])
        // Generic region flags 0 (arithmetic, template 0, no TPGDON) and the nominal AT pixels.
        #expect(Array(data[(body + 17)..<(body + 26)]) == [0, 3, 0xFF, 0xFD, 0xFF, 2, 0xFE, 0xFE, 0xFE])
        // The arithmetic-coded data ends with the 0xFF 0xAC marker.
        #expect(Array(data.suffix(2)) == [0xFF, 0xAC])
    }
}

@Suite("PDF output carries JBIG2 page images")
struct JBIG2PDFOutputTests {

    private static let pages: [(bitmap: BinaryBitmap, words: [String])] = [
        (JBIG2TestSupport.textLike(width: 600, height: 800, seed: 1), ["Alpha", "Lorem"]),
        (JBIG2TestSupport.textLike(width: 500, height: 700, seed: 2), ["Bravo", "Ipsum"]),
        (JBIG2TestSupport.blackBorder(width: 333, height: 451), ["Charlie"]),
    ]

    private static func write(to url: URL, rewrite: Bool) throws -> String? {
        var writer = try ApplePDFDocumentWriter(destinationURL: url, title: "JBIG2", author: "Test")
        writer.skipsJBIG2Rewrite = !rewrite
        let report = writer.report
        for (bitmap, words) in pages {
            let observations = words.enumerated().map { index, word in
                RecognizedTextObservation(
                    text: word,
                    confidence: 0.9,
                    boundingBox: Rect2D(x: 0.1, y: 0.1 + 0.2 * Double(index), width: 0.4, height: 0.05)
                )
            }
            try writer.appendPage(
                bitmap: bitmap,
                dpi: 72,
                pageBoxPoints: Rect2D(x: 0, y: 0, width: Double(bitmap.width), height: Double(bitmap.height)),
                ocrLayer: observations
            )
        }
        try writer.finalize()
        return report.jbig2FallbackReason
    }

    @Test("Every page image is JBIG2, renders pixel-exact, keeps its text and makes the file smaller")
    func writerIntegration() throws {
        let jbig2URL = JBIG2TestSupport.temporaryURL("rewritten")
        let quartzURL = JBIG2TestSupport.temporaryURL("quartz")
        defer {
            try? FileManager.default.removeItem(at: jbig2URL)
            try? FileManager.default.removeItem(at: quartzURL)
        }
        let fallback = try Self.write(to: jbig2URL, rewrite: true)
        #expect(fallback == nil)
        _ = try Self.write(to: quartzURL, rewrite: false)

        let document = try #require(CGPDFDocument(jbig2URL as CFURL))
        #expect(document.numberOfPages == Self.pages.count)
        for (index, page) in Self.pages.enumerated() {
            let pdfPage = try #require(document.page(at: index + 1))
            let box = pdfPage.getBoxRect(.mediaBox)
            #expect(box == CGRect(x: 0, y: 0, width: page.bitmap.width, height: page.bitmap.height))

            // The page's only XObject is a 1-bit JBIG2 image of the bitmap's size.
            var filters: [String] = []
            var resources: CGPDFDictionaryRef?
            var objects: CGPDFDictionaryRef?
            if let dictionary = pdfPage.dictionary,
               CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources,
               CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects {
                CGPDFDictionaryApplyBlock(objects, { _, object, _ in
                    var stream: CGPDFStreamRef?
                    var filter: UnsafePointer<CChar>?
                    if CGPDFObjectGetValue(object, .stream, &stream), let stream, let info = CGPDFStreamGetDictionary(stream),
                       CGPDFDictionaryGetName(info, "Filter", &filter), let filter {
                        var width: CGPDFInteger = 0
                        var bits: CGPDFInteger = 0
                        CGPDFDictionaryGetInteger(info, "Width", &width)
                        CGPDFDictionaryGetInteger(info, "BitsPerComponent", &bits)
                        filters.append("\(String(cString: filter)) \(width) \(bits)")
                    } else {
                        filters.append("other")
                    }
                    return true
                }, nil)
            }
            #expect(filters == ["JBIG2Decode \(page.bitmap.width) 1"], "page \(index + 1)")

            let rendered = try #require(JBIG2TestSupport.render(document, pageIndex: index))
            #expect(JBIG2TestSupport.mismatches(rendered: rendered, bitmap: page.bitmap) == 0, "page \(index + 1)")
        }

        // No other image anywhere in the file.
        let bytes = try Data(contentsOf: jbig2URL)
        #expect(bytes.ranges(of: Data("/Subtype /Image".utf8)).count == Self.pages.count)
        #expect(bytes.ranges(of: Data("/JBIG2Decode".utf8)).count == Self.pages.count)
        #expect(bytes.starts(with: Data("%PDF-1.4".utf8)))

        let pdfKit = try #require(PDFDocument(url: jbig2URL))
        #expect(pdfKit.pageCount == Self.pages.count)
        for (index, page) in Self.pages.enumerated() {
            let text = pdfKit.page(at: index)?.string ?? ""
            for word in page.words { #expect(text.contains(word), "page \(index + 1) lost \(word)") }
        }

        let rewrittenSize = try #require(try FileManager.default.attributesOfItem(atPath: jbig2URL.path)[.size] as? Int)
        let quartzSize = try #require(try FileManager.default.attributesOfItem(atPath: quartzURL.path)[.size] as? Int)
        #expect(rewrittenSize < quartzSize, "JBIG2 \(rewrittenSize) bytes, Quartz \(quartzSize) bytes")
    }

    /// Two identical blank pages written through Quartz alone, which stores their image once.
    private static func twoBlankPages(at url: URL, rewrite: Bool) throws -> (BinaryBitmap, String?) {
        let blank = BinaryBitmap(width: 320, height: 240)
        var writer = try ApplePDFDocumentWriter(destinationURL: url)
        writer.skipsJBIG2Rewrite = !rewrite
        let report = writer.report
        for _ in 0..<2 {
            try writer.appendPage(bitmap: blank, dpi: 72, pageBoxPoints: Rect2D(x: 0, y: 0, width: 320, height: 240), ocrLayer: [])
        }
        try writer.finalize()
        return (blank, report.jbig2FallbackReason)
    }

    @Test("Two identical pages that share one Quartz image share one JBIG2 image")
    func sharedImage() throws {
        let quartzURL = JBIG2TestSupport.temporaryURL("shared-quartz")
        let url = JBIG2TestSupport.temporaryURL("shared")
        defer {
            try? FileManager.default.removeItem(at: quartzURL)
            try? FileManager.default.removeItem(at: url)
        }
        _ = try Self.twoBlankPages(at: quartzURL, rewrite: false)
        // The premise: Quartz wrote one image object for both pages.
        #expect(try Data(contentsOf: quartzURL).ranges(of: Data("/Subtype /Image".utf8)).count == 1)

        let (blank, fallback) = try Self.twoBlankPages(at: url, rewrite: true)
        #expect(fallback == nil)
        let bytes = try Data(contentsOf: url)
        #expect(bytes.ranges(of: Data("/Subtype /Image".utf8)).count == 1)
        #expect(bytes.ranges(of: Data("/JBIG2Decode".utf8)).count == 1)
        let document = try #require(CGPDFDocument(url as CFURL))
        #expect(document.numberOfPages == 2)
        for index in 0..<2 {
            let rendered = try #require(JBIG2TestSupport.render(document, pageIndex: index))
            #expect(JBIG2TestSupport.mismatches(rendered: rendered, bitmap: blank) == 0, "page \(index + 1)")
        }
    }

    @Test("Pages that share one image but get different replacements make the rewriter throw")
    func sharedImageWithDifferentReplacements() throws {
        let url = JBIG2TestSupport.temporaryURL("shared-different")
        defer { try? FileManager.default.removeItem(at: url) }
        let (blank, _) = try Self.twoBlankPages(at: url, rewrite: false)
        let original = try Data(contentsOf: url)
        var marked = blank
        marked[10, 10] = true
        let replacements = [blank, marked].map {
            PDFImageStreamRewriter.Replacement(data: JBIG2GenericRegionEncoder.encodeEmbeddedPage($0, dpi: 72), width: 320, height: 240)
        }
        #expect(throws: PDFImageRewriteError.self) {
            try PDFImageStreamRewriter.rewrite(fileAt: url, replacements: replacements)
        }
        #expect(try Data(contentsOf: url) == original)
    }

    @Test("When the rewrite fails, the writer keeps the Quartz PDF and its report gives the reason")
    func fallbackIsReported() throws {
        let url = JBIG2TestSupport.temporaryURL("fallback")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = JBIG2TestSupport.textLike(width: 300, height: 200, seed: 4)
        let second = JBIG2TestSupport.textLike(width: 300, height: 200, seed: 5)
        var writer = try ApplePDFDocumentWriter(destinationURL: url)
        let report = writer.report
        // The first page is drawn without a JBIG2 encoding, so the rewriter gets one replacement for two pages.
        writer.skipsJBIG2Rewrite = true
        try writer.appendPage(bitmap: first, dpi: 72, pageBoxPoints: Rect2D(x: 0, y: 0, width: 300, height: 200), ocrLayer: [])
        writer.skipsJBIG2Rewrite = false
        try writer.appendPage(bitmap: second, dpi: 72, pageBoxPoints: Rect2D(x: 0, y: 0, width: 300, height: 200), ocrLayer: [])
        try writer.finalize()

        let reason = try #require(report.jbig2FallbackReason)
        #expect(reason.contains("2 page(s) but 1 replacement"), "\(reason)")
        let bytes = try Data(contentsOf: url)
        #expect(bytes.ranges(of: Data("/JBIG2Decode".utf8)).isEmpty)
        let document = try #require(CGPDFDocument(url as CFURL))
        for (index, bitmap) in [first, second].enumerated() {
            let rendered = try #require(JBIG2TestSupport.render(document, pageIndex: index))
            #expect(JBIG2TestSupport.mismatches(rendered: rendered, bitmap: bitmap) == 0, "page \(index + 1)")
        }
    }

    @Test("A symbolic link to the PDF stays a link and its target is rewritten")
    func symbolicLink() throws {
        let target = JBIG2TestSupport.temporaryURL("link-target")
        let link = JBIG2TestSupport.temporaryURL("link")
        defer {
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.removeItem(at: target)
        }
        let bitmap = JBIG2TestSupport.textLike(width: 300, height: 200, seed: 6)
        var writer = try ApplePDFDocumentWriter(destinationURL: target)
        writer.skipsJBIG2Rewrite = true
        try writer.appendPage(bitmap: bitmap, dpi: 72, pageBoxPoints: Rect2D(x: 0, y: 0, width: 300, height: 200), ocrLayer: [])
        try writer.finalize()
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        let replacement = PDFImageStreamRewriter.Replacement(
            data: JBIG2GenericRegionEncoder.encodeEmbeddedPage(bitmap, dpi: 72), width: 300, height: 200
        )
        try PDFImageStreamRewriter.rewrite(fileAt: link, replacements: [replacement])
        let attributes = try FileManager.default.attributesOfItem(atPath: link.path)
        #expect(attributes[.type] as? FileAttributeType == .typeSymbolicLink)
        #expect(!(try Data(contentsOf: target).ranges(of: Data("/JBIG2Decode".utf8)).isEmpty))
    }

    /// Rewrites the classic xref of a Quartz PDF: `entries` maps object numbers to new 20-byte entries,
    /// and entries past the old /Size extend the table (the trailer's /Size follows).
    private static func patchXref(of url: URL, entries: [Int: String]) throws {
        var bytes = try Data(contentsOf: url)
        let xrefStart = try #require(bytes.ranges(of: Data("\nxref\n".utf8)).last).lowerBound + 1
        let tail = String(decoding: bytes[xrefStart...], as: UTF8.self)
        var lines = tail.components(separatedBy: "\n")
        // lines[0] "xref", lines[1] "0 N", then N entries, then "trailer" ...
        let count = try #require(Int(lines[1].split(separator: " ")[1]))
        var table = Array(lines[2..<(2 + count)])
        let newCount = max(count, (entries.keys.max() ?? 0) + 1)
        while table.count < newCount { table.append("0000000000 00000 f ") }
        for (number, entry) in entries { table[number] = entry }
        lines.replaceSubrange(2..<(2 + count), with: table)
        lines[1] = "0 \(newCount)"
        var newTail = lines.joined(separator: "\n")
        newTail = newTail.replacingOccurrences(of: "/Size \(count) ", with: "/Size \(newCount) ")
        bytes.replaceSubrange(xrefStart..., with: Data(newTail.utf8))
        try bytes.write(to: url)
    }

    private static func quartzPage(at url: URL, bitmap: BinaryBitmap) throws {
        var writer = try ApplePDFDocumentWriter(destinationURL: url)
        writer.skipsJBIG2Rewrite = true
        try writer.appendPage(
            bitmap: bitmap,
            dpi: 72,
            pageBoxPoints: Rect2D(x: 0, y: 0, width: Double(bitmap.width), height: Double(bitmap.height)),
            ocrLayer: [RecognizedTextObservation(text: "Delta", confidence: 0.9, boundingBox: Rect2D(x: 0.1, y: 0.1, width: 0.4, height: 0.1))]
        )
        try writer.finalize()
    }

    @Test("In-use xref entries for objects that are not in the file and not needed become free entries")
    func phantomEntries() throws {
        let url = JBIG2TestSupport.temporaryURL("phantom")
        defer { try? FileManager.default.removeItem(at: url) }
        let bitmap = JBIG2TestSupport.textLike(width: 300, height: 200, seed: 8)
        try Self.quartzPage(at: url, bitmap: bitmap)
        // As Quartz sometimes writes: an object marked in use at offset 0. Also an entry that points at
        // another object's "N G obj", and one with a generation that the object does not have.
        let original = try Data(contentsOf: url)
        let firstObject = try #require(original.ranges(of: Data("1 0 obj".utf8)).first).lowerBound
        try Self.patchXref(of: url, entries: [
            200: "0000000000 00000 n ",
            201: String(format: "%010d 00000 n ", firstObject),
            202: String(format: "%010d 00003 n ", firstObject),
        ])

        let replacement = PDFImageStreamRewriter.Replacement(
            data: JBIG2GenericRegionEncoder.encodeEmbeddedPage(bitmap, dpi: 72), width: 300, height: 200
        )
        try PDFImageStreamRewriter.rewrite(fileAt: url, replacements: [replacement])

        let bytes = try Data(contentsOf: url)
        let xref = String(decoding: bytes[try #require(bytes.ranges(of: Data("\nxref\n".utf8)).last).lowerBound...], as: UTF8.self)
        let entries = xref.components(separatedBy: "\n").dropFirst(3)
        for number in 200...202 { #expect(entries[entries.startIndex + number].hasSuffix(" f "), "entry \(number)") }
        #expect(!entries.prefix(203).contains { $0.hasPrefix("0000000000") && $0.hasSuffix(" n ") })
        let document = try #require(CGPDFDocument(url as CFURL))
        let rendered = try #require(JBIG2TestSupport.render(document, pageIndex: 0))
        #expect(JBIG2TestSupport.mismatches(rendered: rendered, bitmap: bitmap) == 0)
        #expect(PDFDocument(url: url)?.page(at: 0)?.string?.contains("Delta") == true)
    }

    @Test("A needed object whose xref entry points nowhere makes the rewriter throw")
    func missingNeededObject() throws {
        let url = JBIG2TestSupport.temporaryURL("missing-needed")
        defer { try? FileManager.default.removeItem(at: url) }
        let bitmap = JBIG2TestSupport.textLike(width: 300, height: 200, seed: 9)
        try Self.quartzPage(at: url, bitmap: bitmap)
        // The /Info dictionary is needed (the trailer refers to it); pretend it is at offset 0.
        let trailer = String(decoding: try Data(contentsOf: url).suffix(400), as: UTF8.self)
        let infoRange = try #require(trailer.range(of: #"/Info (\d+) 0 R"#, options: .regularExpression))
        let info = try #require(Int(trailer[infoRange].split(separator: " ")[1]))
        try Self.patchXref(of: url, entries: [info: "0000000000 00000 n "])
        let patched = try Data(contentsOf: url)

        let replacement = PDFImageStreamRewriter.Replacement(
            data: JBIG2GenericRegionEncoder.encodeEmbeddedPage(bitmap, dpi: 72), width: 300, height: 200
        )
        #expect(throws: PDFImageRewriteError.self) {
            try PDFImageStreamRewriter.rewrite(fileAt: url, replacements: [replacement])
        }
        #expect(try Data(contentsOf: url) == patched)
    }

    @Test("A file that is not a PDF makes the rewriter throw and stays untouched")
    func notAPDF() throws {
        let url = JBIG2TestSupport.temporaryURL("not-a-pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = Data("This is not a PDF file at all.\n".utf8)
        try original.write(to: url)
        let replacement = PDFImageStreamRewriter.Replacement(
            data: JBIG2GenericRegionEncoder.encodeEmbeddedPage(BinaryBitmap(width: 8, height: 8), dpi: 300),
            width: 8,
            height: 8
        )
        #expect(throws: PDFImageRewriteError.self) {
            try PDFImageStreamRewriter.rewrite(fileAt: url, replacements: [replacement])
        }
        #expect(try Data(contentsOf: url) == original)
    }

    @Test("A replacement of the wrong width makes the rewriter throw and leaves the Quartz PDF byte-identical")
    func wrongWidth() throws {
        let url = JBIG2TestSupport.temporaryURL("wrong-width")
        defer { try? FileManager.default.removeItem(at: url) }
        let bitmap = JBIG2TestSupport.textLike(width: 400, height: 300, seed: 3)
        var writer = try ApplePDFDocumentWriter(destinationURL: url)
        writer.skipsJBIG2Rewrite = true
        try writer.appendPage(
            bitmap: bitmap,
            dpi: 72,
            pageBoxPoints: Rect2D(x: 0, y: 0, width: 400, height: 300),
            ocrLayer: []
        )
        try writer.finalize()
        let original = try Data(contentsOf: url)

        let wrong = JBIG2TestSupport.textLike(width: 401, height: 300, seed: 3)
        let replacement = PDFImageStreamRewriter.Replacement(
            data: JBIG2GenericRegionEncoder.encodeEmbeddedPage(wrong, dpi: 72),
            width: 401,
            height: 300
        )
        #expect(throws: PDFImageRewriteError.self) {
            try PDFImageStreamRewriter.rewrite(fileAt: url, replacements: [replacement])
        }
        #expect(throws: PDFImageRewriteError.self) {
            try PDFImageStreamRewriter.rewrite(fileAt: url, replacements: [])
        }
        #expect(try Data(contentsOf: url) == original)

        // The right replacement goes through, which shows that the throws above came from the checks.
        let right = PDFImageStreamRewriter.Replacement(
            data: JBIG2GenericRegionEncoder.encodeEmbeddedPage(bitmap, dpi: 72),
            width: 400,
            height: 300
        )
        try PDFImageStreamRewriter.rewrite(fileAt: url, replacements: [right])
        let document = try #require(CGPDFDocument(url as CFURL))
        let rendered = try #require(JBIG2TestSupport.render(document, pageIndex: 0))
        #expect(JBIG2TestSupport.mismatches(rendered: rendered, bitmap: bitmap) == 0)
    }
}

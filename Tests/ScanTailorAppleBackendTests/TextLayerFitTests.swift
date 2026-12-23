import CoreGraphics
import Foundation
import PDFKit
@testable import ScanTailorAppleBackend
import ScanTailorContracts
import ScanTailorCore
import Testing

/// The invisible text layer must lie on the printed lines: each line of text as wide as its box, whatever the
/// size of the type (FINDINGS 2.1: the lines ran 8 to 20 % too wide and off the page).
@Suite("Text layer: each line fits its printed line")
struct TextLayerFitTests {

    private static let pageWidth = 432.0
    private static let pageHeight = 648.0

    /// Where a written line lies on the page, read back from the PDF (points, origin top left).
    private struct ReadBack {
        var minX: Double
        var maxX: Double
        var minY: Double
        var maxY: Double
    }

    private func writePage(_ observations: [RecognizedTextObservation]) throws -> PDFPage {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("text-layer-fit-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        var writer = try ApplePDFDocumentWriter(destinationURL: url)
        let blank = BinaryBitmap(width: Int(Self.pageWidth), height: Int(Self.pageHeight))
        try writer.appendPage(
            bitmap: blank,
            dpi: 72,
            pageBoxPoints: Rect2D(x: 0, y: 0, width: Self.pageWidth, height: Self.pageHeight),
            ocrLayer: observations
        )
        try writer.finalize()
        let data = try Data(contentsOf: url)
        let document = try #require(PDFDocument(data: data))
        return try #require(document.page(at: 0))
    }

    /// The extent of the characters of `text` on `page`, from the bounds PDFKit gives each character.
    private func readBack(_ text: String, on page: PDFPage) throws -> ReadBack {
        let pageString = try #require(page.string) as NSString
        let range = pageString.range(of: text)
        try #require(range.location != NSNotFound, "the page's text does not hold \"\(text)\"")
        var box = CGRect.null
        for index in range.location..<(range.location + range.length) {
            let bounds = page.characterBounds(at: index)
            if bounds.width > 0 { box = box.union(bounds) }
        }
        try #require(!box.isNull)
        return ReadBack(
            minX: box.minX, maxX: box.maxX,
            minY: Self.pageHeight - box.maxY, maxY: Self.pageHeight - box.minY
        )
    }

    private func normalized(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Rect2D {
        Rect2D(x: x / Self.pageWidth, y: y / Self.pageHeight, width: width / Self.pageWidth, height: height / Self.pageHeight)
    }

    /// Lines of body type, of footnote type and of a heading, each with the box its print would have.
    @Test("A line is as wide as its box, for small, body and large type",
          arguments: [
            ("Small type of a footnote, eight points high, running to the right margin", 36.0, 500.0, 360.0, 8.0),
            ("A line of body type that fills the measure of the page from edge to edge", 36.0, 100.0, 360.0, 12.0),
            ("Body type set tight", 36.0, 130.0, 70.0, 12.0),
            ("A HEADING", 96.0, 40.0, 240.0, 30.0),
            ("wide as print in a narrow face that an engine boxed generously", 36.0, 300.0, 380.0, 10.0),
          ])
    func lineFitsItsBox(text: String, x: Double, y: Double, width: Double, height: Double) throws {
        let page = try writePage([
            RecognizedTextObservation(text: text, confidence: 0.9, boundingBox: normalized(x, y, width, height))
        ])
        let found = try readBack(text, on: page)
        let tolerance = 0.02 * width
        #expect(abs(found.minX - x) <= tolerance, "the line starts at \(found.minX), its box at \(x)")
        #expect(abs(found.maxX - (x + width)) <= tolerance, "the line ends at \(found.maxX), its box at \(x + width)")
        #expect(found.maxX <= Self.pageWidth, "the line runs past the page's right edge")
        // The line stands in the rows of its box.
        #expect(found.minY >= y - 0.35 * height && found.maxY <= y + 1.35 * height,
                "the line stands at \(found.minY) to \(found.maxY), its box at \(y) to \(y + height)")
    }

    @Test("A box given in points fits as one given as shares of the page")
    func pointBoxFits() throws {
        let text = "A line whose box is given in points"
        let page = try writePage([
            RecognizedTextObservation(text: text, confidence: 0.9, boundingBox: Rect2D(x: 40, y: 200, width: 300, height: 9))
        ])
        let found = try readBack(text, on: page)
        #expect(abs(found.minX - 40) <= 6)
        #expect(abs(found.maxX - 340) <= 6)
    }

    @Test("Every line of a page of small type is found whole, none past the right edge")
    func pageOfSmallType() throws {
        // 40 lines of 8 pt type on a measure that ends 20 pt from the edge: with the old layer most of them
        // ran past the edge, and the words at their ends could not be found.
        var observations: [RecognizedTextObservation] = []
        var texts: [String] = []
        for line in 0..<40 {
            let text = "line \(line) of a page set in small type whose last word is asignar\(line)"
            texts.append(text)
            observations.append(RecognizedTextObservation(
                text: text, confidence: 0.9,
                boundingBox: normalized(30, 40 + Double(line) * 12, 382, 8)
            ))
        }
        let page = try writePage(observations)
        let pageString = try #require(page.string)
        for (line, text) in texts.enumerated() {
            #expect(pageString.contains("asignar\(line)"), "the last word of line \(line) is not in the page's text")
            let found = try readBack(text, on: page)
            #expect(abs(found.maxX - 412) <= 0.02 * 382, "line \(line) ends at \(found.maxX), its box at 412")
        }
    }

    @Test("The letters of a line stand side by side, as the font sets them", arguments: [
        ("think", 18.0), ("small type of a footnote, eight points high", 140.0),
    ])
    func lettersAdjoin(text: String, width: Double) throws {
        // The old layer drew each glyph at the size of its box but advanced by the width of 12 pt type: it moved the
        // letters by up to 186 thousandths of the type size, and `pdftotext -raw` read "th in k". PDFKit closes such
        // gaps in the bounds it gives, so the moves are read from the page's content.
        let page = try writePage([
            RecognizedTextObservation(text: text, confidence: 0.9, boundingBox: normalized(100, 100, width, 7))
        ])
        let content = try readContent(of: page)
        #expect(content.textObjects == 1)
        #expect(content.largestMove <= 5, "a letter is moved by \(content.largestMove) thousandths of the type size")
        #expect(page.string?.contains(text) == true)
    }

    @Test("A word with fi or fl is written letter by letter, in one text object")
    func noLigatures() throws {
        // Helvetica has glyphs for "fi" and "fl". Core Text used them, and Quartz wrote each as a text object of
        // its own in a second font with the letters as replacement text: poppler then reads "classi", "fi",
        // "catory" as three pieces, and a search for "classificatory" finds nothing.
        let page = try writePage([RecognizedTextObservation(
            text: "the classificatory definition of a reflex, affirmed and baffling",
            confidence: 0.9, boundingBox: normalized(36, 100, 330, 12)
        )])
        let content = try readContent(of: page)
        #expect(content.textObjects == 1, "the line is written as \(content.textObjects) text objects")
        #expect(content.markedSpans == 0, "the line holds \(content.markedSpans) spans of replacement text (ligatures)")
        let text = try #require(page.string)
        #expect(text.contains("classificatory definition of a reflex, affirmed and baffling"))
    }

    /// Found by review: Quartz writes a decomposed accent, a soft hyphen and U+FFFE (which the Apple engine once gave)
    /// with replacement text, and poppler reads the word in pieces: "caf", "é".
    @Test("Accents and soft hyphens do not break a word", arguments: [
        ("un cafe\u{301} noir", "un café noir"), ("\u{3B1}\u{313}\u{301}nqrwpos a\u{308}hnlich", "ἄnqrwpos ähnlich"),
        ("a photo\u{AD}graph here", "a photograph here"), ("a photo\u{FFFE}graph here", "a photograph here"),
    ])
    func wordsStayWhole(text: String, written: String) throws {
        let page = try writePage([
            RecognizedTextObservation(text: text, confidence: 0.9, boundingBox: normalized(36, 100, 330, 12)),
            RecognizedTextObservation(text: "\u{AD}", confidence: 0.9, boundingBox: normalized(36, 300, 60, 12)),
        ])
        let content = try readContent(of: page)
        #expect(content.markedSpans == 0, "the line holds \(content.markedSpans) spans of replacement text")
        #expect(page.string?.unicodeScalars.elementsEqual(written.unicodeScalars) == true, "the page reads \(page.string ?? "nothing")")
    }

    /// What the page's content stream holds of text.
    private final class Content {
        var textObjects = 0
        /// Spans that carry replacement text: an extractor reads each as a piece of its own.
        var markedSpans = 0
        /// The farthest a letter is moved from where the font would set it, in thousandths of the type size.
        var largestMove = 0.0
    }

    private func readContent(of page: PDFPage) throws -> Content {
        let content = Content()
        let table = try #require(CGPDFOperatorTableCreate())
        CGPDFOperatorTableSetCallback(table, "BT") { _, info in
            Unmanaged<Content>.fromOpaque(info!).takeUnretainedValue().textObjects += 1
        }
        CGPDFOperatorTableSetCallback(table, "BDC") { _, info in
            Unmanaged<Content>.fromOpaque(info!).takeUnretainedValue().markedSpans += 1
        }
        CGPDFOperatorTableSetCallback(table, "TJ") { scanner, info in
            let content = Unmanaged<Content>.fromOpaque(info!).takeUnretainedValue()
            var pieces: CGPDFArrayRef?
            guard CGPDFScannerPopArray(scanner, &pieces), let pieces else { return }
            for index in 0..<CGPDFArrayGetCount(pieces) {
                var move: CGPDFReal = 0
                if CGPDFArrayGetNumber(pieces, index, &move) { content.largestMove = max(content.largestMove, abs(Double(move))) }
            }
        }
        let stream = CGPDFContentStreamCreateWithPage(try #require(page.pageRef))
        let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(content).toOpaque())
        #expect(CGPDFScannerScan(scanner))
        CGPDFScannerRelease(scanner)
        CGPDFContentStreamRelease(stream)
        return content
    }

    /// Found by review: Core Text draws a character that no other font has with Apple Color Emoji, as a picture, and a
    /// picture is painted whatever the text mode.
    @Test("The hidden text leaves no ink on the page, colour emoji included", arguments: [
        "good \u{2B50} word", "good \u{26AB} word", "good \u{2705}\u{2757} word", "good \u{2764}\u{FE0F} word", "good \u{A9}\u{FE0F} word",
        "good 1\u{FE0F}\u{20E3} word", "good \u{1F1EE}\u{1F1F9} word", "good \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} word",
        "good \u{1F44D}\u{1F3FD} word", "good \u{260E}\u{25CF}\u{2764} word", "\u{2B50} good word \u{2B50}",
    ])
    func hiddenTextLeavesNoInk(text: String) throws {
        let page = try writePage([
            RecognizedTextObservation(text: text, confidence: 0.9, boundingBox: normalized(36, 100, 330, 12)),
            RecognizedTextObservation(text: "\u{2B50}\u{2B50}", confidence: 0.9, boundingBox: normalized(36, 300, 60, 30)),
        ])
        #expect(try inkedPixels(of: page) == 0)
        // The words of the line are still there and still fill its box.
        let first = try readBack("good", on: page), last = try readBack("word", on: page)
        if text.hasPrefix("good") { #expect(abs(first.minX - 36) <= 6, "the line starts at \(first.minX), its box at 36") }
        if text.hasSuffix("word") { #expect(abs(last.maxX - 366) <= 6, "the line ends at \(last.maxX), its box at 366") }
    }

    /// Pixels of the page, drawn at 144 dpi on white, that are not white.
    private func inkedPixels(of page: PDFPage) throws -> Int {
        let width = Int(Self.pageWidth) * 2, height = Int(Self.pageHeight) * 2
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ), let page = page.pageRef else { return false }
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: 2, y: 2)
            context.drawPDFPage(page)
            return true
        }
        try #require(isDrawn)
        return stride(from: 0, to: pixels.count, by: 4).count { pixels[$0] < 255 || pixels[$0 + 1] < 255 || pixels[$0 + 2] < 255 }
    }

    @Test("A slanted line, whose box is far taller than its type, is not set in type as tall as the box")
    func slantedLineKeepsItsTypeSize() throws {
        // On a camera page a line that climbs across the page has a box two or three times as tall as its type.
        // Type as tall as that box and squeezed to the line's width has word spaces so small against its size
        // that pdftotext -raw joins the words (keenan.1993: "whenoneactsoutofignorance").
        let text = "when one acts out of ignorance, the ignorance causes the subsequent error"
        func height(ofBox boxHeight: Double) throws -> (height: Double, middle: Double) {
            let page = try writePage([
                RecognizedTextObservation(text: text, confidence: 0.9, boundingBox: normalized(40, 200, 300, boxHeight))
            ])
            let found = try readBack(text, on: page)
            #expect(abs(found.maxX - 340) <= 6, "the line ends at \(found.maxX), its box at 340")
            return (found.maxY - found.minY, (found.minY + found.maxY) / 2)
        }
        let snug = try height(ofBox: 10)
        let slanted = try height(ofBox: 30)
        #expect(slanted.height <= 1.4 * snug.height,
                "type \(slanted.height) pt tall in the tall box, \(snug.height) pt in the snug one")
        #expect(abs(slanted.middle - 215) <= 5, "the line stands at \(slanted.middle), the middle of its box at 215")
    }
}

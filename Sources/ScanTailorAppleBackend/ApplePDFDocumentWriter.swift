import CoreGraphics
import CoreText
import Foundation
import ScanTailorContracts
import ScanTailorCore

/// Apple CoreGraphics / CoreText implementation of `PDFDocumentWriter` (`~Copyable`).
///
/// Writes 1-bit monochrome (`BitsPerComponent = 1`, `DeviceGray`) page rasters at 300 DPI
/// along with an invisible, selectable, searchable OCR text layer (`CGTextDrawingMode.invisible`):
/// each recognized line is written over its printed line, at the line's height and stretched or squeezed to
/// the line's width.
///
/// The pages are drawn through Quartz, which compresses the images with Flate. Each page's bitmap is also
/// encoded as a lossless JBIG2 generic region, and `finalize()` swaps the Quartz image streams for those
/// (`PDFImageStreamRewriter`). The page images then take about a third of the space; the whole file comes
/// to about 40 % of its Quartz size, since the text layer and its font stay as they are. If that rewrite fails, the
/// Quartz file stays as the output (valid, only larger) and `report` says why.
public struct ApplePDFDocumentWriter: PDFDocumentWriter, ~Copyable {

    /// Output file URL where the PDF is written.
    public let destinationURL: URL

    /// Number of pages appended so far.
    public private(set) var pageCount: Int = 0

    private let pdfContext: CGContext
    private let baseOCRFont: CTFont
    private var isFinalized: Bool = false

    /// Each appended page's image as JBIG2, in page order.
    private var jbig2Pages: [PDFImageStreamRewriter.Replacement] = []

    /// Leaves the Quartz images in place (for tests that compare with the rewritten file).
    var skipsJBIG2Rewrite = false

    /// What `finalize()` did with the page images. Keep a reference before handing the writer on:
    /// `finalize()` consumes the writer, and the report outlives it.
    public let report = ApplePDFWriteReport()

    /// Creates a new PDF document writer targeting `destinationURL`.
    /// - Parameters:
    ///   - destinationURL: File URL for the output PDF document.
    ///   - title: Optional PDF document title metadata.
    ///   - author: Optional PDF document author metadata.
    ///   - creator: Creator application string (default: `"ScanTailorReborn"`).
    /// - Throws: `PDFWriteError.destinationInitializationFailed` if the PDF stream cannot be opened.
    public init(
        destinationURL: URL,
        title: String? = nil,
        author: String? = nil,
        creator: String = "ScanTailorReborn"
    ) throws(PDFWriteError) {
        let parentDir = destinationURL.deletingLastPathComponent()
        if !parentDir.path.isEmpty && !FileManager.default.fileExists(atPath: parentDir.path) {
            do {
                try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            } catch {
                throw .destinationInitializationFailed(url: destinationURL)
            }
        }

        var auxInfo: [CFString: Any] = [
            kCGPDFContextCreator: creator
        ]
        if let title {
            auxInfo[kCGPDFContextTitle] = title
        }
        if let author {
            auxInfo[kCGPDFContextAuthor] = author
        }

        guard let consumer = CGDataConsumer(url: destinationURL as CFURL),
              let context = CGContext(consumer: consumer, mediaBox: nil, auxInfo as CFDictionary)
        else {
            throw .destinationInitializationFailed(url: destinationURL)
        }

        self.destinationURL = destinationURL
        self.pdfContext = context
        self.baseOCRFont = CTFontCreateWithName("Helvetica" as CFString, 12.0, nil)
    }

    /// Appends a 1-bit monochrome page with an invisible searchable OCR text layer.
    /// - Parameters:
    ///   - bitmap: The 1-bit monochrome page image (typically 300 DPI).
    ///   - dpi: Image resolution in dots per inch (typically 300).
    ///   - pageBoxPoints: PDF page boundaries in 72 DPI points (e.g., `Rect2D(x: 0, y: 0, width: 432, height: 648)`).
    ///   - ocrLayer: Recognized text observations to embed as an invisible searchable text layer.
    /// - Throws: `PDFWriteError` if page encoding or addition fails.
    public mutating func appendPage(
        bitmap: borrowing BinaryBitmap,
        dpi: Int,
        pageBoxPoints: Rect2D,
        ocrLayer: [RecognizedTextObservation]
    ) throws(PDFWriteError) {
        guard !isFinalized else {
            throw .pageAdditionFailed(pageIndex: pageCount, reason: "Cannot append page after PDF writer has been finalized")
        }

        guard pageBoxPoints.width > 0 && pageBoxPoints.height > 0 else {
            throw .pageAdditionFailed(
                pageIndex: pageCount,
                reason: "Invalid pageBoxPoints dimensions: \(pageBoxPoints.width)x\(pageBoxPoints.height)"
            )
        }

        guard dpi > 0 else {
            throw .pageAdditionFailed(pageIndex: pageCount, reason: "Invalid DPI: \(dpi)")
        }

        guard let cgImage = BinaryBitmapCGImageBridge.make1BitCGImage(from: bitmap) else {
            throw .encodingFailed(reason: "Failed to create 1-bit CGImage from BinaryBitmap (\(bitmap.width)x\(bitmap.height))")
        }

        var mediaBox = CGRect(
            x: pageBoxPoints.minX,
            y: pageBoxPoints.minY,
            width: pageBoxPoints.width,
            height: pageBoxPoints.height
        )
        let pageInfo: [CFString: Any] = [
            kCGPDFContextMediaBox: Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)
        ]

        pdfContext.beginPDFPage(pageInfo as CFDictionary)

        // 1. Draw the 1-bit monochrome page raster crisply without interpolation blurring.
        pdfContext.saveGState()
        pdfContext.interpolationQuality = .none
        pdfContext.setShouldAntialias(false)
        pdfContext.draw(cgImage, in: mediaBox)
        pdfContext.restoreGState()

        // 2. Draw the invisible searchable OCR text layer aligned with the visible glyphs.
        if !ocrLayer.isEmpty {
            drawInvisibleOCRLayer(ocrLayer, in: pageBoxPoints)
        }

        pdfContext.endPDFPage()
        if !skipsJBIG2Rewrite {
            jbig2Pages.append(PDFImageStreamRewriter.Replacement(
                data: JBIG2GenericRegionEncoder.encodeEmbeddedPage(bitmap, dpi: dpi),
                width: bitmap.width,
                height: bitmap.height
            ))
        }
        pageCount += 1
    }

    /// Finalizes the PDF document, closes streams, and writes the trailer dictionary, then replaces the
    /// page images with their JBIG2 encodings. If that replacement fails, the Quartz file is kept and
    /// `report.jbig2FallbackReason` says why; it is not an error.
    /// Consumes `self` so no further operations can occur on this document writer.
    /// - Throws: `PDFWriteError` if final disk write fails.
    public consuming func finalize() throws(PDFWriteError) {
        guard !isFinalized else { return }
        pdfContext.closePDF()
        isFinalized = true

        guard FileManager.default.fileExists(atPath: destinationURL.path) else {
            throw .finalizationFailed(reason: "Output PDF file was not written to \(destinationURL.path)")
        }

        guard !skipsJBIG2Rewrite, pageCount > 0 else { return }
        do {
            try PDFImageStreamRewriter.rewrite(fileAt: destinationURL, replacements: jbig2Pages)
        } catch {
            report.recordFallback(error.reason)
        }
    }

    deinit {
        if !isFinalized {
            pdfContext.closePDF()
        }
    }

    // MARK: - Private Helpers

    /// The narrowest printed type, as a share of the base font's width at the same height, that a line's box
    /// is trusted to show. Below it the box is taken to be taller than the type (a slanted line).
    private static let narrowestTypeAgainstBaseFont: CGFloat = 0.8

    private func drawInvisibleOCRLayer(
        _ observations: [RecognizedTextObservation],
        in pageBox: Rect2D
    ) {
        pdfContext.saveGState()
        pdfContext.setTextDrawingMode(.invisible)

        for obs in observations {
            let trimmed = Self.wholeWords(obs.text).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let box = obs.boundingBox
            guard box.width > 0 && box.height > 0 else { continue }

            // Determine whether observation boundingBox is in normalized [0, 1] top-left space
            // (as returned by AppleVisionOCREngine) or already in top-left PDF point coordinates.
            let isNormalized = (box.maxX <= 1.001 && box.maxY <= 1.001)

            let pdfX: Double
            let pdfY: Double
            let pdfWidth: Double
            let pdfHeight: Double

            if isNormalized {
                pdfX = pageBox.minX + box.minX * pageBox.width
                pdfY = pageBox.minY + (1.0 - box.maxY) * pageBox.height
                pdfWidth = box.width * pageBox.width
                pdfHeight = box.height * pageBox.height
            } else {
                pdfX = pageBox.minX + box.minX
                pdfY = pageBox.minY + (pageBox.height - box.maxY)
                pdfWidth = box.width
                pdfHeight = box.height
            }

            guard pdfWidth > 0.5 && pdfHeight > 0.5 else { continue }

            // One font object for the whole document: every line is set in the base font (12 pt Helvetica) and
            // brought to the size and width of its printed line by the transformation matrix of the page, not by
            // the text matrix. A text matrix scales the glyphs but Quartz writes their advances unscaled, so a
            // line came out as wide as its text in 12 pt type whatever its box (FINDINGS 2.1).
            guard let line = invisibleLine(trimmed) else { continue }
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let naturalWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            guard naturalWidth > 0.1 else { continue }

            // The type is as tall as the box allows, but no taller than a quarter above what the line's width
            // gives: the box of a slanted line (a camera page) is two or three times as tall as its type, and
            // type that tall, squeezed to the line's width, has word spaces so small against its size that
            // `pdftotext -raw` joins the words. Such a line stands in the middle of its box.
            let targetHeight = CGFloat(pdfHeight) * 0.85
            let horizontalScale = CGFloat(pdfWidth) / naturalWidth
            let verticalScale = min(max(0.1, targetHeight / 12.0), horizontalScale / Self.narrowestTypeAgainstBaseFont)
            let baselineY = CGFloat(pdfY) + max(0, (targetHeight - 12.0 * verticalScale) / 2)
                + max(0, descent * verticalScale)

            pdfContext.saveGState()
            pdfContext.translateBy(x: CGFloat(pdfX), y: baselineY)
            pdfContext.scaleBy(x: horizontalScale, y: verticalScale)
            pdfContext.textMatrix = .identity
            pdfContext.textPosition = .zero
            CTLineDraw(line, pdfContext)
            pdfContext.restoreGState()
        }

        pdfContext.restoreGState()
    }

    /// The text without what breaks its words in the PDF. Quartz writes a letter with a combining accent, a soft hyphen
    /// and U+FFFE (no character; the Apple engine once gave it) with replacement text of their own, and an extractor
    /// reads the word in pieces. So accents are joined to their letters (NFC) and the other two left out.
    private static func wholeWords(_ text: String) -> String {
        let kept = text.precomposedStringWithCanonicalMapping.unicodeScalars.filter { $0 != "\u{AD}" && $0 != "\u{FFFE}" }
        return String(String.UnicodeScalarView(kept))
    }

    /// The text as a line in the base font that leaves no ink, or `nil` if nothing is left of it.
    ///
    /// Core Text falls back to Apple Color Emoji for a character no other font has (a star, a check mark), and a
    /// glyph of a colour font is a picture: Quartz paints it even in the invisible mode. Such characters become spaces;
    /// the rest of the line stays and still fills the box. The font is asked, not a list of characters: which of them
    /// fall to the colour font depends on the fonts of the system.
    private func invisibleLine(_ text: String) -> CTLine? {
        // Without the variation selector that asks for the colour form, a sign such as © or ❤ keeps its plain glyph.
        let text = NSMutableString(string: text.replacingOccurrences(of: "\u{FE0F}", with: ""))
        while text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
            guard let line = baseFontLine(text as String) else { return nil }
            let painted = (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).filter(Self.isInColour).map(CTRunGetStringRange)
            if painted.isEmpty { return line }
            // From the end, so that the ranges before stay valid. Every turn leaves fewer characters that are no spaces.
            for range in painted.sorted(by: { $0.location > $1.location }) {
                text.replaceCharacters(in: NSRange(location: range.location, length: range.length), with: " ")
            }
        }
        return nil
    }

    private static func isInColour(_ run: CTRun) -> Bool {
        let attributes = CTRunGetAttributes(run) as NSDictionary
        guard let font = attributes[kCTFontAttributeName] else { return false }
        return CTFontGetSymbolicTraits(font as! CTFont).contains(.traitColorGlyphs)
    }

    private func baseFontLine(_ text: String) -> CTLine? {
        // No ligatures: Quartz writes a ligature glyph ("fi", "fl") as a text object of its own with the
        // letters as replacement text, and poppler then reads the word in three pieces.
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: baseOCRFont,
            kCTLigatureAttributeName: 0
        ]
        return CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attributes as CFDictionary)
            .map(CTLineCreateWithAttributedString)
    }
}

/// What `ApplePDFDocumentWriter.finalize()` did with the page images, readable after the writer is gone.
public final class ApplePDFWriteReport: @unchecked Sendable {
    private let lock = NSLock()
    private var fallbackReason: String?

    public init() {}

    /// Why the page images were left as Quartz wrote them (Flate) instead of JBIG2; `nil` when the
    /// rewrite succeeded or has not run.
    public var jbig2FallbackReason: String? {
        lock.withLock { fallbackReason }
    }

    func recordFallback(_ reason: String) {
        lock.withLock { fallbackReason = reason }
    }
}

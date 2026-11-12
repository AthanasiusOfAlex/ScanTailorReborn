import CoreGraphics
import Foundation
import PDFKit
import ScanTailorContracts

/// Apple CoreGraphics / PDFKit implementation of `PDFSourceReader`.
///
/// Rasterizes PDF pages into planar 8-bit `GrayscaleBuffer` instances at arbitrary target DPI
/// (typically 600 DPI) with white background fill, proper `/CropBox` and `/Rotate` handling,
/// and lock-free thread-safe concurrency.
public struct ApplePDFSourceReader: PDFSourceReader, Sendable {

    /// File URL of the source PDF document.
    public let sourceURL: URL

    /// Total number of pages available in the source PDF document.
    public let pageCount: Int

    /// Opens and validates a PDF document at the specified file URL.
    /// - Parameter url: File URL of the input PDF.
    /// - Throws: `PDFReadError.fileNotFound` if the file does not exist, or `PDFReadError.invalidPDF`
    ///   if the file cannot be parsed as a valid non-empty PDF document.
    public init(url: URL) throws(PDFReadError) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw .fileNotFound(url: url)
        }

        guard let document = CGPDFDocument(url as CFURL) else {
            throw .invalidPDF(reason: "CoreGraphics could not open PDF document at \(url.path)")
        }

        let count = document.numberOfPages
        guard count > 0 else {
            throw .invalidPDF(reason: "PDF document contains 0 pages")
        }

        self.sourceURL = url
        self.pageCount = count
    }

    /// Returns the effective visual page box in 72 DPI PDF points `(0, 0, width, height)` for the 0-based page index,
    /// accounting for `/CropBox`, `/MediaBox`, and `/Rotate`.
    /// - Parameter index: 0-based page index.
    /// - Returns: Effective page dimensions in 72 DPI points.
    /// - Throws: `PDFReadError` if the index is out of bounds or the page dictionary is unreadable.
    public func pageBoxPoints(at index: Int) throws(PDFReadError) -> Rect2D {
        guard index >= 0 && index < pageCount else {
            throw .pageOutOfBounds(index: index, total: pageCount)
        }

        guard let document = CGPDFDocument(sourceURL as CFURL),
              let page = document.page(at: index + 1)
        else {
            throw .rasterizationFailed(reason: "Unable to open PDF page at index \(index)")
        }

        let cropBox = page.getBoxRect(.cropBox)
        let mediaBox = page.getBoxRect(.mediaBox)
        let rawBox = (!cropBox.isEmpty && cropBox.width > 0 && cropBox.height > 0) ? cropBox : mediaBox

        guard rawBox.width > 0 && rawBox.height > 0 else {
            throw .rasterizationFailed(reason: "PDF page \(index) has zero-sized media/crop box")
        }

        let rotation = ((Int(page.rotationAngle) % 360) + 360) % 360
        let isQuarterTurn = (rotation == 90 || rotation == 270)
        let effectiveWidth = Double(isQuarterTurn ? rawBox.height : rawBox.width)
        let effectiveHeight = Double(isQuarterTurn ? rawBox.width : rawBox.height)

        return Rect2D(x: 0, y: 0, width: effectiveWidth, height: effectiveHeight)
    }

    /// Rasterizes the page at `index` (0-based) into an 8-bit planar grayscale buffer at `targetDPI`.
    /// - Parameters:
    ///   - index: 0-based page index.
    ///   - targetDPI: Target raster resolution (e.g., 600).
    /// - Returns: An 8-bit planar `GrayscaleBuffer` with top-left pixel origin.
    /// - Throws: `PDFReadError` if the page cannot be accessed or rasterized.
    public func rasterizePage(at index: Int, targetDPI: Int) async throws(PDFReadError) -> GrayscaleBuffer {
        guard index >= 0 && index < pageCount else {
            throw .pageOutOfBounds(index: index, total: pageCount)
        }

        guard targetDPI > 0 else {
            throw .rasterizationFailed(reason: "Invalid targetDPI (\(targetDPI)); must be > 0")
        }

        if Task.isCancelled {
            throw .rasterizationFailed(reason: "Rasterization task was cancelled")
        }

        // Open an independent CGPDFDocument handle per call so concurrent task groups
        // can rasterize multiple pages in parallel without CGPDFDocument lock contention.
        guard let document = CGPDFDocument(sourceURL as CFURL),
              let page = document.page(at: index + 1)
        else {
            throw .rasterizationFailed(reason: "Could not access page \(index + 1) in PDF document")
        }

        let cropBox = page.getBoxRect(.cropBox)
        let mediaBox = page.getBoxRect(.mediaBox)
        let rawBox = (!cropBox.isEmpty && cropBox.width > 0 && cropBox.height > 0) ? cropBox : mediaBox

        guard rawBox.width > 0 && rawBox.height > 0 else {
            throw .rasterizationFailed(reason: "PDF page \(index) has invalid box dimensions: \(rawBox)")
        }

        let rotation = ((Int(page.rotationAngle) % 360) + 360) % 360
        let isQuarterTurn = (rotation == 90 || rotation == 270)
        let effectiveWidthPoints = isQuarterTurn ? rawBox.height : rawBox.width
        let effectiveHeightPoints = isQuarterTurn ? rawBox.width : rawBox.height

        let scale = CGFloat(targetDPI) / 72.0
        let pixelWidth = max(1, Int((effectiveWidthPoints * scale).rounded()))
        let pixelHeight = max(1, Int((effectiveHeightPoints * scale).rounded()))
        return try Self.render(
            page, box: rawBox, rotation: rotation, pixelWidth: pixelWidth, pixelHeight: pixelHeight, dpi: targetDPI, interpolate: true
        )
    }

    /// Returns the page on the pixel grid of its own scan when it is a single 1-bit image filling the page.
    ///
    /// The page is drawn so that the image's own rectangle, read from the content stream, lands exactly on a
    /// raster of the image's pixel size. A page-sized raster would not do: scanners round the page box, the image
    /// is then a fraction of a pixel wider than the page, and resampling it by that fraction blurs the dither
    /// this raster exists to preserve.
    public func nativeRaster(at index: Int) async throws(PDFReadError) -> GrayscaleBuffer? {
        guard index >= 0 && index < pageCount,
              let document = CGPDFDocument(sourceURL as CFURL),
              let page = document.page(at: index + 1),
              let image = Self.soleBilevelImage(of: page),
              let placement = Self.soleImagePlacement(on: page)
        else { return nil }

        // An upright, unmirrored image.
        let tolerance = 1e-6 * max(abs(placement.a), abs(placement.d))
        guard placement.a > 0, placement.d > 0, abs(placement.b) <= tolerance, abs(placement.c) <= tolerance else { return nil }
        let imageRect = CGRect(x: placement.tx, y: placement.ty, width: placement.a, height: placement.d)

        // It must cover the page box, or the native raster would show another part of the page than the
        // ordinary one.
        let cropBox = page.getBoxRect(.cropBox)
        let mediaBox = page.getBoxRect(.mediaBox)
        let rawBox = (!cropBox.isEmpty && cropBox.width > 0 && cropBox.height > 0) ? cropBox : mediaBox
        guard rawBox.width > 0 && rawBox.height > 0 else { return nil }
        let slackX = 0.005 * rawBox.width
        let slackY = 0.005 * rawBox.height
        guard abs(imageRect.minX - rawBox.minX) <= slackX, abs(imageRect.maxX - rawBox.maxX) <= slackX,
              abs(imageRect.minY - rawBox.minY) <= slackY, abs(imageRect.maxY - rawBox.maxY) <= slackY
        else { return nil }

        let nativeDPI = Int((Double(image.width) * 72.0 / Double(imageRect.width)).rounded())
        guard nativeDPI >= 50 && nativeDPI <= 2400 else { return nil }

        // Drawn unrotated on the image's grid, then turned in memory: both steps are exact.
        let upright = try Self.render(
            page, box: imageRect, rotation: 0, pixelWidth: image.width, pixelHeight: image.height, dpi: nativeDPI, interpolate: false
        )
        let rotation = ((Int(page.rotationAngle) % 360) + 360) % 360
        return Self.rotated(upright, clockwiseDegrees: rotation)
    }

    /// The transform that places the page's only drawn XObject, in page space: the image's unit square mapped
    /// through it is the rectangle the image covers. `nil` when the page draws none, or more than one.
    private static func soleImagePlacement(on page: CGPDFPage) -> CGAffineTransform? {
        final class State {
            var transform = CGAffineTransform.identity
            var saved: [CGAffineTransform] = []
            var placements: [CGAffineTransform] = []
        }
        guard let table = CGPDFOperatorTableCreate() else { return nil }
        CGPDFOperatorTableSetCallback(table, "q") { _, info in
            let state = Unmanaged<State>.fromOpaque(info!).takeUnretainedValue()
            state.saved.append(state.transform)
        }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in
            let state = Unmanaged<State>.fromOpaque(info!).takeUnretainedValue()
            if let last = state.saved.popLast() { state.transform = last }
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            let state = Unmanaged<State>.fromOpaque(info!).takeUnretainedValue()
            var values = [CGPDFReal](repeating: 0, count: 6)
            for i in stride(from: 5, through: 0, by: -1) {
                guard CGPDFScannerPopNumber(scanner, &values[i]) else { return }
            }
            let matrix = CGAffineTransform(a: values[0], b: values[1], c: values[2], d: values[3], tx: values[4], ty: values[5])
            state.transform = matrix.concatenating(state.transform)
        }
        CGPDFOperatorTableSetCallback(table, "Do") { _, info in
            let state = Unmanaged<State>.fromOpaque(info!).takeUnretainedValue()
            state.placements.append(state.transform)
        }

        let state = State()
        let stream = CGPDFContentStreamCreateWithPage(page)
        let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(state).toOpaque())
        let scanned = CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
        CGPDFContentStreamRelease(stream)
        CGPDFOperatorTableRelease(table)
        guard scanned, state.placements.count == 1 else { return nil }
        return state.placements[0]
    }

    /// `source` turned clockwise by a multiple of 90 degrees.
    private static func rotated(_ source: GrayscaleBuffer, clockwiseDegrees: Int) -> GrayscaleBuffer {
        let width = source.width
        let height = source.height
        switch clockwiseDegrees {
        case 90, 270:
            var output = GrayscaleBuffer(width: height, height: width, dpi: source.dpi, initialValue: 255)
            for y in 0..<width {
                for x in 0..<height {
                    let sourceX = clockwiseDegrees == 90 ? y : width - 1 - y
                    let sourceY = clockwiseDegrees == 90 ? height - 1 - x : x
                    output.pixels[y * height + x] = source.pixels[sourceY * width + sourceX]
                }
            }
            return output
        case 180:
            var output = source
            output.pixels.reverse()
            return output
        default:
            return source
        }
    }

    /// The size of the page's only image when the page draws nothing else that is stored as an object: one
    /// image XObject of one bit per pixel, and no forms.
    private static func soleBilevelImage(of page: CGPDFPage) -> (width: Int, height: Int)? {
        guard let dictionary = page.dictionary else { return nil }
        var resources: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources else { return nil }
        var objects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return nil }

        var images: [(width: Int, height: Int, bilevel: Bool)] = []
        var others = 0
        CGPDFDictionaryApplyBlock(objects, { _, object, _ in
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let info = CGPDFStreamGetDictionary(stream)
            else {
                others += 1
                return true
            }
            var subtype: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(info, "Subtype", &subtype), let subtype, strcmp(subtype, "Image") == 0 else {
                others += 1
                return true
            }
            var width: CGPDFInteger = 0
            var height: CGPDFInteger = 0
            var bits: CGPDFInteger = 0
            var isMask: CGPDFBoolean = 0
            CGPDFDictionaryGetInteger(info, "Width", &width)
            CGPDFDictionaryGetInteger(info, "Height", &height)
            CGPDFDictionaryGetInteger(info, "BitsPerComponent", &bits)
            CGPDFDictionaryGetBoolean(info, "ImageMask", &isMask)
            images.append((Int(width), Int(height), bits == 1 || isMask != 0))
            return true
        }, nil)

        guard others == 0, images.count == 1, let image = images.first, image.bilevel,
              image.width > 0, image.height > 0
        else { return nil }
        return (image.width, image.height)
    }

    /// Draws `page` into a gray raster of exactly `pixelWidth` × `pixelHeight` pixels.
    private static func render(
        _ page: CGPDFPage,
        box rawBox: CGRect,
        rotation: Int,
        pixelWidth: Int,
        pixelHeight: Int,
        dpi: Int,
        interpolate: Bool
    ) throws(PDFReadError) -> GrayscaleBuffer {
        let isQuarterTurn = (rotation == 90 || rotation == 270)
        let effectiveWidthPoints = isQuarterTurn ? rawBox.height : rawBox.width
        let effectiveHeightPoints = isQuarterTurn ? rawBox.width : rawBox.height

        var buffer = GrayscaleBuffer(
            width: pixelWidth,
            height: pixelHeight,
            dpi: dpi,
            initialValue: 255
        )

        let colorSpace = CGColorSpaceCreateDeviceGray()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)

        let rendered: Bool = buffer.withUnsafeMutableBytes { rawBytes in
            guard let baseAddress = rawBytes.baseAddress,
                  let context = CGContext(
                      data: baseAddress,
                      width: pixelWidth,
                      height: pixelHeight,
                      bitsPerComponent: 8,
                      bytesPerRow: pixelWidth,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo.rawValue
                  )
            else {
                return false
            }

            // Fill background with pure white (255) before drawing PDF page contents
            context.setFillColor(gray: 1.0, alpha: 1.0)
            context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

            context.interpolationQuality = interpolate ? .high : .none
            context.setShouldAntialias(interpolate)
            context.setShouldSmoothFonts(false)

            context.saveGState()

            // Scale from PDF point dimensions to exact target pixel dimensions
            let scaleX = CGFloat(pixelWidth) / effectiveWidthPoints
            let scaleY = CGFloat(pixelHeight) / effectiveHeightPoints
            context.scaleBy(x: scaleX, y: scaleY)

            // Apply PDF page rotation and cropBox origin offset
            switch rotation {
            case 90:
                context.translateBy(x: 0, y: effectiveHeightPoints)
                context.rotate(by: -.pi / 2)
                context.translateBy(x: -rawBox.minX, y: -rawBox.minY)
            case 180:
                context.translateBy(x: effectiveWidthPoints, y: effectiveHeightPoints)
                context.rotate(by: .pi)
                context.translateBy(x: -rawBox.minX, y: -rawBox.minY)
            case 270:
                context.translateBy(x: effectiveWidthPoints, y: 0)
                context.rotate(by: .pi / 2)
                context.translateBy(x: -rawBox.minX, y: -rawBox.minY)
            default:
                context.translateBy(x: -rawBox.minX, y: -rawBox.minY)
            }

            context.drawPDFPage(page)
            context.restoreGState()
            return true
        }

        guard rendered else {
            throw .rasterizationFailed(reason: "Failed to allocate 8-bit grayscale CGContext for \(pixelWidth)x\(pixelHeight)")
        }

        return buffer
    }
}

import Foundation

/// Reads pages from an input PDF document or image bundle and rasterizes them at a target DPI.
public protocol PDFSourceReader: Sendable {
    /// Total number of pages available in the source document.
    var pageCount: Int { get }

    /// Returns the effective visual page box in 72 DPI PDF points `(0, 0, width, height)` for the 0-based page index,
    /// accounting for `/CropBox`, `/MediaBox`, and `/Rotate`.
    /// - Parameter index: 0-based page index.
    /// - Returns: Effective page dimensions in 72 DPI points.
    /// - Throws: `PDFReadError` if the index is out of bounds or the page dictionary is unreadable.
    func pageBoxPoints(at index: Int) throws(PDFReadError) -> Rect2D

    /// Rasterizes the page at `index` (0-based) into an 8-bit planar grayscale buffer at `targetDPI`.
    /// - Parameters:
    ///   - index: 0-based page index.
    ///   - targetDPI: Target raster resolution (e.g., 600).
    /// - Returns: An 8-bit planar grayscale raster buffer.
    /// - Throws: `PDFReadError` if the page cannot be accessed or rasterized.
    func rasterizePage(at index: Int, targetDPI: Int) async throws(PDFReadError) -> GrayscaleBuffer

    /// Returns the page on the pixel grid of its own scan, when the page is nothing but one 1-bit image: every
    /// pixel is exactly the scanner's (0 or 255), with no resampling, and the buffer's `dpi` is the scan's own
    /// resolution. The pipeline uses it to undo a bilevel scanner's dithering before upscaling.
    /// - Parameter index: 0-based page index.
    /// - Returns: The native raster, or `nil` when the page is not a single 1-bit image filling the page.
    func nativeRaster(at index: Int) async throws(PDFReadError) -> GrayscaleBuffer?
}

extension PDFSourceReader {
    /// Readers that cannot tell how a page is stored have no native raster.
    public func nativeRaster(at index: Int) async throws(PDFReadError) -> GrayscaleBuffer? { nil }
}

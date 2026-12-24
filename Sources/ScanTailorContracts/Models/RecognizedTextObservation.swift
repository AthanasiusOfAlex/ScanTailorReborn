import Foundation

/// A single unit of text detected during optical character recognition,
/// with bounding geometry and confidence.
public struct RecognizedTextObservation: Sendable, Equatable, Codable {
    /// The recognized text string.
    public let text: String

    /// Recognition confidence score between `0.0` (unreliable) and `1.0` (certain).
    public let confidence: Float

    /// Bounding rectangle in page coordinates (typically 72 DPI PDF points or raster pixels).
    public let boundingBox: Rect2D

    /// Whether a second engine read this where the first left print out. Such a line is for the hidden text of the PDF
    /// alone: whatever measures or decides by the OCR result goes by the first engine's lines.
    public let isFilled: Bool

    /// Creates a recognized text observation.
    /// - Parameters:
    ///   - text: The recognized text.
    ///   - confidence: Recognition confidence `[0, 1]`.
    ///   - boundingBox: Bounding box in target coordinate space.
    ///   - isFilled: Whether a second engine read it where the first left print out.
    public init(text: String, confidence: Float, boundingBox: Rect2D, isFilled: Bool = false) {
        self.text = text
        self.confidence = confidence
        self.boundingBox = boundingBox
        self.isFilled = isFilled
    }

    private enum CodingKeys: String, CodingKey {
        case text, confidence, boundingBox, isFilled
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        confidence = try c.decode(Float.self, forKey: .confidence)
        boundingBox = try c.decode(Rect2D.self, forKey: .boundingBox)
        isFilled = try c.decodeIfPresent(Bool.self, forKey: .isFilled) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(text, forKey: .text)
        try c.encode(confidence, forKey: .confidence)
        try c.encode(boundingBox, forKey: .boundingBox)
        if isFilled { try c.encode(true, forKey: .isFilled) }
    }
}

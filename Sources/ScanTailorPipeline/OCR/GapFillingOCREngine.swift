import Foundation
import ScanTailorContracts
import ScanTailorCore

/// Reads a page with one engine, then has another read only the print that the first left out.
///
/// Apple Vision leaves out printed lines, at times most of a column, without a sign, and returns no lone folio; which
/// ones changes with small changes of the picture, and reading the page again with it leaves out others. After the first
/// read, ``UncoveredPrint`` finds the rows and lone figures of type size that no box covers; each is cut out, without the
/// ink the first engine has read, and given to a filler set up for its shape. A page that is covered costs one pass over
/// its ink.
///
/// The first engine's observations are always kept as they are, in their order. The filled ones are marked
/// (``RecognizedTextObservation/isFilled``) and are for the hidden text of the PDF alone: the measure of the type size, the
/// blank check and the test for library sheets go by the first engine's lines, so that neither the pages nor the manifest
/// depend on the second read. When a filler fails, the page keeps what was read, and the result counts as incomplete
/// (``recognizePage(in:dpi:languages:)``).
public struct GapFillingOCREngine: OCREngine, Sendable {
    /// Goes into the cache key: raise it when the choice of regions or of lines changes.
    public static let ruleVersion = 2

    /// The engine that reads the page.
    public let primary: any OCREngine
    /// Reads a block of lines; it may hold a column of notes beside the text.
    public let blockFiller: any OCREngine
    /// Reads one line.
    public let lineFiller: any OCREngine
    /// Reads a lone figure or letter.
    public let figureFiller: any OCREngine

    /// The languages the fillers read with, when they are not those of the page: those whose data is installed.
    public let fillerLanguages: [String]?

    public init(
        primary: any OCREngine, blockFiller: any OCREngine, lineFiller: any OCREngine, figureFiller: any OCREngine,
        fillerLanguages: [String]? = nil
    ) {
        self.primary = primary
        self.blockFiller = blockFiller
        self.lineFiller = lineFiller
        self.figureFiller = figureFiller
        self.fillerLanguages = fillerLanguages
    }

    /// The identities of the engines and the version of the rule.
    public var cacheIdentity: String {
        "GapFillingOCREngine(rule \(Self.ruleVersion); languages: \(fillerLanguages?.joined(separator: "+") ?? "-"); \(primary.cacheIdentity); block: \(blockFiller.cacheIdentity); line: \(lineFiller.cacheIdentity); figure: \(figureFiller.cacheIdentity))"
    }

    public func recognizeText(
        in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]
    ) async throws(OCRError) -> [RecognizedTextObservation] {
        try await recognizePage(in: bitmap, dpi: dpi, languages: languages).observations
    }

    public func recognizePage(
        in bitmap: borrowing BinaryBitmap, dpi: Int, languages: [String]
    ) async throws(OCRError) -> (observations: [RecognizedTextObservation], isComplete: Bool) {
        let read = try await primary.recognizeText(in: bitmap, dpi: dpi, languages: languages)
        let print = UncoveredPrint(in: bitmap, dpi: dpi, observations: read)
        var filled: [RecognizedTextObservation] = []
        var isComplete = true
        for region in print.regions {
            let (image, frame) = print.crop(region, from: bitmap)
            let filler = switch region.kind {
            case .block: blockFiller
            case .line: lineFiller
            case .figure: figureFiller
            }
            let lines: [RecognizedTextObservation]
            do {
                lines = try await filler.recognizeText(in: image, dpi: dpi, languages: fillerLanguages ?? languages)
            } catch .cancelled {
                throw .cancelled
            } catch {
                isComplete = false
                continue
            }
            for line in lines where Self.isText(line, in: region.kind) {
                let b = line.boundingBox
                let pixels = Rect2D(
                    x: Double(frame.minX) + b.minX * Double(frame.width), y: Double(frame.minY) + b.minY * Double(frame.height),
                    width: b.width * Double(frame.width), height: b.height * Double(frame.height)
                )
                let w = Double(bitmap.width), h = Double(bitmap.height)
                guard print.holdsType(pixels), let onPage = Rect2D(
                    x: pixels.minX / w, y: pixels.minY / h, width: pixels.width / w, height: pixels.height / h
                ).intersection(Rect2D(x: 0, y: 0, width: 1, height: 1)) else { continue }
                if (read + filled).contains(where: { Self.isOver(onPage, $0.boundingBox) }) { continue }
                filled.append(RecognizedTextObservation(text: line.text, confidence: line.confidence, boundingBox: onPage, isFilled: true))
            }
        }
        return (Self.merging(filled, into: read), isComplete)
    }

    /// The least confidence of a filled line, whatever its length: a garbled line is worse than none. Of the lines
    /// Tesseract gives less, more are misread than right.
    static let leastConfidence: Float = 0.8
    /// What a lone figure can have beside letters and figures. A "$2", "3°" or "7?" is a figure misread.
    private static let figureSigns = Set<Character>(" .,-–—()[]*:;«»'’")
    /// The small letters that number pages.
    private static let romanNumerals = Set<Character>("ivxlcdm")

    /// Whether what the filler read is worth keeping: it holds a letter or a figure and is of enough confidence, and it is
    /// not one small letter by itself, which is how specks and misread figures come out.
    static func isText(_ line: RecognizedTextObservation, in kind: UncoveredPrint.Region.Kind) -> Bool {
        let characters = line.text.filter { $0.isLetter || $0.isNumber }
        guard !characters.isEmpty, line.confidence >= leastConfidence else { return false }
        if characters.count == 1, characters.allSatisfy({ $0.isLowercase && !romanNumerals.contains($0) }) { return false }
        return kind != .figure || line.text.allSatisfy { $0.isLetter || $0.isNumber || figureSigns.contains($0) }
    }

    /// Whether more than half of a filled line lies in the box of a line that is there already.
    ///
    /// Not ``DualOCREngine/computeOverlapScore(_:_:)``: it gives 0.6 to two lines side by side in two columns.
    static func isOver(_ line: Rect2D, _ other: Rect2D) -> Bool {
        guard let shared = line.intersection(other) else { return false }
        return shared.width * shared.height > 0.5 * line.width * line.height
    }

    /// `read` in its own order, with each filled line put before the first line that comes after it on the page.
    static func merging(_ filled: [RecognizedTextObservation], into read: [RecognizedTextObservation]) -> [RecognizedTextObservation] {
        var merged = read
        for line in sortedTopToBottom(filled) {
            merged.insert(line, at: merged.firstIndex { isBefore(line, $0) } ?? merged.endIndex)
        }
        return merged
    }

    /// From top to bottom, and from left to right among lines that start at one height: the order of the Vision engine.
    public static func sortedTopToBottom(_ observations: [RecognizedTextObservation]) -> [RecognizedTextObservation] {
        observations.sorted(by: isBefore)
    }

    private static func isBefore(_ lhs: RecognizedTextObservation, _ rhs: RecognizedTextObservation) -> Bool {
        if abs(lhs.boundingBox.minY - rhs.boundingBox.minY) > 0.008 {
            return lhs.boundingBox.minY < rhs.boundingBox.minY
        }
        return lhs.boundingBox.minX < rhs.boundingBox.minX
    }
}

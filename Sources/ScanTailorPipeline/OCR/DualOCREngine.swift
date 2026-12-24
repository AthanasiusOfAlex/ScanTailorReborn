import Foundation
import ScanTailorContracts

/// Synthesizes optical character recognition observations from two independent OCR engines.
///
/// Designed to coordinate modern neural OCR (such as `AppleVisionOCREngine` on macOS) with
/// scholarly/classical OCR (such as `TesseractOCREngine` with `grc`, `lat`, or `deu_frak`).
///
/// In `.mergeAndDeduplicate` mode:
/// - Executes both engines in parallel.
/// - Spatially matches overlapping bounding boxes.
/// - Prioritizes classical script characters (e.g. Polytonic Greek accents or Fraktur ligatures)
///   over Latin character misrecognitions.
/// - Retains non-overlapping text blocks detected by either engine.
/// - Gracefully falls back to the surviving engine if one fails.
public struct DualOCREngine: OCREngine, Sendable {

    /// Synthesis strategy when combining OCR results.
    public enum SynthesisStrategy: Sendable, Equatable {
        /// Runs both engines concurrently, aligning overlapping bounding boxes, selecting higher-confidence
        /// or classical script candidates, retaining unique detections, and sorting in reading order.
        case mergeAndDeduplicate
        /// Attempts the primary engine first; if primary produces zero observations or fails, runs the secondary engine.
        case preferPrimaryWithFallback
    }

    /// Primary OCR engine (typically Apple Vision on macOS).
    public let primary: any OCREngine

    /// Secondary OCR engine (typically Tesseract OCR).
    public let secondary: any OCREngine

    /// Synthesis strategy to apply.
    public let strategy: SynthesisStrategy

    /// Creates a new dual OCR engine synthesizer.
    /// - Parameters:
    ///   - primary: Primary OCR engine.
    ///   - secondary: Secondary OCR engine.
    ///   - strategy: Synthesis strategy (default: `.mergeAndDeduplicate`).
    public init(
        primary: any OCREngine,
        secondary: any OCREngine,
        strategy: SynthesisStrategy = .mergeAndDeduplicate
    ) {
        self.primary = primary
        self.secondary = secondary
        self.strategy = strategy
    }

    /// Both engines' identities, the synthesis strategy and the version of the merge (raise it when
    /// the merge changes what it returns, or cached pages keep the old result).
    public var cacheIdentity: String {
        "DualOCREngine(merge 2; \(strategy); \(primary.cacheIdentity); \(secondary.cacheIdentity))"
    }

    /// Recognizes text lines within a binary bitmap using dual-engine coordination.
    /// - Parameters:
    ///   - bitmap: 1-bit monochrome page image.
    ///   - dpi: Image resolution in DPI.
    ///   - languages: Requested language codes (e.g. `["en-US", "grc"]` or `["deu_frak"]`).
    /// - Returns: Synthesized recognized text observations ordered in natural reading order.
    /// - Throws: `OCRError` if recognition fails and neither engine can recover.
    public func recognizeText(
        in bitmap: borrowing BinaryBitmap,
        dpi: Int,
        languages: [String]
    ) async throws(OCRError) -> [RecognizedTextObservation] {
        if Task.isCancelled {
            throw .cancelled
        }

        // Fast-path: empty bitmap has no characters
        guard !bitmap.isEmpty else {
            return []
        }

        switch strategy {
        case .preferPrimaryWithFallback:
            let visionLangs = Self.filterAppleVisionLanguages(languages)
            do {
                let primaryObs = try await primary.recognizeText(in: bitmap, dpi: dpi, languages: visionLangs)
                if !primaryObs.isEmpty {
                    return primaryObs
                }
            } catch {
                // Primary failed, proceed to secondary fallback
            }
            return try await secondary.recognizeText(in: bitmap, dpi: dpi, languages: languages)

        case .mergeAndDeduplicate:
            let visionLangs = Self.filterAppleVisionLanguages(languages)

            let pResult: Result<[RecognizedTextObservation], OCRError>
            do {
                let obs = try await primary.recognizeText(in: bitmap, dpi: dpi, languages: visionLangs)
                pResult = .success(obs)
            } catch {
                pResult = .failure(error)
            }

            let sResult: Result<[RecognizedTextObservation], OCRError>
            do {
                let obs = try await secondary.recognizeText(in: bitmap, dpi: dpi, languages: languages)
                sResult = .success(obs)
            } catch {
                sResult = .failure(error)
            }

            switch (pResult, sResult) {
            case (.success(let pObs), .success(let sObs)):
                return Self.mergeObservations(primary: pObs, secondary: sObs)
            case (.success(let pObs), .failure):
                return pObs
            case (.failure, .success(let sObs)):
                return sObs
            case (.failure(let pError), .failure):
                throw pError
            }
        }
    }

    // MARK: - Synthesis & Merging Logic

    /// Merges the lines of the two engines so that each printed line is written once.
    ///
    /// Lines of the two engines that lie on the same print form a group: a line of one engine, the
    /// two or three pieces into which the other cut it, and whatever those touch in turn. Of each
    /// group one engine's reading is kept whole (``selectBestObservation(primary:secondary:)``
    /// applied to the two readings joined), and of the other engine only a line that the kept
    /// reading does not reach, such as a number in the margin that one engine alone read. Choosing
    /// line by line instead wrote a whole line once for every piece it was set against.
    public static func mergeObservations(
        primary: [RecognizedTextObservation],
        secondary: [RecognizedTextObservation]
    ) -> [RecognizedTextObservation] {
        if primary.isEmpty { return secondary }
        if secondary.isEmpty { return primary }

        // Groups: lines joined through any chain of lines on the same print. Primary lines are
        // numbered first, secondary lines after them.
        var parent = Array(0 ..< primary.count + secondary.count)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }
        for (pIdx, pObs) in primary.enumerated() {
            for (sIdx, sObs) in secondary.enumerated() where liesOnSamePrint(pObs.boundingBox, sObs.boundingBox) {
                let a = root(pIdx)
                let b = root(primary.count + sIdx)
                if a != b { parent[b] = a }
            }
        }
        var groups: [Int: (primary: [RecognizedTextObservation], secondary: [RecognizedTextObservation])] = [:]
        var groupOrder: [Int] = []
        for index in parent.indices {
            let key = root(index)
            if groups[key] == nil {
                groups[key] = ([], [])
                groupOrder.append(key)
            }
            if index < primary.count {
                groups[key]?.primary.append(primary[index])
            } else {
                groups[key]?.secondary.append(secondary[index - primary.count])
            }
        }

        var merged: [RecognizedTextObservation] = []
        merged.reserveCapacity(primary.count + secondary.count)
        for key in groupOrder {
            guard let group = groups[key] else { continue }
            guard let pWhole = joined(group.primary) else {
                merged.append(contentsOf: group.secondary)
                continue
            }
            guard let sWhole = joined(group.secondary) else {
                merged.append(contentsOf: group.primary)
                continue
            }
            let secondaryWins = selectBestObservation(primary: pWhole, secondary: sWhole) == sWhole && pWhole != sWhole
            let kept = secondaryWins ? group.secondary : group.primary
            let other = secondaryWins ? group.primary : group.secondary
            // Of the other reading, what the kept one does not reach; and where such a line in turn
            // reaches over a kept one (one engine read the left end of a line, the other the whole
            // line), the longer line stands alone.
            let beyond = other.filter { widthCovered(of: $0.boundingBox, by: kept.map(\.boundingBox)) < 0.5 }
            merged.append(contentsOf: kept.filter { widthCovered(of: $0.boundingBox, by: beyond.map(\.boundingBox)) < 0.5 })
            merged.append(contentsOf: beyond)
        }

        // Sort into natural reading order
        return sortReadingOrder(merged)
    }

    /// Whether two boxes hold the same printed line or part of it: on the same row, and sharing
    /// more than a tenth of the narrower one's width. Unlike ``computeOverlapScore(_:_:)`` it does
    /// not join two lines that stand side by side on one row (two columns, or a number in the
    /// margin beside its line).
    static func liesOnSamePrint(_ a: Rect2D, _ b: Rect2D) -> Bool {
        guard computeOverlapScore(a, b) > 0.35 else { return false }
        let xOverlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        return xOverlap > 0.1 * min(a.width, b.width)
    }

    /// The lines of one engine in a group as one reading: the texts in reading order, the boxes'
    /// union, the confidence weighted by the length of each text.
    static func joined(_ lines: [RecognizedTextObservation]) -> RecognizedTextObservation? {
        guard let first = lines.first else { return nil }
        if lines.count == 1 { return first }
        let ordered = sortReadingOrder(lines)
        var box = first.boundingBox
        var weight = 0.0
        var sum = 0.0
        for line in ordered {
            let b = line.boundingBox
            let minX = min(box.minX, b.minX), minY = min(box.minY, b.minY)
            box = Rect2D(x: minX, y: minY, width: max(box.maxX, b.maxX) - minX, height: max(box.maxY, b.maxY) - minY)
            let length = Double(max(1, line.text.count))
            weight += length
            sum += length * Double(line.confidence)
        }
        return RecognizedTextObservation(
            text: ordered.map(\.text).joined(separator: " "),
            confidence: Float(sum / weight),
            boundingBox: box
        )
    }

    /// The share of a box's width that lies within the reach of the boxes on its row, from the
    /// leftmost of them to the rightmost. The reach and not the sum of their widths: the two ends
    /// of a line of an index, with dots between them, cover the whole line that the other engine
    /// read, though they are a third of its width.
    static func widthCovered(of box: Rect2D, by others: [Rect2D]) -> Double {
        guard box.width > 0 else { return 1 }
        let row = others.filter { computeOverlapScore(box, $0) > 0 }
        guard let left = row.map(\.minX).min(), let right = row.map(\.maxX).max() else { return 0 }
        return max(0, min(box.maxX, right) - max(box.minX, left)) / box.width
    }

    /// Selects the best candidate between two overlapping text observations.
    public static func selectBestObservation(
        primary: RecognizedTextObservation,
        secondary: RecognizedTextObservation
    ) -> RecognizedTextObservation {
        let pHasClassical = containsClassicalScript(primary.text)
        let sHasClassical = containsClassicalScript(secondary.text)

        // 1. Classical script priority (Polytonic Greek or Fraktur characters)
        if sHasClassical && !pHasClassical {
            return secondary
        }
        if pHasClassical && !sHasClassical {
            return primary
        }

        // 2. Significant confidence differential (> 0.15)
        let confDiff = Double(secondary.confidence) - Double(primary.confidence)
        if confDiff > 0.15 {
            return secondary
        }
        if confDiff < -0.15 {
            return primary
        }

        // 3. Information richness (length of non-whitespace characters)
        let pLen = primary.text.filter { !$0.isWhitespace }.count
        let sLen = secondary.text.filter { !$0.isWhitespace }.count
        if sLen > pLen + 4 {
            return secondary
        }

        // Default to primary engine (e.g. Apple Vision)
        return primary
    }

    /// Calculates a normalized overlap score between two bounding boxes in `[0, 1]`.
    public static func computeOverlapScore(_ a: Rect2D, _ b: Rect2D) -> Double {
        let yOverlap = max(0.0, min(a.maxY, b.maxY) - max(a.minY, b.minY))
        let minHeight = min(a.height, b.height)
        guard minHeight > 0 else { return 0.0 }
        let vRatio = yOverlap / minHeight
        guard vRatio > 0.40 else { return 0.0 }

        let xOverlap = max(0.0, min(a.maxX, b.maxX) - max(a.minX, b.minX))
        let minWidth = min(a.width, b.width)
        guard minWidth > 0 else { return 0.0 }
        let hRatio = xOverlap / minWidth

        return (vRatio * 0.6) + (hRatio * 0.4)
    }

    /// Checks if a text string contains characters from classical or scholarly scripts
    /// (Greek & Coptic, Greek Extended / Polytonic, or Fraktur long s).
    public static func containsClassicalScript(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let val = scalar.value
            // Greek and Coptic: U+0370...U+03FF
            // Greek Extended (Polytonic accents & breathings): U+1F00...U+1FFF
            // Latin Long s: U+017F (common in Fraktur)
            if (val >= 0x0370 && val <= 0x03FF) || (val >= 0x1F00 && val <= 0x1FFF) || val == 0x017F {
                return true
            }
        }
        return false
    }

    /// Filters language codes for Apple Vision, removing classical/scholarly codes
    /// that are known to be unsupported by Vision (`VNRecognizeTextRequest`).
    public static func filterAppleVisionLanguages(_ languages: [String]) -> [String] {
        let unsupportedPrefixes = ["grc", "deu_frak", "frk", "lat", "la", "el-polyton"]
        return languages.filter { lang in
            let lower = lang.lowercased()
            for prefix in unsupportedPrefixes {
                if lower == prefix || lower.hasPrefix("\(prefix)_") || lower.hasPrefix("\(prefix)-") {
                    return false
                }
            }
            return true
        }
    }

    /// Sorts observations in standard reading order (top-to-bottom, left-to-right).
    public static func sortReadingOrder(_ observations: [RecognizedTextObservation]) -> [RecognizedTextObservation] {
        guard observations.count > 1 else { return observations }

        // Determine if bounding boxes are in normalized [0, 1] space or point space
        let isNormalized = observations.allSatisfy { $0.boundingBox.maxY <= 1.05 }
        let lineTolerance = isNormalized ? 0.015 : 10.0

        return observations.sorted { a, b in
            if abs(a.boundingBox.midY - b.boundingBox.midY) < lineTolerance {
                return a.boundingBox.minX < b.boundingBox.minX
            }
            return a.boundingBox.minY < b.boundingBox.minY
        }
    }
}

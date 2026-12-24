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

    /// The languages the secondary engine reads with, when they are not the run's: those of the run's languages
    /// whose data the engine can load. `nil` hands it the run's languages.
    public let secondaryLanguages: [String]?

    /// Creates a new dual OCR engine synthesizer.
    /// - Parameters:
    ///   - primary: Primary OCR engine.
    ///   - secondary: Secondary OCR engine.
    ///   - strategy: Synthesis strategy (default: `.mergeAndDeduplicate`).
    ///   - secondaryLanguages: The languages the secondary engine reads with, or `nil` for the run's.
    public init(
        primary: any OCREngine,
        secondary: any OCREngine,
        strategy: SynthesisStrategy = .mergeAndDeduplicate,
        secondaryLanguages: [String]? = nil
    ) {
        self.primary = primary
        self.secondary = secondary
        self.strategy = strategy
        self.secondaryLanguages = secondaryLanguages
    }

    /// Both engines' identities, the synthesis strategy and the version of the merge (raise it when
    /// the merge changes what it returns, or cached pages keep the old result).
    public var cacheIdentity: String {
        let languages = secondaryLanguages.map { "; second engine reads \($0.joined(separator: "+"))" } ?? ""
        return "DualOCREngine(merge 3; \(strategy); \(primary.cacheIdentity); \(secondary.cacheIdentity)\(languages))"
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
        try await recognizePage(in: bitmap, dpi: dpi, languages: languages).observations
    }

    /// The same, and whether both engines did their part. When one of the two fails, the page has the other's
    /// lines alone and is not complete: it is used, but not kept in the cache, and the run names it. A cancelled
    /// run stops instead of passing for a failure of one engine.
    public func recognizePage(
        in bitmap: borrowing BinaryBitmap,
        dpi: Int,
        languages: [String]
    ) async throws(OCRError) -> (observations: [RecognizedTextObservation], isComplete: Bool) {
        if Task.isCancelled {
            throw .cancelled
        }

        // Fast-path: empty bitmap has no characters
        guard !bitmap.isEmpty else {
            return ([], true)
        }

        let visionLangs = Self.filterAppleVisionLanguages(languages)
        let secondLangs = secondaryLanguages ?? languages

        switch strategy {
        case .preferPrimaryWithFallback:
            do {
                let primaryObs = try await primary.recognizeText(in: bitmap, dpi: dpi, languages: visionLangs)
                if !primaryObs.isEmpty {
                    return (primaryObs, true)
                }
            } catch {
                if error == .cancelled { throw error }
                // Primary failed, proceed to secondary fallback
            }
            return (try await secondary.recognizeText(in: bitmap, dpi: dpi, languages: secondLangs), true)

        case .mergeAndDeduplicate:
            let pResult: Result<[RecognizedTextObservation], OCRError>
            do {
                let obs = try await primary.recognizeText(in: bitmap, dpi: dpi, languages: visionLangs)
                pResult = .success(obs)
            } catch {
                pResult = .failure(error)
            }

            let sResult: Result<[RecognizedTextObservation], OCRError>
            do {
                let obs = try await secondary.recognizeText(in: bitmap, dpi: dpi, languages: secondLangs)
                sResult = .success(obs)
            } catch {
                sResult = .failure(error)
            }

            switch (pResult, sResult) {
            case (.success(let pObs), .success(let sObs)):
                return (Self.mergeObservations(primary: pObs, secondary: sObs), true)
            case (.success(let pObs), .failure(let error)):
                if error == .cancelled { throw error }
                return (pObs, false)
            case (.failure(let error), .success(let sObs)):
                if error == .cancelled { throw error }
                return (sObs, false)
            case (.failure(let pError), .failure):
                throw pError
            }
        }
    }

    // MARK: - Synthesis & Merging Logic

    /// Merges the lines of the two engines so that each printed line is written once and none is lost.
    ///
    /// Lines of the two engines that lie on the same print form a group: a line of one engine, the
    /// two or three pieces into which the other cut it, and whatever those touch in turn. Of each
    /// group one engine's reading is kept whole (``selectBestObservation(primary:secondary:)``
    /// applied to the two readings joined). Of the other engine's lines in the group, one that the
    /// kept reading holds is dropped (``holds(_:_:)``); one that it does not hold stays, such as a
    /// number in the margin or a line of print that one engine alone read. Where such a line lies
    /// over a kept line (one engine read the left end of a line, the other the whole line), the
    /// longer line stands alone if it is about as sure as the kept one; if it is less sure both
    /// stay, and if it is hardly print at all (confidence under 0.5) it goes. Losing print is
    /// worse than writing a few words twice, so in doubt both stay.
    ///
    /// Choosing line by line instead, as before, wrote a whole line once for every piece it was
    /// set against.
    public static func mergeObservations(
        primary: [RecognizedTextObservation],
        secondary allSecondary: [RecognizedTextObservation]
    ) -> [RecognizedTextObservation] {
        // What the second engine read without a letter or figure (a rule read as a stroke) or with
        // next to no confidence is not print, and must not tie lines together or outweigh them.
        let secondary = allSecondary.filter { hasPrint($0.text) && $0.confidence >= leastConfidenceOfPrint }
        if primary.isEmpty { return secondary }
        if secondary.isEmpty { return primary }

        // Groups: lines joined through any chain of lines on the same print. Primary lines are
        // numbered first, secondary lines after them. A primary line without a letter or figure
        // stays as it is and ties nothing.
        var parent = Array(0 ..< primary.count + secondary.count)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }
        for (pIdx, pObs) in primary.enumerated() where hasPrint(pObs.text) {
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

            var displaced = Set<Int>()
            var beyond: [RecognizedTextObservation] = []
            for line in other where !holds(kept, line) {
                // The kept lines that this line lies over, nearly whole.
                let under = kept.indices.filter {
                    isOnRow(kept[$0].boundingBox, line.boundingBox)
                        && widthShare(of: kept[$0].boundingBox, coveredBy: [line.boundingBox]) >= 0.8
                }
                guard let surest = under.map({ kept[$0].confidence }).max() else {
                    beyond.append(line)
                    continue
                }
                if Double(line.confidence) >= Double(surest) - 0.15 {
                    displaced.formUnion(under)
                    beyond.append(line)
                } else if line.confidence >= 0.5 {
                    beyond.append(line)
                }
            }
            merged.append(contentsOf: kept.indices.filter { !displaced.contains($0) }.map { kept[$0] })
            merged.append(contentsOf: beyond)
        }

        // Sort into natural reading order
        return sortReadingOrder(merged)
    }

    /// Under this confidence a line of the second engine is not taken for print.
    static let leastConfidenceOfPrint: Float = 0.2

    /// Whether a text has a letter or a figure.
    static func hasPrint(_ text: String) -> Bool {
        text.contains { $0.isLetter || $0.isNumber }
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

    /// Whether two boxes are one row of print: they share more than half the height of the taller
    /// one. A box made tall by a drop cap, or the box of a slanted line, is not the row of the
    /// line under it, though it overlaps most of that line's height.
    static func isOnRow(_ a: Rect2D, _ b: Rect2D) -> Bool {
        min(a.maxY, b.maxY) - max(a.minY, b.minY) > 0.5 * max(a.height, b.height)
    }

    /// Whether the kept lines hold what a line of the other engine reads, so that the line can go.
    ///
    /// Either the kept lines of its row cover four fifths of its width; or they reach over half of
    /// it from their leftmost to their rightmost point and the line's words are among theirs: the
    /// two ends of a line of an index, with dots between, hold the whole line the other engine
    /// read, dots and all, but the two end words of a sentence do not hold the sentence.
    static func holds(_ kept: [RecognizedTextObservation], _ line: RecognizedTextObservation) -> Bool {
        let box = line.boundingBox
        if widthShare(of: box, coveredBy: kept.map(\.boundingBox).filter { isOnRow(box, $0) }) >= 0.8 { return true }
        let near = kept.filter { computeOverlapScore(box, $0.boundingBox) > 0 }
        guard let left = near.map(\.boundingBox.minX).min(), let right = near.map(\.boundingBox.maxX).max(), box.width > 0,
              (min(box.maxX, right) - max(box.minX, left)) / box.width >= 0.5 else { return false }
        return shareOfWordsFound(of: line.text, in: near.map(\.text)) >= 0.6
    }

    /// The share of a box's width that the given boxes cover.
    static func widthShare(of box: Rect2D, coveredBy others: [Rect2D]) -> Double {
        guard box.width > 0 else { return 1 }
        let spans = others
            .map { (max(box.minX, $0.minX), min(box.maxX, $0.maxX)) }
            .filter { $0.1 > $0.0 }
            .sorted { $0.0 < $1.0 }
        var covered = 0.0
        var reach = box.minX
        for (start, end) in spans where end > reach {
            covered += end - max(start, reach)
            reach = end
        }
        return covered / box.width
    }

    /// The share, by letters, of a text's words of three or more letters or figures that occur in
    /// the other texts (1 for a text without such a word). Spaces do not count: "1 124" is found in
    /// "1124".
    static func shareOfWordsFound(of text: String, in others: [String]) -> Double {
        let words = text.lowercased().split { !($0.isLetter || $0.isNumber) }.filter { $0.count >= 3 }
        let all = words.reduce(0) { $0 + $1.count }
        guard all > 0 else { return 1 }
        let hay = others.map { $0.lowercased().filter { $0.isLetter || $0.isNumber } }.joined(separator: " ")
        return Double(words.filter { hay.contains($0) }.reduce(0) { $0 + $1.count }) / Double(all)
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

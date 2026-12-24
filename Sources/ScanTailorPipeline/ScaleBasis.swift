import ScanTailorContracts
import ScanTailorCore

/// What the physical scale of a run rests on (ruling R2: the tool says what it judged, and from what).
public enum ScaleBasis: String, Sendable, Equatable, Codable {
    /// The page size of the source PDF was kept.
    case declared
    /// The source's page size was too large to be true, and the size of the type set the scale.
    case judgedFromType
    /// An option gave the scale (`--input-dpi`, or `--page-size` or `--content-box-size` on an oversized source).
    case given
    /// The source's page size was too large and the type did not settle the scale, or the page came out too large all
    /// the same: the page was made to fit a limit.
    case fallback
}

extension BookProcessingManifest {
    /// The basis of the scale, read from the manifest's other facts: every run records it with this, and a manifest
    /// from before ``scaleBasis`` existed is described by it.
    ///
    /// A page size or text-block size changes the scale only where the source is oversized; on a source of a possible
    /// size it sets the page around the type, and the scale stays the declared one.
    /// - Parameter canvasWasClamped: Whether the shared canvas was reduced to the largest page (by default read off
    ///   the page size of the scale estimate).
    /// - Returns: The basis, and for ``ScaleBasis/given`` the option with its value.
    public func scaleBasisFromFacts(canvasWasClamped: Bool? = nil) -> (basis: ScaleBasis, given: String?) {
        if let inputDPI { return (.given, "--input-dpi \(inputDPI)") }
        let wasRescaled = fontScaleEstimate?.wasAutoRescaled ?? false
        if let pageSize { return wasRescaled ? (.given, "--page-size \(pageSize.optionValue)") : (.declared, nil) }
        if let contentBoxSize {
            return wasRescaled ? (.given, "--content-box-size \(contentBoxSize.optionValue)") : (.declared, nil)
        }
        if physicalScaleAmbiguous || fontScaleEstimate?.wasAntiBillboardClamped == true || canvasWasClamped ?? (canvasReduction < 0.999) {
            return (.fallback, nil)
        }
        return (wasRescaled ? .judgedFromType : .declared, nil)
    }

    /// The factor by which the shared canvas was reduced to the largest page: `1` for nearly every book.
    /// The type measured on the canvas is reduced by it too.
    public var canvasReduction: Double {
        let raw = Double(canonicalCanvasSizeAtProcessingDPI.width) / Double(max(1, processingDPI))
        guard let page = fontScaleEstimate?.estimatedSinglePageSizeInches.width, page > 0, raw > 0 else { return 1 }
        return min(1, page / raw)
    }
}

extension PhysicalSizeSpec {
    /// The size as an option takes it: `octavo`, `6x9in`, `148x210mm`.
    var optionValue: String {
        func number(_ value: Double) -> String { value == value.rounded() ? String(Int(value)) : String(value) }
        return preset?.rawValue ?? "\(number(width))x\(number(height))\(unit.rawValue)"
    }
}

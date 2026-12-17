import Foundation
import ScanTailorContracts
import ScanTailorCore

/// User-editable per-source-page geometry overrides stored in a ``SourcePageGeometryRecord``.
///
/// Perspective rectification runs before spread splitting, so these overrides are keyed by
/// source page rather than by output page (contrast ``PageManualOverride``).
public struct SourcePageGeometryOverride: Sendable, Equatable, Codable {
    /// Manual document quadrangle (TL, TR, BR, BL) in the coordinates of the owning record's
    /// ``SourcePageGeometryRecord/rasterSize``; rescaled automatically when a re-run rasterizes the
    /// page at a different size. Bypasses automatic detection.
    public var overrideQuad: DocumentQuad?
    /// When `true`, the page is passed through without perspective rectification.
    public var disableRectification: Bool?
    /// When `true`, the page is passed through without desk/background masking.
    public var disableDeskMask: Bool?
    /// When `true`, dithered shading in a bilevel scan is kept as it is instead of being turned back into gray.
    public var disableDescreen: Bool?

    public init(
        overrideQuad: DocumentQuad? = nil,
        disableRectification: Bool? = nil,
        disableDeskMask: Bool? = nil,
        disableDescreen: Bool? = nil
    ) {
        self.overrideQuad = overrideQuad
        self.disableRectification = disableRectification
        self.disableDeskMask = disableDeskMask
        self.disableDescreen = disableDescreen
    }

    private enum CodingKeys: String, CodingKey {
        case overrideQuad, disableRectification, disableDeskMask, disableDescreen
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.overrideQuad = try c.decodeIfPresent(DocumentQuad.self, forKey: .overrideQuad)
        self.disableRectification = try c.decodeIfPresent(Bool.self, forKey: .disableRectification)
        self.disableDeskMask = try c.decodeIfPresent(Bool.self, forKey: .disableDeskMask)
        self.disableDescreen = try c.decodeIfPresent(Bool.self, forKey: .disableDescreen)
    }
}

/// What descreening did to a bilevel scan whose shading the scanner had rendered as dither.
public struct DescreenRecord: Sendable, Equatable, Codable {
    /// Share of the scan that was dithered and has been turned back into gray (0...1).
    public var ditherFraction: Double
    /// Resolution of the scan's own pixel grid, on which the dither was removed.
    public var nativeDPI: Int

    public init(ditherFraction: Double, nativeDPI: Int) {
        self.ditherFraction = ditherFraction
        self.nativeDPI = nativeDPI
    }
}

/// Document-quadrangle detection and perspective-rectification telemetry for one source page.
public struct SourcePageGeometryRecord: Sendable, Equatable, Codable {
    /// Index of the source page within the processed (filtered) page sequence.
    public var sourcePageIndex: Int
    /// Size of the processing raster the quadrangle coordinates refer to.
    public var rasterSize: Size2I
    /// Automatic detection result (`nil` when detection was skipped: disabled, or a manual quad).
    public var detection: DocumentQuadDetection?
    /// `true` when the page was resampled through a perspective homography.
    public var rectified: Bool
    /// Rectification geometry (quad, aspect, output size, homographies) when ``rectified``.
    public var plan: RectificationPlan?
    /// Desk/background masking telemetry for this page (`nil` only for manifests predating 5.2.1).
    public var deskMask: DeskMaskResult?
    /// Optional user override carried forward from the input manifest.
    public var manualOverride: SourcePageGeometryOverride?
    /// Crop of a camera photo to its paper outline (`nil` unless the page looks like a camera photo and the
    /// outline was trusted).
    public var cameraPaperMask: CameraPaperMaskResult?
    /// Descreening of a dithered bilevel scan (`nil` when the scan was not dithered, or descreening was off).
    public var descreen: DescreenRecord?
    /// Unevenness of the paper's lighting (``CameraGutterLocator/Outline/illuminationSpread``), measured on every
    /// scan with a dark surround (`nil` on the others, and when too little paper was seen).
    public var illuminationSpread: Double?
    /// `true` for a flat copy with a dark surround (a photocopy or flatbed scan of a book with the copier's black
    /// border around the paper): see ``SourcePageGeometryRecord/looksLikeCameraPhoto``. `false` in manifests
    /// written before the class existed.
    public var isFlatCopy: Bool = false

    public init(
        sourcePageIndex: Int,
        rasterSize: Size2I,
        detection: DocumentQuadDetection?,
        rectified: Bool,
        plan: RectificationPlan?,
        deskMask: DeskMaskResult? = nil,
        manualOverride: SourcePageGeometryOverride? = nil,
        cameraPaperMask: CameraPaperMaskResult? = nil
    ) {
        self.sourcePageIndex = sourcePageIndex
        self.rasterSize = rasterSize
        self.detection = detection
        self.rectified = rectified
        self.plan = plan
        self.deskMask = deskMask
        self.manualOverride = manualOverride
        self.cameraPaperMask = cameraPaperMask
    }

    private enum CodingKeys: String, CodingKey {
        case sourcePageIndex, rasterSize, detection, rectified, plan, deskMask, manualOverride, cameraPaperMask
        case descreen, illuminationSpread, isFlatCopy
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.sourcePageIndex = try c.decode(Int.self, forKey: .sourcePageIndex)
        self.rasterSize = try c.decode(Size2I.self, forKey: .rasterSize)
        self.detection = try c.decodeIfPresent(DocumentQuadDetection.self, forKey: .detection)
        self.rectified = try c.decode(Bool.self, forKey: .rectified)
        self.plan = try c.decodeIfPresent(RectificationPlan.self, forKey: .plan)
        self.deskMask = try c.decodeIfPresent(DeskMaskResult.self, forKey: .deskMask)
        self.manualOverride = try c.decodeIfPresent(SourcePageGeometryOverride.self, forKey: .manualOverride)
        self.cameraPaperMask = try c.decodeIfPresent(CameraPaperMaskResult.self, forKey: .cameraPaperMask)
        self.descreen = try c.decodeIfPresent(DescreenRecord.self, forKey: .descreen)
        self.illuminationSpread = try c.decodeIfPresent(Double.self, forKey: .illuminationSpread)
        self.isFlatCopy = try c.decodeIfPresent(Bool.self, forKey: .isFlatCopy) ?? false
    }
}

extension DocumentQuad {
    /// Returns the quadrangle rescaled from a `from` raster to a `to` raster.
    func rescaled(from: Size2I, to: Size2I) -> DocumentQuad {
        guard from.width > 0, from.height > 0, from != to else { return self }
        let sx = Double(to.width) / Double(from.width)
        let sy = Double(to.height) / Double(from.height)
        func s(_ p: Point2D) -> Point2D { Point2D(x: p.x * sx, y: p.y * sy) }
        return DocumentQuad(topLeft: s(topLeft), topRight: s(topRight), bottomRight: s(bottomRight), bottomLeft: s(bottomLeft))
    }
}

extension BookPipelineCoordinator {
    /// Detects the document quadrangle of `page` and rectifies it unless the result is
    /// `fullFrame`/`rejected`, rectification is disabled, or the plan is degenerate (all of which
    /// pass the page through byte-identical).
    func rectifySourcePage(
        _ page: GrayscaleBuffer,
        sourcePageIndex: Int,
        priorRecord: SourcePageGeometryRecord?,
        targetPageSize: PhysicalSizeSpec?
    ) -> (page: GrayscaleBuffer, record: SourcePageGeometryRecord) {
        let rasterSize = Size2I(width: page.width, height: page.height)
        let manualOverride = priorRecord?.manualOverride
        let passthrough: (DocumentQuadDetection?) -> (GrayscaleBuffer, SourcePageGeometryRecord) = { detection in
            (page, SourcePageGeometryRecord(
                sourcePageIndex: sourcePageIndex,
                rasterSize: rasterSize,
                detection: detection,
                rectified: false,
                plan: nil,
                manualOverride: manualOverride
            ))
        }

        let plan: RectificationPlan?
        let detection: DocumentQuadDetection?
        if let manualQuad = manualOverride?.overrideQuad {
            guard manualOverride?.disableRectification != true else { return passthrough(nil) }
            detection = nil
            let quad = manualQuad.rescaled(from: priorRecord?.rasterSize ?? rasterSize, to: rasterSize)
            plan = PerspectiveRectifier.plan(
                for: quad,
                sourceSize: rasterSize,
                targetPageSize: targetPageSize,
                configuration: configuration.rectifierConfiguration
            )
        } else {
            guard configuration.enablePerspectiveRectification else { return passthrough(nil) }
            let detector = DocumentQuadDetector(configuration: configuration.quadDetectorConfiguration)
            let result = detector.detect(in: page)
            guard manualOverride?.disableRectification != true else { return passthrough(result) }
            detection = result
            plan = PerspectiveRectifier.plan(
                for: result,
                sourceSize: rasterSize,
                targetPageSize: targetPageSize,
                configuration: configuration.rectifierConfiguration
            )
        }

        guard let plan else { return passthrough(detection) }
        let rectified = PerspectiveRectifier.rectify(page, plan: plan)
        return (rectified, SourcePageGeometryRecord(
            sourcePageIndex: sourcePageIndex,
            rasterSize: rasterSize,
            detection: detection,
            rectified: true,
            plan: plan,
            manualOverride: manualOverride
        ))
    }

    /// Masks the desk/background of a source page (normally already perspective-rectified),
    /// filling it with a paper-toned estimate, and records the telemetry on `record`.
    ///
    /// No-ops (leaving ``SourcePageGeometryRecord/deskMask`` `nil`) when masking is disabled
    /// globally or via `record.manualOverride?.disableDeskMask`.
    func maskDeskOfSourcePage(
        _ page: GrayscaleBuffer,
        record: SourcePageGeometryRecord
    ) -> (page: GrayscaleBuffer, record: SourcePageGeometryRecord) {
        guard configuration.enableDeskMasking, record.manualOverride?.disableDeskMask != true else {
            return (page, record)
        }
        let (maskedPage, result) = PaperRegionMasker.mask(page, configuration: configuration.deskMaskerConfiguration)
        var updated = record
        updated.deskMask = result
        return (maskedPage, updated)
    }
}

extension SourcePageGeometryRecord {
    /// Largest ``illuminationSpread`` of a flat copy.
    public static let flatCopyMaximumIlluminationSpread = 0.04
    /// Smallest confidence of the quadrangle detector's (rejected) paper candidate on a flat copy.
    public static let flatCopyMinimumQuadConfidence = 0.30

    /// Whether a scan with a dark surround is a flat copy: its paper is evenly lit and the quadrangle detector
    /// found a straight-edged paper candidate, even if it rejected it (the paper runs off the frame).
    public static func isFlatCopy(illuminationSpread: Double?, quadConfidence: Double?) -> Bool {
        guard let illuminationSpread, let quadConfidence else { return false }
        return illuminationSpread <= flatCopyMaximumIlluminationSpread && quadConfidence >= flatCopyMinimumQuadConfidence
    }

    /// `true` for a camera photo of a book lying on a desk: the scan has a dark surround
    /// (``hasDarkSurround``) and is not a flat copy (``isFlatCopy``). Camera photos get strict margins in the
    /// content box detector and text-block scaling; a flat copy gets neither, and keeps only the crop to the paper
    /// outline and the camera split, which come with the dark surround.
    public var looksLikeCameraPhoto: Bool {
        hasDarkSurround && !isFlatCopy
    }

    /// `true` when the paper lies in a dark surround, a desk or a copier's border: the page was not rectified,
    /// and either a large desk area was masked, or the corner detector gave up on a paper region well short of
    /// the frame while the desk masker saw a sharp paper edge but declined for its own limits (`noPaper`,
    /// `coverageCapExceeded`). Such a scan is cropped to its paper outline and split at the outline's fold.
    ///
    /// Flatbed scans fill the frame (their rejected candidates cover 90 % of it or more), and a lighting gradient
    /// has no sharp edge (`noSharpBoundary`), so neither qualifies.
    public var hasDarkSurround: Bool {
        guard !rectified else { return false }
        if deskMask?.mode == .full { return true }
        guard let detection, detection.outcome == .rejected,
              detection.areaFraction > 0, detection.areaFraction < 0.85 else { return false }
        guard let deskMask else { return true }   // masking turned off: the detector alone decides
        return deskMask.flags.contains { $0 == "skipped:noPaper" || $0 == "skipped:coverageCapExceeded" }
    }

    /// Builds the engagement context for the macro-cluster border fallback of one output slice.
    ///
    /// The fallback runs only when upstream telemetry is marginal: a rejected or low-confidence
    /// quadrangle, an occluded/corner-fallback/low-contrast detection, or a desk mask that was
    /// capped or declined to trust a boundary. Confident pages return `nil`.
    ///
    /// - Parameters:
    ///   - splitSide: Which part of the source page the slice is; the gutter side is never eligible.
    ///   - policy: Per-page override (`nil` is `.automatic`).
    ///   - marginalConfidence: Detections below this confidence count as marginal.
    func borderFallbackContext(
        splitSide: PageSide,
        policy: BorderFallbackPolicy?,
        marginalConfidence: Double
    ) -> MacroBorderContext? {
        let policy = policy ?? .automatic
        guard policy != .disabled else { return nil }

        let sides: Set<DocumentQuadDetection.Side>
        switch splitSide {
        case .single: sides = [.top, .right, .bottom, .left]
        case .leftVerso: sides = [.top, .bottom, .left]
        case .rightRecto: sides = [.top, .bottom, .right]
        }

        var triggers: [String] = []
        if policy == .forced { triggers.append("forced") }
        if let detection {
            switch detection.outcome {
            case .rejected where deskMask?.mode != .full:
                triggers.append("quad:rejected")
            case .detected:
                if detection.confidence < marginalConfidence { triggers.append("quad:marginal") }
                for flag in detection.flags
                where flag.hasPrefix("occluded:") || flag.hasPrefix("cornerFallback:") || flag == "lowContrastDesk" {
                    triggers.append("quad:\(flag)")
                }
            default:
                break
            }
        }
        if let deskMask {
            for flag in deskMask.flags
            where flag.hasPrefix("capped:") || flag == "skipped:noSharpBoundary" || flag == "skipped:noPaper" {
                triggers.append("mask:\(flag)")
            }
        }
        guard !triggers.isEmpty else { return nil }
        return MacroBorderContext(eligibleSides: sides, triggers: triggers)
    }
}

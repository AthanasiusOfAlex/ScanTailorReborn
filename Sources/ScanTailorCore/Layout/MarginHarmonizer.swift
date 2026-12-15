import ScanTailorContracts

/// Book-wide statistical margin harmonizer and 3-tier page positioning engine.
///
/// Establishes the book's canonical text frame, runs Pass 2 canonical-width outlier rejection to trim
/// stray margin smudges, and positions each page according to the 3-tier policy.
///
/// The frame is the largest clean body text block: left to right the columns of the body's lines
/// (``ContentBoxDetector/DetectionResult/textBlockBox``, without the marginal print), top to bottom the content box
/// (header to footer). The canvas is that block plus the publication margins (by default 1/4 in top and bottom,
/// 1/2 in left and right), not the scanned paper size. In a book whose marginalia model learned a zone of side
/// notes, each side margin is at least the zone's outer limit plus ``Configuration/marginaliaEdgeMarginInches``, the
/// same on both sides (ruling R8): the text stays centred, and where notes stand on one side only the white space
/// where they would stand on the other is kept. Every page is centered left to right:
/// - **Tier 1 (`fullBody`)**: full text pages sit on the frame top, so running headers stay steady.
/// - **Tier 2 (`edgeAnchoredPartial`)**: pages with a running header hang from the top however short;
///   chapter openings that reach the foot of the text block sit on the frame bottom; other full-width
///   blocks keep their natural height.
/// - **Tier 3 (`standaloneFloating`)**: title pages, dedications, dividers and ornaments keep their
///   offset from the scan's text block, and stay centered if they were centered. A narrower headerless
///   opening that reaches the foot of the text block sits on the frame bottom, like a full-width one.
///
/// Left to right a page is placed by its text block when that block has the frame's width (marginal print hangs
/// into the margins), and otherwise by its whole content box (or by its text block when the box is wider than the
/// frame). Then the whole content box is fitted on the canvas, 0.05 in clear of its edges
/// (``Configuration/marginalFitClearanceInches``): print is never cut, and a kept speck far out moves the text only
/// by the least amount needed (``PageLayoutPlan/marginalFitShiftPixels``).
public struct MarginHarmonizer: Sendable {
    /// Logical book page side for recto/verso margin symmetry.
    public enum PageSide: String, Sendable, Equatable, Codable {
        case verso
        case recto
        case single
    }

    /// The 3-tier layout placement classification for a page.
    public enum PlacementTier: String, Sendable, Equatable, Codable {
        /// Full-body text page locked to the canonical text frame.
        case fullBody
        /// Chapter opening (top sinkage) or chapter ending (short bottom) anchored to the matching canonical edges.
        case edgeAnchoredPartial
        /// Standalone or floating page (title page, divider, epigraph, ornament, or blank) whose natural page-relative position is preserved.
        case standaloneFloating
    }

    /// Which vertical edge of a Tier 2 (`edgeAnchoredPartial`) page, or of a Tier 3 opening, was pinned to the
    /// canonical frame.
    public enum VerticalAnchorEdge: String, Sendable, Equatable, Codable {
        /// The content top sits on the frame top (chapter ending: free space below).
        case top
        /// The content bottom sits on the frame bottom (chapter opening: free sinkage above).
        case bottom
        /// Neither edge matched; the page keeps its natural vertical position.
        case natural
    }

    public struct Configuration: Sendable, Equatable {
        /// Horizontal margin padding in pixels (at 600 DPI) around the canonical text block when auto-sizing the output canvas.
        public var canonicalHorizontalMarginAt600DPI: Int {
            get { margins.left.toPixels(atDPI: 600) }
            set {
                margins.left = PublicationMargins.Dimension(value: Double(newValue) / 600.0, unit: .inches)
                margins.right = PublicationMargins.Dimension(value: Double(newValue) / 600.0, unit: .inches)
            }
        }
        /// Vertical margin padding in pixels (at 600 DPI) around the canonical text block when auto-sizing the output canvas.
        public var canonicalVerticalMarginAt600DPI: Int {
            get { margins.top.toPixels(atDPI: 600) }
            set {
                margins.top = PublicationMargins.Dimension(value: Double(newValue) / 600.0, unit: .inches)
                margins.bottom = PublicationMargins.Dimension(value: Double(newValue) / 600.0, unit: .inches)
            }
        }
        /// Configurable publication margins (top, bottom, left, right, inner, outer).
        public var margins: PublicationMargins
        /// Optional explicit target output page trim size (`--page-size`), overriding automatic canvas sizing.
        public var targetPageSize: PhysicalSizeSpec?
        /// Optional explicit canonical text block size (`--content-box-size`), overriding the largest-body-box estimate.
        public var targetContentBoxSize: PhysicalSizeSpec?
        /// Maximum fractional width deviation from `canonicalFrame.width` for a page to qualify as full-width (`Tier 1` or `Tier 2`).
        public var fullWidthToleranceFraction: Double
        /// Maximum fractional height deviation from `canonicalFrame.height` for a page to qualify as `Tier 1 (fullBody)`.
        public var fullHeightToleranceFraction: Double
        /// Minimum fraction of `canonicalFrame.height` required for a full-width partial page to qualify as `Tier 2 (edgeAnchoredPartial)`.
        public var minPartialHeightFraction: Double
        /// Maximum fractional width excess above the 75th-percentile content width before Pass 2 outlier trimming triggers.
        public var pass2OutlierWidthExcessFraction: Double
        /// Maximum allowed fractional deviation from median content box dimension before IQR/median outlier exclusion (default: 0.25).
        public var canonicalDimensionOutlierToleranceFraction: Double
        /// Interquartile range (IQR) multiplier for canonical frame outlier filtering (default: 1.5).
        public var canonicalDimensionIQROutlierMultiplier: Double
        /// Relative spread of the size cluster that sets the canonical frame (default 0.02): the frame takes the
        /// largest body box within the densest window of this width, so noisy boxes above it do not inflate it.
        public var canonicalFrameClusterFraction: Double
        /// White space beyond the book's marginalia zone, in inches: in a book with a zone each side margin of the
        /// canvas is at least the zone's outer limit plus this (ruling R8). Provisional; see
        /// ``defaultMarginaliaEdgeMarginInches``.
        public var marginaliaEdgeMarginInches: Double
        /// Least white space between the content box and the canvas's side edges, in inches: a box that would come
        /// closer (a kept speck far out) moves the page by the least amount that keeps it.
        public var marginalFitClearanceInches: Double

        /// The default of ``marginaliaEdgeMarginInches`` (0.25 in). Provisional: the user decides the number after
        /// seeing samples.
        public static let defaultMarginaliaEdgeMarginInches = 0.25
        /// The default of ``marginalFitClearanceInches`` (0.05 in).
        public static let defaultMarginalFitClearanceInches = 0.05

        public init(
            margins: PublicationMargins = .publicationDefault,
            targetPageSize: PhysicalSizeSpec? = nil,
            targetContentBoxSize: PhysicalSizeSpec? = nil,
            canonicalHorizontalMarginAt600DPI: Int? = nil,
            canonicalVerticalMarginAt600DPI: Int? = nil,
            fullWidthToleranceFraction: Double = 0.08,
            fullHeightToleranceFraction: Double = 0.08,
            minPartialHeightFraction: Double = 0.22,
            pass2OutlierWidthExcessFraction: Double = 0.10,
            canonicalDimensionOutlierToleranceFraction: Double = 0.25,
            canonicalDimensionIQROutlierMultiplier: Double = 1.5,
            canonicalFrameClusterFraction: Double = 0.02,
            marginaliaEdgeMarginInches: Double = Configuration.defaultMarginaliaEdgeMarginInches,
            marginalFitClearanceInches: Double = Configuration.defaultMarginalFitClearanceInches
        ) {
            var m = margins
            if let h = canonicalHorizontalMarginAt600DPI {
                m.left = PublicationMargins.Dimension(value: Double(max(0, h)) / 600.0, unit: .inches)
                m.right = PublicationMargins.Dimension(value: Double(max(0, h)) / 600.0, unit: .inches)
            }
            if let v = canonicalVerticalMarginAt600DPI {
                m.top = PublicationMargins.Dimension(value: Double(max(0, v)) / 600.0, unit: .inches)
                m.bottom = PublicationMargins.Dimension(value: Double(max(0, v)) / 600.0, unit: .inches)
            }
            self.margins = m
            self.targetPageSize = targetPageSize
            self.targetContentBoxSize = targetContentBoxSize
            self.fullWidthToleranceFraction = min(max(0.01, fullWidthToleranceFraction), 0.30)
            self.fullHeightToleranceFraction = min(max(0.01, fullHeightToleranceFraction), 0.30)
            self.minPartialHeightFraction = min(max(0.05, minPartialHeightFraction), 0.85)
            self.pass2OutlierWidthExcessFraction = min(max(0.02, pass2OutlierWidthExcessFraction), 0.50)
            self.canonicalDimensionOutlierToleranceFraction = min(max(0.05, canonicalDimensionOutlierToleranceFraction), 1.0)
            self.canonicalDimensionIQROutlierMultiplier = min(max(0.5, canonicalDimensionIQROutlierMultiplier), 5.0)
            self.canonicalFrameClusterFraction = min(max(0.0, canonicalFrameClusterFraction), 0.5)
            self.marginaliaEdgeMarginInches = max(0, marginaliaEdgeMarginInches)
            self.marginalFitClearanceInches = max(0, marginalFitClearanceInches)
        }
    }

    /// Input descriptor for a single deskewed/dewarped page entering Pass 2 harmonization.
    public struct PageInput: Sendable, Equatable, Codable {
        /// Zero-based sequential page index in the output book.
        public let pageIndex: Int
        /// Logical side (`.verso`, `.recto`, or `.single`).
        public let side: PageSide
        /// Dimensions of the physical deskewed/dewarped page raster in pixels.
        public let pageSize: Size2I
        /// Scan resolution in DPI (typically 600).
        public let dpi: Int
        /// Pass 1 content box detection result.
        public let detection: ContentBoxDetector.DetectionResult
        /// Whether the page carries a confirmed running header. Such a page always hangs from the frame top, even
        /// when it holds only a few lines (`false` when header detection is off, and for inputs written before 7.1.1).
        public let hasRunningHeader: Bool

        public init(
            pageIndex: Int,
            side: PageSide,
            pageSize: Size2I,
            dpi: Int = 600,
            detection: ContentBoxDetector.DetectionResult,
            hasRunningHeader: Bool = false
        ) {
            self.pageIndex = pageIndex
            self.side = side
            self.pageSize = pageSize
            self.dpi = dpi
            self.detection = detection
            self.hasRunningHeader = hasRunningHeader
        }

        private enum CodingKeys: String, CodingKey {
            case pageIndex, side, pageSize, dpi, detection, hasRunningHeader
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            pageIndex = try c.decode(Int.self, forKey: .pageIndex)
            side = try c.decode(PageSide.self, forKey: .side)
            pageSize = try c.decode(Size2I.self, forKey: .pageSize)
            dpi = try c.decode(Int.self, forKey: .dpi)
            detection = try c.decode(ContentBoxDetector.DetectionResult.self, forKey: .detection)
            hasRunningHeader = try c.decodeIfPresent(Bool.self, forKey: .hasRunningHeader) ?? false
        }
    }

    /// Computed layout plan for a single page on the canonical output canvas.
    public struct PageLayoutPlan: Sendable, Equatable, Codable {
        /// Zero-based sequential page index.
        public let pageIndex: Int
        /// Logical side of the page.
        public let side: PageSide
        /// Assigned 3-tier placement policy.
        public let tier: PlacementTier
        /// Whether Pass 2 canonical-width outlier trimming modified this page's content box.
        public var wasOutlierTrimmed: Bool
        /// Refined content bounding box in the source page's coordinate space (`nil` if blank page).
        public var sourceContentBox: Rect2I?
        /// Retained foreground cluster boxes in source page coordinates.
        public var retainedClusterBoxes: [Rect2I]
        /// Rejected noise cluster boxes in source page coordinates (including any Pass 2 trimmed smudges).
        public let rejectedClusterBoxes: [Rect2I]
        /// The rejected clusters with the rule that left each out (`nil` for plans written before reasons existed).
        /// ``MarginHarmonizer/renderPage(from:plan:)`` erases inside the content box only those whose reason is
        /// ``ContentBoxDetector/RejectionReason/erasedInsideBox``.
        public var rejectedClusters: [ContentBoxDetector.RejectedCluster]?
        /// Marks at a line end outside the content box, in source page coordinates, drawn where they stand
        /// relative to the box (`nil` when the page has none, and for a box set by hand).
        public var hangingMarkBoxes: [Rect2I]?
        /// Pieces of print freed from a crease at the cut when only its spine was erased, in source page coordinates
        /// (``ContentBoxDetector/DetectionResult/creaseJoinedPieces``; `nil` when the page has none, for a box set by
        /// hand, and in plans written before the field existed). The page review warns when several lie level with
        /// the box.
        public var creaseJoinedPieceBoxes: [Rect2I]?
        /// The page's text block in source page coordinates (``ContentBoxDetector/DetectionResult/textBlockBox``;
        /// `nil` for a blank page, for a box set by hand, and in plans written before the field existed).
        public var textBlockBox: Rect2I?
        /// Retained clusters that stand wholly beside the text block, level with its rows: side notes, marginal
        /// numbers and references (``ContentBoxDetector/DetectionResult/marginaliaBoxes``; `nil` when the page has
        /// none, for a box set by hand, and in plans written before the field existed).
        public var marginaliaBoxes: [Rect2I]?
        /// Target destination origin `(x, y)` on the canonical output canvas where `sourceContentBox.origin` is placed.
        /// Left to right the page is placed by its text block or by its whole box (see ``MarginHarmonizer``); this
        /// is still where the box's origin lands.
        public var destinationOrigin: Point2I
        /// Target canonical output canvas dimensions in pixels (at `dpi`, typically 600 DPI).
        public var canvasSize: Size2I
        /// For Tier 2 pages, which vertical edge was pinned to the canonical frame; for Tier 3 pages, `.bottom`
        /// when a narrow opening sits on the frame bottom (`nil` for Tier 1, for other Tier 3 pages and for plans
        /// written before Substep 6.1.2).
        public var verticalAnchorEdge: VerticalAnchorEdge?
        /// For dimensional outliers (Substep 6.2.1), the page size this page should get on its own canvas
        /// (`nil` for canonical pages and for plans written before 6.2.1).
        public var proposedCanvasSize: Size2I?
        /// Why a page that is not a dimensional outlier got a canvas of its own (``canvasSize`` larger than the
        /// book's): ``boxLargerThanCanvas`` when its box did not fit the book's canvas. `nil` for a page on the
        /// book's canvas, for outliers, and for plans written before the field existed.
        public var ownCanvasReason: String?
        /// How far the fit moved the page left to right, in pixels (negative: to the left), when the page was placed
        /// by its text block and its content box (marginal print, or a speck kept beside the text) would otherwise
        /// have come closer than ``Configuration/marginalFitClearanceInches`` to a side edge of the canvas, or past
        /// it. `nil` when the fit moved nothing, for a page placed by its whole box, for a box set by hand, for a
        /// dimensional outlier, for a box wider than the canvas, and in plans written before the field existed.
        public var marginalFitShiftPixels: Int?

        /// The ``ownCanvasReason`` of a page whose box is wider or taller than the book's canvas.
        public static let boxLargerThanCanvas = "boxLargerThanCanvas"

        /// The content box without the marginal print: the union of the retained cluster boxes that are not in
        /// ``marginaliaBoxes`` (``sourceContentBox`` when there are none, or nothing else).
        public var sourceContentBoxWithoutMarginalia: Rect2I? {
            guard let marginal = marginaliaBoxes.map(Set.init), !marginal.isEmpty else { return sourceContentBox }
            let body = retainedClusterBoxes.filter { !marginal.contains($0) }
            guard let first = body.first else { return sourceContentBox }
            return body.dropFirst().reduce(first) { $0.union($1) }
        }

        /// Whether the page was classified as a dimensional outlier.
        public var isDimensionOutlier: Bool { proposedCanvasSize != nil }

        public init(
            pageIndex: Int,
            side: PageSide,
            tier: PlacementTier,
            wasOutlierTrimmed: Bool,
            sourceContentBox: Rect2I?,
            retainedClusterBoxes: [Rect2I],
            rejectedClusterBoxes: [Rect2I],
            rejectedClusters: [ContentBoxDetector.RejectedCluster]? = nil,
            hangingMarkBoxes: [Rect2I]? = nil,
            creaseJoinedPieceBoxes: [Rect2I]? = nil,
            textBlockBox: Rect2I? = nil,
            marginaliaBoxes: [Rect2I]? = nil,
            destinationOrigin: Point2I,
            canvasSize: Size2I,
            verticalAnchorEdge: VerticalAnchorEdge? = nil,
            proposedCanvasSize: Size2I? = nil,
            ownCanvasReason: String? = nil,
            marginalFitShiftPixels: Int? = nil
        ) {
            self.ownCanvasReason = ownCanvasReason
            self.marginalFitShiftPixels = marginalFitShiftPixels
            self.rejectedClusters = rejectedClusters
            self.hangingMarkBoxes = hangingMarkBoxes
            self.creaseJoinedPieceBoxes = creaseJoinedPieceBoxes
            self.textBlockBox = textBlockBox
            self.marginaliaBoxes = marginaliaBoxes
            self.verticalAnchorEdge = verticalAnchorEdge
            self.proposedCanvasSize = proposedCanvasSize
            self.pageIndex = pageIndex
            self.side = side
            self.tier = tier
            self.wasOutlierTrimmed = wasOutlierTrimmed
            self.sourceContentBox = sourceContentBox
            self.retainedClusterBoxes = retainedClusterBoxes
            self.rejectedClusterBoxes = rejectedClusterBoxes
            self.destinationOrigin = destinationOrigin
            self.canvasSize = canvasSize
        }
    }

    /// Book-wide harmonization result across all pages.
    public struct BookLayoutModel: Sendable, Equatable, Codable {
        /// Uniform output canvas dimensions in pixels (at processing DPI, typically 600 DPI).
        public let canvasSize: Size2I
        /// Canonical text frame for `.verso` (left) pages on the output canvas: left to right the text block without
        /// its marginal print, so `minX` is the side margin; top to bottom the content box.
        public let versoCanonicalFrame: Rect2I
        /// Canonical text frame for `.recto` (right) and `.single` pages on the output canvas (as ``versoCanonicalFrame``).
        public let rectoCanonicalFrame: Rect2I
        /// Per-page layout plans in page order.
        public let pagePlans: [PageLayoutPlan]

        public init(
            canvasSize: Size2I,
            versoCanonicalFrame: Rect2I,
            rectoCanonicalFrame: Rect2I,
            pagePlans: [PageLayoutPlan]
        ) {
            self.canvasSize = canvasSize
            self.versoCanonicalFrame = versoCanonicalFrame
            self.rectoCanonicalFrame = rectoCanonicalFrame
            self.pagePlans = pagePlans
        }
    }

    public let configuration: Configuration

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// The book's body text width that Pass 2 trims wider pages to (before the allowed excess): the explicit
    /// `--content-box-size` width, or the 75th percentile of the IQR-filtered widths of the pages' content boxes,
    /// leaving out boxes narrower than 35 % of the median page width when there are wider ones.
    /// - Parameter pages: The pages that share the book's size (dimensional outliers left out).
    /// - Returns: The width in pixels at the pages' DPI.
    public func canonicalWidthPrior(_ pages: [PageInput]) -> Int {
        guard let first = pages.first else { return 1 }
        let referenceDPI = max(72, first.dpi)
        if let explicitBox = configuration.targetContentBoxSize?.sizeInPixels(atDPI: referenceDPI) {
            return max(1, explicitBox.width)
        }
        // The text width without the marginal print: side notes do not widen the book's block.
        let rawBoxes = pages.compactMap(\.detection.contentBoxWithoutMarginalia).filter { !$0.isEmpty }
        let medianPageWidth = Self.percentileInt(pages.map(\.pageSize.width), p: 0.50) ?? first.pageSize.width
        let substantialWidths = rawBoxes.map(\.width).filter { $0 >= medianPageWidth * 35 / 100 }
        let widthSamplesForPrior = substantialWidths.isEmpty ? rawBoxes.map(\.width) : substantialWidths
        let filteredWidthSamples = Self.filterOutliersIQR(
            widthSamplesForPrior,
            maxDeviationFraction: configuration.canonicalDimensionOutlierToleranceFraction,
            iqrMultiplier: configuration.canonicalDimensionIQROutlierMultiplier
        )
        return Self.percentileInt(filteredWidthSamples, p: 0.75) ?? (medianPageWidth * 70 / 100)
    }

    /// Performs Pass 2 book-wide statistical outlier rejection, estimates canonical text frames,
    /// and classifies & positions every page according to the 3-tier layout policy.
    ///
    /// - Parameter dimensionOutliers: Page indices classified as dimensional outliers (Substep 6.2.1). They are
    ///   left out of the median page size and the canonical frame, and are forced to Tier 3 with
    ///   `proposedCanvasSize` set to `outlierCanvasSizes[pageIndex]` (or their own size). When fewer than three
    ///   canonical pages (`minimumCanonicalPages`, 1 for a manual list) would remain, the set is ignored.
    /// - Parameter forcedTiers: Tiers an agent or user fixed for specific pages (Substep 6.3.1), keyed by page index.
    ///   A forced page is placed by its tier's rule whatever its measured size; automatic classification is skipped for it.
    ///
    /// - Parameter marginaliaModel: The book's marginalia zones (``ContentBoxDetector/learnMarginalia(from:dpi:)``).
    ///   With a zone, each side margin of an automatic canvas is at least the larger zone's outer limit plus
    ///   ``Configuration/marginaliaEdgeMarginInches``; an explicit `targetPageSize` keeps its canvas and margins.
    ///
    /// A page that is not an outlier and whose box is wider or taller than the canvas gets a canvas of its own
    /// (``PageLayoutPlan/ownCanvasReason``), so the box is never cut at the canvas edge; a forced tier does not stop
    /// it, since no tier can place such a box whole. An explicit `targetPageSize` keeps the shared canvas.
    public func harmonizeBook(
        pages: [PageInput],
        detector: ContentBoxDetector = ContentBoxDetector(),
        dimensionOutliers: Set<Int> = [],
        outlierCanvasSizes: [Int: Size2I] = [:],
        minimumCanonicalPages: Int = 3,
        forcedTiers: [Int: PlacementTier] = [:],
        marginaliaModel: ContentBoxDetector.MarginaliaModel? = nil
    ) -> BookLayoutModel {
        guard !pages.isEmpty else {
            if configuration.targetPageSize == nil && configuration.targetContentBoxSize == nil {
                let fallbackCanvas = Size2I(width: 3000, height: 4500)
                let fallbackFrame = Rect2I(x: 300, y: 360, width: 2400, height: 3780)
                return BookLayoutModel(
                    canvasSize: fallbackCanvas,
                    versoCanonicalFrame: fallbackFrame,
                    rectoCanonicalFrame: fallbackFrame,
                    pagePlans: []
                )
            }
            let fallbackDPI = 600
            let (vTop, vBot) = configuration.margins.verticalMargins(dpi: fallbackDPI)
            let vHoriz = configuration.margins.horizontalMargins(for: .verso, dpi: fallbackDPI)
            let rHoriz = configuration.margins.horizontalMargins(for: .recto, dpi: fallbackDPI)
            let explicitPage = configuration.targetPageSize?.sizeInPixels(atDPI: fallbackDPI)
            let explicitBox = configuration.targetContentBoxSize?.sizeInPixels(atDPI: fallbackDPI)
            let textW = explicitBox?.width ?? max(1, (explicitPage?.width ?? 3000) - min(vHoriz.left + vHoriz.right, rHoriz.left + rHoriz.right))
            let textH = explicitBox?.height ?? max(1, (explicitPage?.height ?? 4500) - (vTop + vBot))
            let canvasW = explicitPage?.width ?? max(textW + vHoriz.left + vHoriz.right, textW + rHoriz.left + rHoriz.right)
            let canvasH = explicitPage?.height ?? (textH + vTop + vBot)
            let clampedTextW = min(max(1, canvasW), max(1, textW))
            let clampedTextH = min(max(1, canvasH), max(1, textH))
            let topY = Self.proportionalOrigin(span: clampedTextH, canvasSpan: max(1, canvasH), leadingMargin: vTop, trailingMargin: vBot)
            let versoX = Self.proportionalOrigin(span: clampedTextW, canvasSpan: max(1, canvasW), leadingMargin: vHoriz.left, trailingMargin: vHoriz.right)
            let rectoX = Self.proportionalOrigin(span: clampedTextW, canvasSpan: max(1, canvasW), leadingMargin: rHoriz.left, trailingMargin: rHoriz.right)
            return BookLayoutModel(
                canvasSize: Size2I(width: max(1, canvasW), height: max(1, canvasH)),
                versoCanonicalFrame: Rect2I(x: versoX, y: topY, width: clampedTextW, height: clampedTextH),
                rectoCanonicalFrame: Rect2I(x: rectoX, y: topY, width: clampedTextW, height: clampedTextH),
                pagePlans: []
            )
        }

        let referenceDPI = max(72, pages[0].dpi)
        let (topMargin, bottomMargin) = configuration.margins.verticalMargins(dpi: referenceDPI)
        let explicitCanvasSize = configuration.targetPageSize?.sizeInPixels(atDPI: referenceDPI)
        // Ruling R8: in a book with side notes each side margin holds the notes' zone and a little white beyond it,
        // the same on both sides, so the text block stays centred whichever side the notes of a page stand on.
        let zoneExtentInches = max(marginaliaModel?.left?.toInches ?? 0, marginaliaModel?.right?.toInches ?? 0)
        let marginaliaSideMargin = zoneExtentInches > 0 && explicitCanvasSize == nil
            ? Int(((zoneExtentInches + configuration.marginaliaEdgeMarginInches) * Double(referenceDPI)).rounded())
            : 0
        func sideMargins(_ side: PageSide) -> (left: Int, right: Int) {
            let configured = configuration.margins.horizontalMargins(for: side, dpi: referenceDPI)
            return (max(configured.left, marginaliaSideMargin), max(configured.right, marginaliaSideMargin))
        }
        let versoMargins = sideMargins(.verso)
        let rectoMargins = sideMargins(.recto)

        let minHMargin = min(versoMargins.left + versoMargins.right, rectoMargins.left + rectoMargins.right)
        let minVMargin = topMargin + bottomMargin
        let explicitContentBoxSize = configuration.targetContentBoxSize?.sizeInPixels(atDPI: referenceDPI)

        // Step 1: Collect raw non-empty content widths and heights to estimate the 75th-percentile
        // canonical width prior for Pass 2 smudge outlier rejection (or use explicit `--content-box-size` width).
        let canonicalCandidates = pages.filter { !dimensionOutliers.contains($0.pageIndex) }
        let outlierSet: Set<Int> = canonicalCandidates.count >= minimumCanonicalPages ? dimensionOutliers : []
        let statPages = outlierSet.isEmpty ? pages : canonicalCandidates
        let medianPageWidth = Self.percentileInt(statPages.map(\.pageSize.width), p: 0.50) ?? pages[0].pageSize.width
        let medianPageHeight = Self.percentileInt(statPages.map(\.pageSize.height), p: 0.50) ?? pages[0].pageSize.height
        let priorCanonicalWidth = canonicalWidthPrior(statPages)

        // Step 2: Run Pass 2 outlier refinement on any page whose raw content box exceeds
        // priorCanonicalWidth * (1 + pass2OutlierWidthExcessFraction).
        var refinedDetections: [ContentBoxDetector.DetectionResult] = []
        var outlierTrimFlags: [Bool] = []
        refinedDetections.reserveCapacity(pages.count)
        outlierTrimFlags.reserveCapacity(pages.count)

        for page in pages {
            // A dimensional outlier keeps its whole text block: its width is not the book's width.
            let refined = outlierSet.contains(page.pageIndex) ? page.detection : detector.refineWithCanonicalWidthPrior(
                page.detection,
                canonicalWidth: priorCanonicalWidth,
                maxWidthExcessFraction: configuration.pass2OutlierWidthExcessFraction,
                dpi: page.dpi
            )
            let trimmed = (refined.contentBox != page.detection.contentBox)
            refinedDetections.append(refined)
            outlierTrimFlags.append(trimmed)
        }

        // Step 3: The canonical text block is the largest refined body block of the main size cluster (unless
        // overridden via `targetContentBoxSize`), so the widest clean text block touches the side margins and the
        // tallest box touches the top and bottom margins. Widths are those of the text blocks (the columns of the
        // body's lines, without marginal print: ``textColumns(of:box:)``), heights those of the content boxes.
        // IQR and median-deviation rejection keep title pages and foldouts out; the cluster keeps out boxes inflated
        // by gutter shadows or scan-edge ink.
        let refinedBlocks = pages.indices
            .filter { !outlierSet.contains(pages[$0].pageIndex) }
            .compactMap { idx -> Rect2I? in
                guard let box = refinedDetections[idx].contentBox, !box.isEmpty else { return nil }
                return Self.textColumns(of: refinedDetections[idx], box: box)
            }
        let bodyCandidateBlocks = refinedBlocks.filter { block in
            block.width >= priorCanonicalWidth * 75 / 100
        }
        let referenceBlocks = bodyCandidateBlocks.isEmpty ? refinedBlocks : bodyCandidateBlocks

        let candidateWidths = referenceBlocks.map(\.width)
        let candidateHeights = referenceBlocks.map(\.height)

        let filteredWidths = Self.filterOutliersIQR(
            candidateWidths,
            maxDeviationFraction: configuration.canonicalDimensionOutlierToleranceFraction,
            iqrMultiplier: configuration.canonicalDimensionIQROutlierMultiplier
        )
        let filteredHeights = Self.filterOutliersIQR(
            candidateHeights,
            maxDeviationFraction: configuration.canonicalDimensionOutlierToleranceFraction,
            iqrMultiplier: configuration.canonicalDimensionIQROutlierMultiplier
        )

        let fallbackBaseWidth = explicitCanvasSize?.width ?? medianPageWidth
        let fallbackBaseHeight = explicitCanvasSize?.height ?? medianPageHeight
        let rawCanonicalTextWidth = explicitContentBoxSize?.width
            ?? Self.largestInMainCluster(filteredWidths, windowFraction: configuration.canonicalFrameClusterFraction)
            ?? max(1, fallbackBaseWidth - minHMargin)
        let rawCanonicalTextHeight = explicitContentBoxSize?.height
            ?? Self.largestInMainCluster(filteredHeights, windowFraction: configuration.canonicalFrameClusterFraction)
            ?? max(1, fallbackBaseHeight - minVMargin)

        let canvasSize: Size2I
        let canonicalTextWidth: Int
        let canonicalTextHeight: Int
        let canonicalTopY: Int
        let versoLeftX: Int
        let rectoLeftX: Int

        if let explicitCanvas = explicitCanvasSize {
            let canvasW = max(1, explicitCanvas.width)
            let canvasH = max(1, explicitCanvas.height)
            canvasSize = Size2I(width: canvasW, height: canvasH)
            canonicalTextWidth = min(canvasW, max(1, rawCanonicalTextWidth))
            canonicalTextHeight = min(canvasH, max(1, rawCanonicalTextHeight))
            canonicalTopY = Self.proportionalOrigin(
                span: canonicalTextHeight,
                canvasSpan: canvasH,
                leadingMargin: topMargin,
                trailingMargin: bottomMargin
            )
            versoLeftX = Self.proportionalOrigin(
                span: canonicalTextWidth,
                canvasSpan: canvasW,
                leadingMargin: versoMargins.left,
                trailingMargin: versoMargins.right
            )
            rectoLeftX = Self.proportionalOrigin(
                span: canonicalTextWidth,
                canvasSpan: canvasW,
                leadingMargin: rectoMargins.left,
                trailingMargin: rectoMargins.right
            )
        } else {
            // The canvas hugs the text block: the block plus the configured margins, whatever the scanned paper size.
            canonicalTextWidth = max(1, rawCanonicalTextWidth)
            canonicalTextHeight = max(1, rawCanonicalTextHeight)
            let neededVersoW = canonicalTextWidth + versoMargins.left + versoMargins.right
            let neededRectoW = canonicalTextWidth + rectoMargins.left + rectoMargins.right
            let canvasW = max(1, max(neededVersoW, neededRectoW))
            let canvasH = max(1, canonicalTextHeight + topMargin + bottomMargin)
            canvasSize = Size2I(width: canvasW, height: canvasH)
            canonicalTopY = topMargin
            versoLeftX = versoMargins.left
            rectoLeftX = rectoMargins.left
        }

        let versoFrame = Rect2I(
            x: versoLeftX,
            y: canonicalTopY,
            width: canonicalTextWidth,
            height: canonicalTextHeight
        )
        let rectoFrame = Rect2I(
            x: rectoLeftX,
            y: canonicalTopY,
            width: canonicalTextWidth,
            height: canonicalTextHeight
        )

        // Step 4: Where the text block sits on the scans, per side: the median edges of the full-size body blocks
        // (left to right the text block, top to bottom the box). Partial and floating pages are placed relative to
        // it, so binding offsets and uneven crops do not move them.
        func isFullSize(_ box: Rect2I) -> Bool {
            abs(Double(box.width - canonicalTextWidth)) / Double(canonicalTextWidth) <= configuration.fullWidthToleranceFraction
                && abs(Double(box.height - canonicalTextHeight)) / Double(canonicalTextHeight) <= configuration.fullHeightToleranceFraction
        }
        func medianFrame(_ boxes: [Rect2I]) -> Rect2I? {
            guard let minX = Self.percentileInt(boxes.map(\.minX), p: 0.5),
                  let minY = Self.percentileInt(boxes.map(\.minY), p: 0.5),
                  let maxX = Self.percentileInt(boxes.map(\.maxX), p: 0.5),
                  let maxY = Self.percentileInt(boxes.map(\.maxY), p: 0.5) else { return nil }
            return Rect2I(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
        }
        var fullSizeBoxesBySide: [PageSide: [Rect2I]] = [:]
        for (idx, page) in pages.enumerated() where !outlierSet.contains(page.pageIndex) {
            if let box = refinedDetections[idx].contentBox, !box.isEmpty {
                let block = Self.textColumns(of: refinedDetections[idx], box: box)
                if isFullSize(block) { fullSizeBoxesBySide[page.side, default: []].append(block) }
            }
        }
        let pooledSourceFrame = medianFrame(fullSizeBoxesBySide.values.flatMap { $0 })
        let sourceFramesBySide = fullSizeBoxesBySide.compactMapValues { medianFrame($0) }
        func sourceFrame(for page: PageInput) -> Rect2I {
            if let frame = sourceFramesBySide[page.side] ?? pooledSourceFrame { return frame }
            // No full-size body page at all: assume the text block is centered on the scan.
            return Rect2I(
                x: (page.pageSize.width - canonicalTextWidth) / 2,
                y: (page.pageSize.height - canonicalTextHeight) / 2,
                width: canonicalTextWidth,
                height: canonicalTextHeight
            )
        }
        let edgeAnchorTolerance = max(24, Int((Double(canonicalTextHeight) * 0.12).rounded()))
        let centeredTolerance = max(referenceDPI * 3 / 10, canonicalTextWidth * 8 / 100)
        let clearance = Int((configuration.marginalFitClearanceInches * Double(referenceDPI)).rounded())

        // Step 5: Classify each page into Tier 1, Tier 2, or Tier 3 and compute its target origin. Every page is
        // centered left to right in its frame, except a floating page whose text sits off to one side.
        var plans: [PageLayoutPlan] = []
        plans.reserveCapacity(pages.count)

        for (idx, page) in pages.enumerated() {
            let det = refinedDetections[idx]
            let targetFrame = (page.side == .verso) ? versoFrame : rectoFrame

            guard let box = det.contentBox, !box.isEmpty else {
                plans.append(
                    PageLayoutPlan(
                        pageIndex: page.pageIndex,
                        side: page.side,
                        tier: .standaloneFloating,
                        wasOutlierTrimmed: outlierTrimFlags[idx],
                        sourceContentBox: nil,
                        retainedClusterBoxes: [],
                        rejectedClusterBoxes: det.rejectedBoxes,
                        rejectedClusters: det.rejectedClusters,
                        destinationOrigin: Point2I(x: targetFrame.minX, y: targetFrame.minY),
                        canvasSize: canvasSize,
                        proposedCanvasSize: outlierSet.contains(page.pageIndex)
                            ? (outlierCanvasSizes[page.pageIndex] ?? page.pageSize) : nil
                    )
                )
                continue
            }

            // Left to right the page is measured by its text block, top to bottom by its box.
            let block = Self.textColumns(of: det, box: box)
            let widthRatioDiff = abs(Double(block.width - targetFrame.width)) / Double(max(1, targetFrame.width))
            let heightRatioDiff = abs(Double(box.height - targetFrame.height)) / Double(max(1, targetFrame.height))
            let heightRatio = Double(box.height) / Double(max(1, targetFrame.height))

            let isOutlier = outlierSet.contains(page.pageIndex)
            let forcedTier = forcedTiers[page.pageIndex]
            let hasHeader = page.hasRunningHeader && !isOutlier
            let matchesCanonicalWidth = !isOutlier && widthRatioDiff <= configuration.fullWidthToleranceFraction
            let matchesCanonicalHeight = !isOutlier && heightRatioDiff <= configuration.fullHeightToleranceFraction
            let tier: PlacementTier = forcedTier ?? {
                if matchesCanonicalWidth && matchesCanonicalHeight { return .fullBody }
                // A page with a running header always hangs from the top, however little text it has.
                if hasHeader { return .edgeAnchoredPartial }
                if matchesCanonicalWidth && heightRatio >= configuration.minPartialHeightFraction && box.height < targetFrame.height {
                    return .edgeAnchoredPartial
                }
                return .standaloneFloating
            }()

            let source = sourceFrame(for: page)
            // What is placed left to right: the text block when it has the frame's width (the marginal print hangs
            // into the margins); otherwise the whole box, or the text block when the box is wider than the frame.
            let tolerance = configuration.fullWidthToleranceFraction
            let placed = matchesCanonicalWidth || Double(box.width) > Double(canonicalTextWidth) * (1 + tolerance) ? block : box
            let centeredPlacedX = targetFrame.minX + (targetFrame.width - placed.width) / 2
            let topY = Self.clampOrigin(targetFrame.minY, span: box.height, canvasSpan: canvasSize.height)
            let naturalY = Self.clampOrigin(
                targetFrame.minY + (box.minY - source.minY), span: box.height, canvasSpan: canvasSize.height
            )
            let topDistance = abs(box.minY - source.minY)
            let bottomDistance = abs(box.maxY - source.maxY)
            let reachesFoot = bottomDistance <= topDistance && bottomDistance <= edgeAnchorTolerance
            let bottomY = Self.clampOrigin(targetFrame.maxY - box.height, span: box.height, canvasSpan: canvasSize.height)
            let placedX: Int
            let destY: Int
            var anchorEdge: VerticalAnchorEdge? = nil

            switch tier {
            case .fullBody:
                // Tier 1 — full body page: centered, top on the frame top, so headers stay put across page turns.
                placedX = centeredPlacedX
                destY = topY
            case .edgeAnchoredPartial:
                // Tier 2 — partial page. A header page hangs from the top; otherwise a block that reaches the foot of
                // the text block (a chapter opening) sits on the frame bottom, and one that starts at its head (a
                // chapter ending) hangs from the top. Anything else keeps its natural height.
                placedX = centeredPlacedX
                if hasHeader {
                    anchorEdge = .top
                    destY = topY
                } else if reachesFoot {
                    anchorEdge = .bottom
                    destY = bottomY
                } else if topDistance <= edgeAnchorTolerance {
                    anchorEdge = .top
                    destY = topY
                } else {
                    anchorEdge = .natural
                    destY = naturalY
                }
            case .standaloneFloating:
                // Tier 3 — title pages, dedications, dividers, ornaments: keep the offset from the scan's text block.
                // Text centered on the scan stays centered; text off to one side keeps its offset from the center.
                let offsetFromCenter = (placed.minX + placed.width / 2) - (source.minX + source.width / 2)
                placedX = abs(offsetFromCenter) <= centeredTolerance
                    ? centeredPlacedX
                    : targetFrame.minX + targetFrame.width / 2 + offsetFromCenter - placed.width / 2
                // A headerless opening narrower than the text block (a lectio or section opening set in a narrower
                // measure) that runs to its foot sits on the frame bottom, like a full-width chapter opening
                // (Substep 7.1.2, fix 4). The test is stricter than Tier 2's: the block must end within 1/4 in of
                // the foot and drop at least twice as far from the head, so a short opening, a title page or a
                // header page whose header went undetected keeps its offset. A forced tier keeps it too.
                let opensAtFoot = forcedTier == nil && !isOutlier
                    && bottomDistance <= referenceDPI / 4 && topDistance >= 2 * bottomDistance
                    && heightRatio >= configuration.minPartialHeightFraction && box.height < targetFrame.height
                if opensAtFoot { anchorEdge = .bottom }
                destY = opensAtFoot ? bottomY : naturalY
            }

            // The fit: the whole box lies on the canvas, `clearance` clear of its side edges, moved by the least
            // amount that achieves it; a box too wide for the clearance but not for the canvas is centred on it. A
            // box wider than the canvas starts at its left edge (and gets a canvas of its own below).
            let boxX = placedX - (placed.minX - box.minX)
            let fittedX: Int
            if box.width <= canvasSize.width - 2 * clearance {
                fittedX = min(max(boxX, clearance), canvasSize.width - clearance - box.width)
            } else if box.width <= canvasSize.width {
                fittedX = (canvasSize.width - box.width) / 2
            } else {
                fittedX = 0
            }
            let placedByBlock = placed.minX != box.minX || placed.maxX != box.maxX
            var fitShift: Int? = placedByBlock && !isOutlier && fittedX != boxX && box.width <= canvasSize.width
                ? fittedX - boxX : nil
            let destOrigin = Point2I(x: fittedX, y: destY)

            // A box wider or taller than the book's canvas would be cut at its edge: the page gets a canvas of its
            // own, in each axis where the box does not fit the box plus the book's margins, with the box at the
            // leading margin. An explicit `--page-size` keeps the shared canvas (the page review reports the
            // overflow); a dimensional outlier has its own rule.
            var pageCanvas = canvasSize
            var placedOrigin = destOrigin
            var ownCanvasReason: String? = nil
            if !isOutlier, explicitCanvasSize == nil, box.width > canvasSize.width || box.height > canvasSize.height {
                let sideMargins = configuration.margins.horizontalMargins(for: page.side, dpi: referenceDPI)
                if box.width > canvasSize.width {
                    pageCanvas = Size2I(width: box.width + max(0, sideMargins.left) + max(0, sideMargins.right), height: pageCanvas.height)
                    placedOrigin = Point2I(x: max(0, sideMargins.left), y: placedOrigin.y)
                    fitShift = nil
                }
                if box.height > canvasSize.height {
                    pageCanvas = Size2I(width: pageCanvas.width, height: box.height + max(0, topMargin) + max(0, bottomMargin))
                    placedOrigin = Point2I(x: placedOrigin.x, y: max(0, topMargin))
                }
                ownCanvasReason = PageLayoutPlan.boxLargerThanCanvas
            }

            plans.append(
                PageLayoutPlan(
                    pageIndex: page.pageIndex,
                    side: page.side,
                    tier: tier,
                    wasOutlierTrimmed: outlierTrimFlags[idx],
                    sourceContentBox: box,
                    retainedClusterBoxes: det.retainedClusters.map(\.exactBounds),
                    rejectedClusterBoxes: det.rejectedBoxes,
                    rejectedClusters: det.rejectedClusters,
                    hangingMarkBoxes: det.hangingMarks.isEmpty ? nil : det.hangingMarks,
                    creaseJoinedPieceBoxes: det.creaseJoinedPieces.isEmpty ? nil : det.creaseJoinedPieces,
                    textBlockBox: det.textBlockBox,
                    marginaliaBoxes: det.marginaliaBoxes.isEmpty ? nil : det.marginaliaBoxes,
                    destinationOrigin: placedOrigin,
                    canvasSize: pageCanvas,
                    verticalAnchorEdge: anchorEdge,
                    proposedCanvasSize: isOutlier ? (outlierCanvasSizes[page.pageIndex] ?? page.pageSize) : nil,
                    ownCanvasReason: ownCanvasReason,
                    marginalFitShiftPixels: fitShift
                )
            )
        }

        return BookLayoutModel(
            canvasSize: canvasSize,
            versoCanonicalFrame: versoFrame,
            rectoCanonicalFrame: rectoFrame,
            pagePlans: plans
        )
    }

    /// Renders a cleaned & harmonized 600 DPI `BinaryBitmap` on the canonical canvas according to `plan`.
    ///
    /// Outside `plan.sourceContentBox` only `plan.hangingMarkBoxes` are drawn (marks at a line end, where they stand
    /// relative to the box). Inside it the page is copied whole, and then only the rejected clusters whose reason is
    /// ``ContentBoxDetector/RejectionReason/erasedInsideBox`` (identified as not print: a crease sliver, leaf
    /// edges, line art, a border line, a smudge, an edge texture; or larger than a speck and misplaced) are
    /// erased, except where the rectangle of a retained cluster, a speck or a lone glyph covers them. A cluster that was
    /// merely too small or too isolated to set the box (a full stop after a footnote figure, a quotation mark, the
    /// dot of an i) is drawn: what sets the box and what is drawn inside it are two questions. A plan without
    /// reasons erases nothing inside the box.
    public func renderPage(
        from sourceBitmap: borrowing BinaryBitmap,
        plan: PageLayoutPlan
    ) -> BinaryBitmap {
        let canvasW = max(1, plan.canvasSize.width)
        let canvasH = max(1, plan.canvasSize.height)
        var canvas = BinaryBitmap(width: canvasW, height: canvasH, initialBlack: false)

        guard let contentBox = plan.sourceContentBox, !contentBox.isEmpty else {
            return canvas
        }

        func destination(of rect: Rect2I) -> Point2I {
            Point2I(
                x: plan.destinationOrigin.x + (rect.minX - contentBox.minX),
                y: plan.destinationOrigin.y + (rect.minY - contentBox.minY)
            )
        }

        canvas.blit(from: sourceBitmap.cropped(to: contentBox), at: plan.destinationOrigin, blendMode: .replace)

        let erased = (plan.rejectedClusters ?? [])
            .filter(\.reason.erasedInsideBox)
            .compactMap { $0.box.clamped(to: contentBox) }
        for box in erased {
            canvas.blit(
                from: BinaryBitmap(width: box.width, height: box.height, initialBlack: false),
                at: destination(of: box), blendMode: .replace
            )
        }
        // Where a retained cluster's rectangle crosses an erased one, the page stands as the cluster stands. So
        // does a speck or a lone glyph (rejected, but drawn): the rectangle of a rim or a sliver is mostly empty and
        // would take the marks under it along. Larger drawn clusters (print in the gutter strip) do not restore:
        // their own rectangle could bring a crease back.
        let drawnRejected = (plan.rejectedClusters ?? []).filter { $0.reason == .speck || $0.reason == .loneGlyph }.map(\.box)
        for clusterBox in plan.retainedClusterBoxes + (erased.isEmpty ? [] : drawnRejected) {
            guard let cluster = clusterBox.clamped(to: contentBox) else { continue }
            for box in erased {
                guard let shared = cluster.intersection(box), !shared.isEmpty else { continue }
                canvas.blit(from: sourceBitmap.cropped(to: shared), at: destination(of: shared), blendMode: .or)
            }
        }

        let page = Rect2I(x: 0, y: 0, width: sourceBitmap.width, height: sourceBitmap.height)
        for markBox in plan.hangingMarkBoxes ?? [] {
            guard let mark = markBox.clamped(to: page) else { continue }
            canvas.blit(from: sourceBitmap.cropped(to: mark), at: destination(of: mark), blendMode: .or)
        }

        return canvas
    }

    /// The page's text block left to right and its content box top to bottom: the x-range of
    /// ``ContentBoxDetector/DetectionResult/textBlockBox`` clipped to `box`, or `box` when there is no text block
    /// (a box set by hand, results written before it was recorded) or the clip is empty.
    static func textColumns(of detection: ContentBoxDetector.DetectionResult, box: Rect2I) -> Rect2I {
        guard let block = detection.textBlockBox else { return box }
        let minX = max(box.minX, block.minX), maxX = min(box.maxX, block.maxX)
        guard maxX > minX else { return box }
        return Rect2I(minX: minX, minY: box.minY, maxX: maxX, maxY: box.maxY)
    }

    // MARK: - Statistical Helpers

    /// Filters an array of integer dimensions using Interquartile Range (IQR) and median deviation rules.
    ///
    /// Values outside `[Q1 - iqrMultiplier * IQR, Q3 + iqrMultiplier * IQR]` or deviating by more than
    /// `maxDeviationFraction` from the median are rejected.
    /// If all values would be rejected (e.g. extremely small or dispersed sample), returns the input values unchanged.
    public static func filterOutliersIQR(
        _ values: [Int],
        maxDeviationFraction: Double = 0.25,
        iqrMultiplier: Double = 1.5
    ) -> [Int] {
        guard values.count >= 3 else { return values }
        let sorted = values.sorted()
        guard let q1 = percentileInt(sorted, p: 0.25),
              let median = percentileInt(sorted, p: 0.50),
              let q3 = percentileInt(sorted, p: 0.75),
              median > 0 else {
            return values
        }

        let rawIQR = Double(max(0, q3 - q1))
        // Protect against zero/near-zero IQR in highly uniform pages by establishing a minimum scale proportional to the median.
        let effectiveIQR = max(rawIQR, Double(median) * 0.05)
        let lowerFence = Double(q1) - iqrMultiplier * effectiveIQR
        let upperFence = Double(q3) + iqrMultiplier * effectiveIQR
        let maxDeviation = Double(median) * maxDeviationFraction

        let filtered = sorted.filter { val in
            let dVal = Double(val)
            let withinIQRFence = dVal >= lowerFence && dVal <= upperFence
            let withinMedianTolerance = abs(dVal - Double(median)) <= maxDeviation
            return withinIQRFence && withinMedianTolerance
        }

        return filtered.isEmpty ? values : filtered
    }

    /// Returns the largest value of the densest cluster: the window `[v, v × (1 + windowFraction)]` holding the most
    /// values (ties go to the larger window).
    ///
    /// Printed text blocks share one size, so full pages bunch together while boxes swollen by noise spread out
    /// above them. When no two values share a window, the plain maximum is returned.
    /// - Returns: `nil` for an empty input.
    public static func largestInMainCluster(_ values: [Int], windowFraction: Double) -> Int? {
        let sorted = values.sorted()
        guard let maximum = sorted.last else { return nil }
        var best: (count: Int, top: Int)? = nil
        var end = 0
        for (start, low) in sorted.enumerated() {
            let limit = Double(low) * (1 + windowFraction)
            end = max(end, start)
            while end + 1 < sorted.count && Double(sorted[end + 1]) <= limit { end += 1 }
            let candidate = (count: end - start + 1, top: sorted[end])
            if let b = best, (candidate.count, candidate.top) < (b.count, b.top) { continue }
            best = candidate
        }
        guard let best, best.count >= 2 else { return maximum }
        return best.top
    }

    private static func percentileInt(_ values: [Int], p: Double) -> Int? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let clampedP = min(max(0.0, p), 1.0)
        let pos = clampedP * Double(sorted.count - 1)
        let lo = Int(pos.rounded(.down))
        let hi = Int(pos.rounded(.up))
        if lo == hi { return sorted[lo] }
        let frac = pos - Double(lo)
        return Int((Double(sorted[lo]) * (1.0 - frac) + Double(sorted[hi]) * frac).rounded())
    }

    private static func clampOrigin(_ origin: Int, span: Int, canvasSpan: Int) -> Int {
        guard canvasSpan > span else { return 0 }
        return min(max(0, origin), canvasSpan - span)
    }

    private static func proportionalOrigin(
        span: Int,
        canvasSpan: Int,
        leadingMargin: Int,
        trailingMargin: Int
    ) -> Int {
        let remaining = max(0, canvasSpan - span)
        let marginSum = max(0, leadingMargin) + max(0, trailingMargin)
        guard marginSum > 0 else {
            return remaining / 2
        }
        let rawOrigin = Int((Double(remaining) * Double(max(0, leadingMargin)) / Double(marginSum)).rounded())
        return clampOrigin(rawOrigin, span: span, canvasSpan: canvasSpan)
    }
}

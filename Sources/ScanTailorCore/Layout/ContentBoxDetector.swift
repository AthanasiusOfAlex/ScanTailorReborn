import ScanTailorContracts

/// Isolates the true page content bounding box (including running headers, footers, and page numbers)
/// while rejecting margin smudges, punch-holes, scanner edge artifacts, and cross-gutter bleed.
///
/// Adapted from ScanTailor-Advanced `filters/select_content/ContentBoxFinder`, augmented with
/// Pass 2 book-wide canonical width prior refinement.
public struct ContentBoxDetector: Sendable {
    public struct Configuration: Sendable, Equatable {
        /// Whether to run `BorderAndSpeckleCleaner` before clustering if the caller hasn't already.
        public var cleanBordersFirst: Bool
        /// Horizontal closing brick width (at 600 DPI) to fuse characters into words/lines.
        public var closingBrickWidthAt600DPI: Int
        /// Vertical closing brick height (at 600 DPI) to fuse diacritics and adjacent baselines.
        public var closingBrickHeightAt600DPI: Int
        /// Outer page margin fraction (`[0, 0.2]`) treated as the peripheral noise danger zone.
        public var outerEdgeMarginFraction: Double
        /// Width of the strip at the cut of a split page, as a fraction of its width (`[0, 0.25]`, default `0.04`;
        /// `.leftVerso` right edge, `.rightRecto` left edge). Creases there are erased before closing; a cluster
        /// wholly inside it does not set the box.
        public var splitEdgeExclusionFraction: Double
        /// Minimum foreground pixel count in the original bitmap for a cluster in the central zone to be retained.
        public var minClusterForegroundPixelsAt600DPI: Int
        /// Maximum vertical gap (as a fraction of page height) between the main text block and
        /// a running header, footer, or page number cluster.
        public var maxHeaderFooterGapFraction: Double
        /// Maximum horizontal overhang (as a fraction of page width) allowed for a small header/footer
        /// outside the main text block's horizontal span.
        public var headerFooterHorizontalToleranceFraction: Double
        /// Column groups cut off from the main text block by an empty gap of at least this fraction of the
        /// content width, and carrying little ink, are rejected (page-edge stack textures, gutter shadows).
        /// `0` disables the check.
        public var edgeNoiseIsolationGapFraction: Double
        /// Strict margins, for camera photos whose margins hold desk residue (mug rims, the paper's own edge,
        /// thumb-index tabs, outline curves of the page stack). Only clusters with real mass form the body;
        /// everything outside the body block must pass as a running header, footer or page number: horizontal
        /// (no taller than twice its width), inside the body's columns and within ``strictMarginGapFraction`` of
        /// the body height from it. Thin line art is removed before clustering, and the body is the text block
        /// found by fusing lines with a brick four times as tall, joined by the head and foot paragraphs of type
        /// above and below it (``ContentBoxDetector/textBlock(_:fine:brickWidth:brickHeight:scale:)``).
        public var strictMargins: Bool
        /// Largest gap between the body and a header or footer in strict mode, as a fraction of the body height.
        public var strictMarginGapFraction: Double

        public init(
            cleanBordersFirst: Bool = true,
            closingBrickWidthAt600DPI: Int = 64,
            closingBrickHeightAt600DPI: Int = 14,
            outerEdgeMarginFraction: Double = 0.035,
            splitEdgeExclusionFraction: Double = 0.04,
            minClusterForegroundPixelsAt600DPI: Int = 36,
            maxHeaderFooterGapFraction: Double = 0.14,
            headerFooterHorizontalToleranceFraction: Double = 0.04,
            edgeNoiseIsolationGapFraction: Double = 0.01,
            strictMargins: Bool = false,
            strictMarginGapFraction: Double = 0.04
        ) {
            self.strictMargins = strictMargins
            self.strictMarginGapFraction = min(max(0.005, strictMarginGapFraction), 0.35)
            self.edgeNoiseIsolationGapFraction = edgeNoiseIsolationGapFraction <= 0 ? 0 : min(max(0.003, edgeNoiseIsolationGapFraction), 0.5)
            self.cleanBordersFirst = cleanBordersFirst
            self.closingBrickWidthAt600DPI = max(8, closingBrickWidthAt600DPI)
            self.closingBrickHeightAt600DPI = max(2, closingBrickHeightAt600DPI)
            self.outerEdgeMarginFraction = min(max(0.0, outerEdgeMarginFraction), 0.25)
            self.splitEdgeExclusionFraction = min(max(0.0, splitEdgeExclusionFraction), 0.25)
            self.minClusterForegroundPixelsAt600DPI = max(4, minClusterForegroundPixelsAt600DPI)
            self.maxHeaderFooterGapFraction = min(max(0.02, maxHeaderFooterGapFraction), 0.35)
            self.headerFooterHorizontalToleranceFraction = min(max(0.0, headerFooterHorizontalToleranceFraction), 0.20)
        }
    }

    /// A morphologically fused cluster with its exact original foreground bounds and pixel mass.
    public struct Cluster: Sendable, Equatable, Codable {
        /// Exact bounding box of original foreground pixels inside this cluster.
        public let exactBounds: Rect2I
        /// Number of original black foreground pixels inside `exactBounds` belonging to this cluster.
        public let foregroundPixels: Int
        /// Ink of the cluster's largest connected component (`nil` in results written before it was recorded).
        /// In text no glyph holds much of its line or paragraph; a rim, a crease or a smudge is one component.
        public let largestComponentPixels: Int?
        /// Number of the cluster's connected components that hold at least 20 px at 600 dpi (dither crumbs are not
        /// counted); `nil` in results written before it was recorded.
        public let pieceCount: Int?
        /// Ink-weighted median height of the boxes of the cluster's connected components: the height `h` such that
        /// the components no taller than `h` hold at least half the cluster's ink. Dither crumbs carry little ink,
        /// so they do not move it as they move the plain median. `nil` in results written before it was recorded.
        public let pieceHeight: Int?
        /// Ink-weighted median width of the boxes of the cluster's connected components, as ``pieceHeight``.
        public let pieceWidth: Int?
        /// `true` for a retained cluster that a printed rule held together with the text before rules were erased
        /// for the clustering: the rule itself (with the letters touching it), a cluster within the closing brick of
        /// a rule, and one wholly under the rectangle of a rule's chain. The width trim of pass 2 keeps it, as it
        /// kept the chain (``ContentBoxDetector/refineWithCanonicalWidthPrior(_:canonicalWidth:maxWidthExcessFraction:dpi:)``).
        /// `nil` otherwise and in results written before it was recorded.
        public let ruleChain: Bool?

        public init(
            exactBounds: Rect2I,
            foregroundPixels: Int,
            largestComponentPixels: Int? = nil,
            pieceCount: Int? = nil,
            pieceHeight: Int? = nil,
            pieceWidth: Int? = nil,
            ruleChain: Bool? = nil
        ) {
            self.exactBounds = exactBounds
            self.foregroundPixels = foregroundPixels
            self.largestComponentPixels = largestComponentPixels
            self.pieceCount = pieceCount
            self.pieceHeight = pieceHeight
            self.pieceWidth = pieceWidth
            self.ruleChain = ruleChain
        }

        /// The same cluster marked as held together with the text by a printed rule (``ruleChain``).
        var inRuleChain: Cluster {
            Cluster(
                exactBounds: exactBounds, foregroundPixels: foregroundPixels, largestComponentPixels: largestComponentPixels,
                pieceCount: pieceCount, pieceHeight: pieceHeight, pieceWidth: pieceWidth, ruleChain: true)
        }
    }

    /// Why a cluster was left out of the content box.
    ///
    /// Two questions are kept apart: what sets the content box, and what is drawn inside it. A reason that
    /// ``identifiesNonPrint`` names a rule that recognized the cluster as something other than print; only such a
    /// cluster is erased where it lies inside the content box. The other reasons say that the cluster was too
    /// small or too far away to set the box, which is no evidence that it is not print: a full stop after a
    /// footnote figure is a speck by its size.
    public enum RejectionReason: String, Sendable, Equatable, Codable, CaseIterable {
        /// A cluster larger than a speck that lies wholly inside the strip along the cut of a split scan (4 % of the
        /// width) and does not fuse with the text: the dots of a gutter shadow, or a short line standing there.
        case gutterStrip
        /// The crease of the spine at the cut of a split scan: a component of the strip taller than 0.3 in (where
        /// letters are joined to it, only its spine, one box per stretch of about 0.5 in), or a tall, thin sliver
        /// hugging the strip. Erased by its own pixels before clustering.
        case creaseSliver
        /// Thin line art on a camera page (the paper's rim, outline curves of the page stack).
        case lineArt
        /// A band of leaf edges seen past the page's outer edge.
        case edgeStack
        /// A tall, thin line along the left or right edge of the scan.
        case borderLine
        /// A small cluster far out in a side margin, taken for a smudge.
        case marginOutlier
        /// Trimmed in pass 2 because it made the box wider than the book's text block.
        case widthTrim
        /// Smaller than a glyph (its longer side under 0.06 in).
        case speck
        /// Lies in the outer edge strip of the scan and does not reach the interior.
        case outerEdge
        /// Outside the body and not placed like a running header, footer or page number.
        case notHeaderOrFooter
        /// Would be ``outerEdge`` or ``notHeaderOrFooter``, but is no larger than a glyph or two (its longer side at
        /// most 0.15 in) and the page is not a camera page: a folio at the corner of the block, a one-letter word
        /// at the start of a line. Too small to be a stamp or an edge texture, so it is drawn where it lies inside
        /// the content box.
        case loneGlyph
        /// On a camera page (strict margins): a cluster outside the body block that does not pass as a running
        /// header, footer or page number. The margins of a photo hold desk residue, the paper's own edge and
        /// gutter streaks, so there the failed test is taken as identification.
        case deskResidue
        /// A column group cut off from the text by an empty gap and carrying little ink: taken for an edge texture
        /// (leaf edges, a gutter shadow, a stamp down the margin). The same rule drops side notes (finding A3).
        case isolatedColumn
        /// Stands beside the text in the columns of a run down the margin (``isRunDownTheMargin(_:scale:)``): a short
        /// word of a download stamp turned 90 degrees, a piece of a streak. Alone it would pass for one of a column
        /// of numbers (``marginalGlyphColumn(_:besideX:runs:scale:)``); its run says what it is.
        case marginRun
        /// The page was laid out as a blank page; nothing of it is drawn.
        case blankPage
        /// No reason was recorded (results written before reasons existed).
        case unspecified

        /// Whether the reason names a rule that recognized the cluster as not print (a crease, leaf edges, line
        /// art, a border line, a smudge, an edge texture behind a gap). Being small, near the scan's edge or unlike
        /// a header is not such a rule.
        public var identifiesNonPrint: Bool {
            switch self {
            case .creaseSliver, .lineArt, .edgeStack, .borderLine, .marginOutlier, .widthTrim, .isolatedColumn,
                 .marginRun, .deskResidue: true
            case .gutterStrip, .speck, .outerEdge, .notHeaderOrFooter, .loneGlyph, .blankPage, .unspecified: false
            }
        }

        /// Whether a cluster rejected for this reason is erased where it lies inside the content box: every cluster
        /// identified as not print, and for now also the clusters larger than a speck that are merely misplaced
        /// (``outerEdge``, ``notHeaderOrFooter``). Drawn, these brought download stamps back onto the page (a
        /// vertical stamp down the margin, slivers of a stamp at the foot); the print among them (a marginal
        /// number, a side note) is decided by the rules for findings A1 to A3. What is left to draw is the speck
        /// (a full stop, a quotation mark, the dot of an i) and the ``loneGlyph``.
        public var erasedInsideBox: Bool {
            identifiesNonPrint || self == .outerEdge || self == .notHeaderOrFooter
        }

        /// A reason this version does not know (a manifest written by a later one) reads as ``unspecified``.
        public init(from decoder: any Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = RejectionReason(rawValue: raw) ?? .unspecified
        }
    }

    /// A cluster left out of the content box, with the reason.
    public struct RejectedCluster: Sendable, Equatable, Codable {
        /// Bounding box of the cluster's ink in page coordinates.
        public let box: Rect2I
        /// The rule that left it out.
        public let reason: RejectionReason
        /// For a marginal candidate (a cluster beside the text block, level with its rows, left out as a smudge, an
        /// edge texture, a misplaced cluster or a speck of at least 0.03 in), the cluster itself, so the book-level
        /// marginalia model can judge it and put it back without the bitmap. `nil` for every other rejected cluster
        /// and in results written before it was recorded.
        public let cluster: Cluster?
        /// For a marginal candidate, whether it passed the positional tests of the page rule: not wholly inside
        /// the strip at the cut, not touching the bitmap border, not in the column of a run down the margin.
        /// `nil` when ``cluster`` is.
        public let passesPositionalTests: Bool?

        public init(box: Rect2I, reason: RejectionReason, cluster: Cluster? = nil, passesPositionalTests: Bool? = nil) {
            self.box = box
            self.reason = reason
            self.cluster = cluster
            self.passesPositionalTests = passesPositionalTests
        }
    }

    /// Result of Pass 1 or Pass 2 content box detection on a single page.
    public struct DetectionResult: Sendable, Equatable, Codable {
        /// Total content bounding box enclosing body text, running headers, footers, and page numbers (`nil` if blank).
        public let contentBox: Rect2I?
        /// Bounding box of the primary body text cluster(s), excluding isolated small header/footer clusters (`nil` if blank).
        public let mainBodyBox: Rect2I?
        /// Retained content clusters (each with exact foreground bounds and pixel count).
        public let retainedClusters: [Cluster]
        /// Every cluster left out of the content box, with the rule that left it out.
        public let rejectedClusters: [RejectedCluster]
        /// Bounding boxes of ``rejectedClusters``, in the same order (for diagnostic overlays).
        public var rejectedBoxes: [Rect2I] { rejectedClusters.map(\.box) }
        /// Marks at a line end that lie outside the content box (hanging punctuation, a stop after a footnote
        /// figure): they are drawn where they stand and do not set the box. In no other list.
        public let hangingMarks: [Rect2I]
        /// Pieces of glyph size (0.04 to 0.3 in tall) that were joined to a crease in the strip at the cut, were
        /// freed when only the crease's spine was erased, and lie inside a retained cluster: letters that touched
        /// the crease or its shadow and fused with their line. The part of a letter that lay under the spine is
        /// lost, so the page review warns when there are several (loss kind `crease`). Freed pieces that join no
        /// retained cluster (slivers of a shadow flank) are judged like any cluster of the strip and not listed.
        public let creaseJoinedPieces: [Rect2I]
        /// The text block of the page: its columns are the commonest left and right ends of the wide retained lines
        /// (the outermost column on each side), its rows the body's (``mainBodyBox``). The body box when the page
        /// has fewer than three wide lines. `nil` for a blank page and in results written before it was recorded.
        public let textBlockBox: Rect2I?
        /// Boxes of the retained clusters that stand wholly beside the text block's columns, level with its rows:
        /// side notes, marginal numbers and references, contents labels and page numbers. A printed rule beside the
        /// block is among them, and so is what a rule ties back to the body there (a blot or a smudge too: junk is
        /// kept rather than print lost). A cluster retained only because it lies under the rectangle of a rule's
        /// chain is not. Empty when there are none and in results written before it was recorded.
        public let marginaliaBoxes: [Rect2I]
        /// The column profile of the body's rows, for the text blocks settled over the book
        /// (``ContentBoxDetector/settleTextBlocks(_:dpi:)``). `nil` for a blank page, on a camera page, and in results
        /// written before it was recorded; later steps need not carry it on.
        public let columnProfile: ColumnProfile?
        /// Detection confidence in `[0, 1]`.
        public let confidence: Double

        public init(
            contentBox: Rect2I?,
            mainBodyBox: Rect2I?,
            retainedClusters: [Cluster],
            rejectedClusters: [RejectedCluster],
            hangingMarks: [Rect2I] = [],
            creaseJoinedPieces: [Rect2I] = [],
            textBlockBox: Rect2I? = nil,
            marginaliaBoxes: [Rect2I] = [],
            columnProfile: ColumnProfile? = nil,
            confidence: Double
        ) {
            self.contentBox = contentBox
            self.mainBodyBox = mainBodyBox
            self.retainedClusters = retainedClusters
            self.rejectedClusters = rejectedClusters
            self.hangingMarks = hangingMarks
            self.creaseJoinedPieces = creaseJoinedPieces
            self.textBlockBox = textBlockBox
            self.marginaliaBoxes = marginaliaBoxes
            self.columnProfile = columnProfile
            self.confidence = min(max(0.0, confidence), 1.0)
        }

        /// A result whose rejected boxes carry no reason (``RejectionReason/unspecified``).
        public init(
            contentBox: Rect2I?,
            mainBodyBox: Rect2I?,
            retainedClusters: [Cluster],
            rejectedBoxes: [Rect2I],
            confidence: Double
        ) {
            self.init(
                contentBox: contentBox,
                mainBodyBox: mainBodyBox,
                retainedClusters: retainedClusters,
                rejectedClusters: rejectedBoxes.map { RejectedCluster(box: $0, reason: .unspecified) },
                confidence: confidence
            )
        }

        private enum CodingKeys: String, CodingKey {
            case contentBox, mainBodyBox, retainedClusters, rejectedBoxes, rejectedClusters, hangingMarks, creaseJoinedPieces
            case textBlockBox, marginaliaBoxes, columnProfile, confidence
        }

        /// Reads results written before reasons existed: their `rejectedBoxes` become clusters without a reason.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let boxes = try container.decodeIfPresent([Rect2I].self, forKey: .rejectedBoxes) ?? []
            self.init(
                contentBox: try container.decodeIfPresent(Rect2I.self, forKey: .contentBox),
                mainBodyBox: try container.decodeIfPresent(Rect2I.self, forKey: .mainBodyBox),
                retainedClusters: try container.decode([Cluster].self, forKey: .retainedClusters),
                rejectedClusters: try container.decodeIfPresent([RejectedCluster].self, forKey: .rejectedClusters)
                    ?? boxes.map { RejectedCluster(box: $0, reason: .unspecified) },
                hangingMarks: try container.decodeIfPresent([Rect2I].self, forKey: .hangingMarks) ?? [],
                creaseJoinedPieces: try container.decodeIfPresent([Rect2I].self, forKey: .creaseJoinedPieces) ?? [],
                textBlockBox: try container.decodeIfPresent(Rect2I.self, forKey: .textBlockBox),
                marginaliaBoxes: try container.decodeIfPresent([Rect2I].self, forKey: .marginaliaBoxes) ?? [],
                columnProfile: try container.decodeIfPresent(ColumnProfile.self, forKey: .columnProfile),
                confidence: try container.decode(Double.self, forKey: .confidence)
            )
        }

        /// Writes `rejectedBoxes` beside `rejectedClusters`, for readers that know only the boxes.
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(contentBox, forKey: .contentBox)
            try container.encodeIfPresent(mainBodyBox, forKey: .mainBodyBox)
            try container.encode(retainedClusters, forKey: .retainedClusters)
            try container.encode(rejectedBoxes, forKey: .rejectedBoxes)
            try container.encode(rejectedClusters, forKey: .rejectedClusters)
            if !hangingMarks.isEmpty { try container.encode(hangingMarks, forKey: .hangingMarks) }
            if !creaseJoinedPieces.isEmpty { try container.encode(creaseJoinedPieces, forKey: .creaseJoinedPieces) }
            try container.encodeIfPresent(textBlockBox, forKey: .textBlockBox)
            if !marginaliaBoxes.isEmpty { try container.encode(marginaliaBoxes, forKey: .marginaliaBoxes) }
            try container.encodeIfPresent(columnProfile, forKey: .columnProfile)
            try container.encode(confidence, forKey: .confidence)
        }

        /// The content box without the marginal print: the union of the retained clusters that are not in
        /// ``marginaliaBoxes`` (``contentBox`` when there is no marginal print, or nothing else). Statistics of the
        /// book's text width (the camera text-block scale, the width prior and trim of pass 2, the consensus sizes)
        /// measure this box, so side notes do not widen the book's text block.
        public var contentBoxWithoutMarginalia: Rect2I? {
            guard !marginaliaBoxes.isEmpty else { return contentBox }
            let marginal = Set(marginaliaBoxes)
            let body = retainedClusters.filter { !marginal.contains($0.exactBounds) }
            guard let first = body.first else { return contentBox }
            return body.dropFirst().reduce(first.exactBounds) { $0.union($1.exactBounds) }
        }

        /// Whether every retained cluster is shorter than `maxHeightInches`: paper fibres, dust and specks, but
        /// not a line of type, a page number or a drawing.
        /// - Parameters:
        ///   - dpi: Resolution of the bitmap the clusters were measured on.
        ///   - maxHeightInches: Tallest cluster still taken for a speck (default 0.1 in; on the sample books
        ///     specks reach 0.09 in and the smallest real content 0.11 in).
        /// - Returns: `true` also when nothing was retained.
        public func holdsOnlySpecks(dpi: Int, maxHeightInches: Double = 0.1) -> Bool {
            let limit = maxHeightInches * Double(dpi)
            return retainedClusters.allSatisfy { Double($0.exactBounds.height) < limit }
        }

        /// The same detection with `tints` as further print: each is a retained cluster, and the content box holds it.
        /// The page is measured without them, for a large black shape would change what is kept beside it.
        public func adding(tints: [Cluster]) -> DetectionResult {
            guard let first = tints.first?.exactBounds else { return self }
            let all = tints.dropFirst().reduce(first) { $0.union($1.exactBounds) }
            return DetectionResult(
                contentBox: contentBox?.union(all) ?? all,
                mainBodyBox: mainBodyBox ?? all,
                retainedClusters: retainedClusters + tints,
                rejectedClusters: rejectedClusters,
                hangingMarks: hangingMarks,
                creaseJoinedPieces: creaseJoinedPieces,
                textBlockBox: textBlockBox,
                marginaliaBoxes: marginaliaBoxes,
                confidence: confidence
            )
        }

        /// The same detection with nothing retained: the page is laid out as a blank page. The clusters it held
        /// are kept among the rejected boxes for the diagnostic overlays.
        public var blanked: DetectionResult {
            DetectionResult(
                contentBox: nil,
                mainBodyBox: nil,
                retainedClusters: [],
                rejectedClusters: rejectedClusters
                    + retainedClusters.map { RejectedCluster(box: $0.exactBounds, reason: .blankPage) },
                confidence: 1.0
            )
        }
    }

    public let configuration: Configuration

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// Pass 1: Detects the page's content bounding box and separates true text/headers/page numbers
    /// from marginal noise.
    /// - Parameters:
    ///   - bitmap: Source 1-bit monochrome bitmap.
    ///   - dpi: Scan resolution in DPI (default: `600`).
    ///   - splitSide: Sliced page side (`.single`, `.leftVerso`, or `.rightRecto`). When `.leftVerso`
    ///     or `.rightRecto`, creases in the strip along the cut are erased before closing, and clusters wholly
    ///     inside the strip do not set the box.
    public func detect(
        in bitmap: borrowing BinaryBitmap,
        dpi: Int = 600,
        splitSide: PageSide = .single
    ) -> DetectionResult {
        // A crease whose spine alone was erased must have freed print: a piece that fused with a retained cluster.
        // Where it freed only slivers of its shadow, the page is detected again with that crease erased whole, as
        // before, so its crumbs are neither drawn nor judged.
        var spines: [SpineUse] = []
        let first = detect(in: bitmap, dpi: dpi, splitSide: splitSide, spineFor: { _ in true }, spines: &spines)
        // Joined by membership: the cluster that holds a piece's pixels is retained (not a cluster whose box only
        // covers it, as a paragraph's box covers a sliver of shadow beside it).
        let retainedBounds = Set(first.retainedClusters.map(\.exactBounds))
        let joined = Set(spines.filter { use in
            use.keptPieceClusters.contains { $0.map(retainedBounds.contains) ?? false }
        }.map(\.component))
        guard joined.count < spines.count else { return first }
        var again: [SpineUse] = []
        return detect(in: bitmap, dpi: dpi, splitSide: splitSide, spineFor: { joined.contains($0) }, spines: &again)
    }

    /// A crease component of the strip whose spine alone was erased, and the pieces it left on the page that are
    /// 0.04 in tall or larger than a speck (page coordinates).
    struct SpineUse {
        var component: Rect2I
        var keptPieces: [Rect2I]
        /// A pixel of each kept piece (page coordinates).
        var keptPieceSeeds: [Point2I]
        /// The exact bounds of the cluster that holds each kept piece (`nil` until clustered, or when none does).
        var keptPieceClusters: [Rect2I?] = []
    }

    /// Pass 1 with the spine rule applied only to the crease components (by their box) that `spineFor` accepts;
    /// the others are erased whole. Each component whose spine alone was erased is added to `spines`.
    private func detect(
        in bitmap: borrowing BinaryBitmap,
        dpi: Int,
        splitSide: PageSide,
        spineFor: (Rect2I) -> Bool,
        spines: inout [SpineUse]
    ) -> DetectionResult {
        let width = bitmap.width
        let height = bitmap.height
        guard width > 4 && height > 4 else {
            return DetectionResult(
                contentBox: nil,
                mainBodyBox: nil,
                retainedClusters: [],
                rejectedBoxes: [],
                confidence: 1.0
            )
        }

        let scale = Double(max(72, dpi)) / 600.0
        let areaScale = scale * scale

        let initialCleaned: BinaryBitmap
        if configuration.cleanBordersFirst {
            let cleaner = BorderAndSpeckleCleaner()
            initialCleaned = cleaner.clean(bitmap)
        } else {
            initialCleaned = copy bitmap
        }

        // The strip at the cut of a split page (.leftVerso inner right margin, .rightRecto inner left margin):
        // what is identified there as a crease or a shadow is erased before closing (`closeBrick`); everything
        // else stays, so a line end that reaches into the strip fuses with its line and sets the box.
        let splitExclusionWidth: Int
        if splitSide == .single || configuration.splitEdgeExclusionFraction <= 0.0 {
            splitExclusionWidth = 0
        } else {
            splitExclusionWidth = min(
                width / 4,
                max(1, Int((Double(width) * configuration.splitEdgeExclusionFraction).rounded()))
            )
        }

        var cleaned = initialCleaned
        var splitEdgeRejected: [RejectedCluster] = []
        // Pieces of glyph size freed from a crease whose spine alone was erased.
        var creaseJoined: [Rect2I] = []
        var creaseJoinedSeeds: [Point2I] = []
        // Indices in `spines` of the uses this pass added.
        var spineUsesHere: [Int] = []
        // Whether a box lies wholly inside the strip at the cut.
        let inSplitStrip: (Rect2I) -> Bool = { box in
            switch splitSide {
            case .rightRecto: splitExclusionWidth > 0 && box.maxX <= splitExclusionWidth
            case .leftVerso: splitExclusionWidth > 0 && box.minX >= width - splitExclusionWidth
            case .single: false
            }
        }

        if splitExclusionWidth > 0 {
            let stripRect: Rect2I
            switch splitSide {
            case .rightRecto:
                stripRect = Rect2I(minX: 0, minY: 0, maxX: splitExclusionWidth, maxY: height)
            case .leftVerso:
                stripRect = Rect2I(minX: width - splitExclusionWidth, minY: 0, maxX: width, maxY: height)
            case .single:
                stripRect = Rect2I(minX: 0, minY: 0, maxX: 0, maxY: 0)
            }

            let stripCrop = cleaned.cropped(to: stripRect)
            if !stripCrop.isEmpty {
                // A component of the strip taller than 0.3 in is a crease, a shadow band or a rule, never a glyph:
                // it is erased by its own pixels. Up to v1.1.0 the whole strip was blanked, which cut straight the
                // line ends that reach into it (finding C1).
                let minCreaseHeight = max(8, Int((180.0 * scale).rounded()))
                for piece in ConnectedComponentAnalyzer.extractComponentsWithMasks(from: stripCrop, connectivity: .eight)
                where piece.component.boundingBox.height > minCreaseHeight {
                    let box = piece.component.boundingBox.offsetBy(dx: stripRect.minX, dy: stripRect.minY)
                    // Letters that touch the crease or its shadow are part of its component. Where they are, only
                    // the crease's spine is erased and the letters stay (session 3, open point 1).
                    let cut = Self.creaseCut(of: piece.mask, scale: scale, minCreaseHeight: minCreaseHeight)
                    if case .notACrease = cut { continue }
                    if spineFor(box), case .spine(let spine) = cut {
                        spines.append(SpineUse(
                            component: box,
                            keptPieces: spine.keptPieces.map { $0.offsetBy(dx: box.minX, dy: box.minY) },
                            keptPieceSeeds: spine.keptSeeds.map { Point2I(x: $0.x + box.minX, y: $0.y + box.minY) }
                        ))
                        spineUsesHere.append(spines.count - 1)
                        for y in 0..<box.height {
                            for x in 0..<box.width where spine.erased[x, y] { cleaned[box.minX + x, box.minY + y] = false }
                        }
                        splitEdgeRejected += spine.boxes.map {
                            RejectedCluster(box: $0.offsetBy(dx: box.minX, dy: box.minY), reason: .creaseSliver)
                        }
                        creaseJoined += spine.freedGlyphs.map { $0.offsetBy(dx: box.minX, dy: box.minY) }
                        creaseJoinedSeeds += spine.freedSeeds.map { Point2I(x: $0.x + box.minX, y: $0.y + box.minY) }
                        continue
                    }
                    for y in 0..<box.height {
                        for x in 0..<box.width where piece.mask[x, y] { cleaned[box.minX + x, box.minY + y] = false }
                    }
                    splitEdgeRejected.append(RejectedCluster(box: box, reason: .creaseSliver))
                }

                // Also erase any residual tall vertical crease sliver hugging the strip's boundary or inside it
                // (e.g. when a thick or slightly tilted spine crease extended past splitExclusionWidth).
                let maxSliverWidth = max(24, splitExclusionWidth)
                let minSliverHeight = max(48, height / 15)
                var sliverBoxes: [Rect2I] = []
                cleaned = ConnectedComponentAnalyzer.filterComponents(in: cleaned, connectivity: .eight) { comp in
                    let bbox = comp.boundingBox
                    let hugsCutBoundary: Bool
                    switch splitSide {
                    case .rightRecto:
                        hugsCutBoundary = bbox.minX <= splitExclusionWidth + 2
                    case .leftVerso:
                        hugsCutBoundary = bbox.maxX >= width - splitExclusionWidth - 2
                    case .single:
                        hugsCutBoundary = false
                    }
                    let isVerticalCreaseSliver = hugsCutBoundary
                        && bbox.width <= maxSliverWidth
                        && bbox.height >= minSliverHeight
                        && bbox.height > bbox.width * 3
                    if isVerticalCreaseSliver {
                        sliverBoxes.append(bbox)
                        return false
                    }
                    return true
                }
                splitEdgeRejected.append(contentsOf: sliverBoxes.map { RejectedCluster(box: $0, reason: .creaseSliver) })
            }
        }

        // Strict margins: drop line art (the paper's own rim, outline curves of the page stack) before clustering,
        // so it cannot fuse with the text: a component spanning at least 0.4 in, under 8 % of its box inked and
        // thin (ink per spanned pixel under 32 at 600 DPI). Blurry text can join into a large sparse web through a
        // gutter shadow, but a web holding real text is far thicker than a stroke.
        var lineArt: [Rect2I] = []
        if configuration.strictMargins {
            let minSpan = max(16, Int((256.0 * scale).rounded()))
            let maxThickness = max(4.0, 32.0 * scale)
            cleaned = ConnectedComponentAnalyzer.filterComponents(in: cleaned, connectivity: .eight) { comp in
                let b = comp.boundingBox
                let span = max(b.width, b.height)
                let isLineArt = span >= minSpan && comp.pixelCount * 100 < b.width * b.height * 8
                    && Double(comp.pixelCount) <= Double(span) * maxThickness
                if isLineArt { lineArt.append(b) }
                return !isLineArt
            }
        }

        // Page-edge stack: the edges of the following leaves, seen past the page's outer edge, are a band of thin
        // vertical lines that can carry as much ink as the text and fuse with it when closed, so the isolation
        // check of step 4 cannot remove them. The band (see `edgeStackBands`) is erased before clustering; on a
        // page that shows nothing else the page is then blank.
        let edgeStackBoxes = Self.edgeStackBands(in: cleaned, splitSide: splitSide, scale: scale)
        for band in edgeStackBoxes {
            for y in 0..<height {
                for x in band.minX..<band.maxX { cleaned[x, y] = false }
            }
        }
        splitEdgeRejected.append(contentsOf: edgeStackBoxes.map { RejectedCluster(box: $0, reason: .edgeStack) })

        // Printed rules (a column rule, the rules of a table, the sides of a frame): a long thin vertical stroke
        // chains every line that comes within the closing brick of it into one cluster, side notes with them, so the
        // text block can start at the notes (the control cajetan-ii-ii-64-7). Rules are erased for the clustering
        // only, and each comes back as a cluster of its own (`ruleClusters`), judged like any other, so it is still
        // drawn. Everything else uses `cleaned`, rules and all.
        // Before the rules, the strokes along the border of the scan (`scanEdgeStrokes`: the edge of the glass, the
        // platen or the camera slice) are cut the same way, up to their inner edge plus 0.01 in. Line ends that touch
        // such a stroke fused it with the text, and the content box reached the scan's corner (gury.1866 p13,
        // belmans.1979). Each comes back as a cluster of its own (a tall thin border line, or a stroke in the outer
        // edge strip), not as a rule: nothing it touched is tied back to the body through it.
        var clusterSource = copy cleaned
        var edgeStrokeClusters: [Cluster] = []
        for stroke in Self.scanEdgeStrokes(in: cleaned, scale: scale) {
            let box = stroke.component.boundingBox
            for y in 0..<box.height {
                for x in 0..<box.width where stroke.mask[x, y] { clusterSource[box.minX + x, box.minY + y] = false }
            }
            edgeStrokeClusters.append(Cluster(
                exactBounds: box, foregroundPixels: stroke.component.pixelCount,
                largestComponentPixels: stroke.component.pixelCount, pieceCount: 1,
                pieceHeight: box.height, pieceWidth: box.width
            ))
        }
        let rules = Self.verticalRules(in: clusterSource, scale: scale)
        var ruleClusters: [Cluster] = []
        for rule in rules {
            let box = rule.component.boundingBox
            for y in 0..<box.height {
                for x in 0..<box.width where rule.mask[x, y] { clusterSource[box.minX + x, box.minY + y] = false }
            }
            ruleClusters.append(Cluster(
                exactBounds: box, foregroundPixels: rule.component.pixelCount,
                largestComponentPixels: rule.component.pixelCount, pieceCount: 1,
                pieceHeight: box.height, pieceWidth: box.width
            ))
        }

        // Extract fine connected components from the cleaned bitmap so we can compute exact bounds
        // and exact foreground pixel counts inside each morphologically fused cluster.
        let fineComponents = ConnectedComponentAnalyzer.extractComponents(from: clusterSource, connectivity: .eight)
        guard !fineComponents.isEmpty || !ruleClusters.isEmpty || !edgeStrokeClusters.isEmpty else {
            return DetectionResult(
                contentBox: nil,
                mainBodyBox: nil,
                retainedClusters: [],
                rejectedClusters: splitEdgeRejected,
                confidence: 1.0
            )
        }

        let brickW = max(5, Int((Double(configuration.closingBrickWidthAt600DPI) * scale).rounded()))
        let brickH = max(3, Int((Double(configuration.closingBrickHeightAt600DPI) * scale).rounded()))
        let closed = BinaryMorphology.closeBrick(clusterSource, width: brickW, height: brickH)
        let coarseComponents = ConnectedComponentAnalyzer.extractComponents(from: closed, connectivity: .eight)

        // Each fine component belongs to the coarse component it is connected to: the one that holds its seed
        // pixel. Closing is extensive, so every black pixel of `clusterSource` (where the fine components lie) is
        // black in `closed` and lies in exactly one coarse component. The pixels of the erased rules are in no coarse
        // component: they are the rule clusters. A bounding box is no evidence of belonging: the box of an L-shaped
        // rim at a paper corner covers the folio and the line ends beside it (finding A4).
        var clusterBounds = [Rect2I?](repeating: nil, count: coarseComponents.count)
        var clusterPixels = [Int](repeating: 0, count: coarseComponents.count)
        var clusterLargest = [Int](repeating: 0, count: coarseComponents.count)
        var clusterPieces = [[Piece]](repeating: [], count: coarseComponents.count)
        var coarseMasks: [Int: BinaryBitmap] = [:]

        for fine in fineComponents {
            if let idx = Self.coarseIndex(holding: fine, in: coarseComponents, closed: closed, masks: &coarseMasks) {
                clusterBounds[idx] = clusterBounds[idx]?.union(fine.boundingBox) ?? fine.boundingBox
                clusterPixels[idx] += fine.pixelCount
                clusterLargest[idx] = max(clusterLargest[idx], fine.pixelCount)
                clusterPieces[idx].append(Piece(height: fine.boundingBox.height, width: fine.boundingBox.width, ink: fine.pixelCount))
            }
        }

        // A piece counts when it holds at least 20 px at 600 dpi; smaller ones are dither crumbs.
        let minPieceInk = max(1, Int((20.0 * scale * scale).rounded()))
        var allClusters: [Cluster] = []
        allClusters.reserveCapacity(coarseComponents.count)
        for idx in 0..<coarseComponents.count {
            if let exact = clusterBounds[idx], clusterPixels[idx] > 0 {
                let pieces = clusterPieces[idx]
                allClusters.append(Cluster(
                    exactBounds: exact,
                    foregroundPixels: clusterPixels[idx],
                    largestComponentPixels: clusterLargest[idx],
                    pieceCount: pieces.filter { $0.ink >= minPieceInk }.count,
                    pieceHeight: Self.inkWeightedMedian(pieces.map { ($0.height, $0.ink) }),
                    pieceWidth: Self.inkWeightedMedian(pieces.map { ($0.width, $0.ink) })
                ))
            }
        }
        allClusters += ruleClusters + edgeStrokeClusters

        // The cluster that holds a piece freed from a crease: the coarse component whose mask holds its seed pixel.
        // A kept piece that is itself part of a printed rule lies on erased pixels, in no mask: its probe falls back
        // to the boxes (``coarseIndex(holding:in:closed:masks:)``) and may call it joined, which keeps only the
        // crease's spine erased. The cost is crease junk drawn, not print lost.
        func clusterHolding(_ seed: Point2I) -> Rect2I? {
            let probe = ConnectedComponent(id: -1, boundingBox: Rect2I(x: seed.x, y: seed.y, width: 1, height: 1), pixelCount: 1, seedPoint: seed)
            return Self.coarseIndex(holding: probe, in: coarseComponents, closed: closed, masks: &coarseMasks).flatMap { clusterBounds[$0] }
        }
        for i in spineUsesHere { spines[i].keptPieceClusters = spines[i].keptPieceSeeds.map(clusterHolding) }
        let creaseJoinedClusters = creaseJoinedSeeds.map(clusterHolding)

        guard !allClusters.isEmpty else {
            return DetectionResult(
                contentBox: nil,
                mainBodyBox: nil,
                retainedClusters: [],
                rejectedClusters: splitEdgeRejected,
                confidence: 1.0
            )
        }

        let minClusterPx = max(4, Int((Double(configuration.minClusterForegroundPixelsAt600DPI) * areaScale).rounded()))
        // A speck (dust, a stray dot) is smaller than any glyph: its longer side is under 0.06 in. Specks never
        // set the content box; a lone dot of a line merges with its line when the clusters are closed.
        let minSpeckSpan = max(4, Int((36.0 * scale).rounded()))
        // A cluster no larger than this is a glyph or two (a folio, a one-letter word), not a stamp or a texture.
        let maxGlyphSpan = max(minSpeckSpan, Int((90.0 * scale).rounded()))
        let edgeMarginX = Int((Double(width) * configuration.outerEdgeMarginFraction).rounded())
        let edgeMarginY = Int((Double(height) * configuration.outerEdgeMarginFraction).rounded())
        let leftEdgeMarginX = (splitSide == .rightRecto) ? max(edgeMarginX, splitExclusionWidth) : edgeMarginX
        let rightEdgeMarginX = (splitSide == .leftVerso) ? max(edgeMarginX, splitExclusionWidth) : edgeMarginX
        let interiorRect = Rect2I(
            minX: leftEdgeMarginX,
            minY: edgeMarginY,
            maxX: max(leftEdgeMarginX + 1, width - rightEdgeMarginX),
            maxY: max(edgeMarginY + 1, height - edgeMarginY)
        )

        // Step 1: Identify candidate body/line clusters vs. obvious peripheral garbage.
        // A cluster is a strong body candidate if:
        // - It has >= minClusterPx foreground pixels,
        // - It is not a thin vertical border line along the left/right edges,
        // - Its bounding box intersects the safe interior region.
        var bodyCandidates: [Cluster] = []
        var peripheralOrSmall: [Cluster] = []
        var borderLines: [Cluster] = []

        for cluster in allClusters {
            let box = cluster.exactBounds
            let isInInterior = interiorRect.intersection(box) != nil
            let touchesOuterX = box.minX <= leftEdgeMarginX / 2 || box.maxX >= width - (rightEdgeMarginX / 2)
            let isTallThinBorderLine = touchesOuterX && box.height > box.width * 6 && box.width < max(12, width / 40)

            // Also check if a cluster sits entirely in the extreme outer margin strip
            let centerX = box.minX + box.width / 2
            let centerY = box.minY + box.height / 2
            let centerInInterior = interiorRect.contains(x: centerX, y: centerY)

            if !isTallThinBorderLine && isInInterior && centerInInterior && cluster.foregroundPixels >= minClusterPx
                && max(box.width, box.height) >= minSpeckSpan {
                bodyCandidates.append(cluster)
            } else {
                peripheralOrSmall.append(cluster)
                if isTallThinBorderLine { borderLines.append(cluster) }
            }
        }

        // If the page only has small text (e.g. a brief epigraph or ornament), promote interior clusters.
        if bodyCandidates.isEmpty {
            for cluster in allClusters {
                if interiorRect.intersection(cluster.exactBounds) != nil && cluster.foregroundPixels >= max(3, minClusterPx / 3) {
                    bodyCandidates.append(cluster)
                }
            }
        }

        guard !bodyCandidates.isEmpty else {
            return DetectionResult(
                contentBox: nil,
                mainBodyBox: nil,
                retainedClusters: [],
                rejectedClusters: splitEdgeRejected + allClusters.map { cluster in
                    let box = cluster.exactBounds
                    let reason: RejectionReason = max(box.width, box.height) < minSpeckSpan ? .speck
                        : (inSplitStrip(box) ? .gutterStrip : .outerEdge)
                    return RejectedCluster(box: box, reason: reason)
                },
                confidence: 0.9
            )
        }

        // Step 2: Among bodyCandidates, reject isolated horizontal margin smudges that are separated
        // from the main text mass by a wide blank gap and carry < 3% of the total foreground mass.
        let totalCandidateMass = bodyCandidates.reduce(0) { $0 + $1.foregroundPixels }
        let peakClusterMass = bodyCandidates.map(\.foregroundPixels).max() ?? 1

        // Find the core cluster(s) that carry substantial mass (>= 10% of peak cluster mass or wide text line)
        let strict = configuration.strictMargins
        var coreClusters = bodyCandidates.filter { cluster in
            cluster.foregroundPixels * 10 >= peakClusterMass || (!strict && cluster.exactBounds.width >= width / 5)
        }
        // Strict margins: the core is the text block, found by fusing lines with a brick four times as tall, and
        // grown by the head and foot paragraphs of type above and below it (`textBlock`). Clusters break apart once
        // rules and rims are gone, and a mug rim can then rival a paragraph.
        func mostlyInside(_ cluster: Cluster, _ block: Rect2I) -> Bool {
            let box = cluster.exactBounds
            let inside = box.intersection(block).map { $0.width * $0.height } ?? 0
            return inside * 2 >= box.width * box.height
        }
        // The text block before the join (strict margins only), for the header test of a grown body.
        var unjoinedBlock: Rect2I? = nil
        if strict, let block = Self.textBlock(cleaned, fine: fineComponents, brickWidth: brickW, brickHeight: 4 * brickH, scale: scale) {
            let inBlock = bodyCandidates.filter { mostlyInside($0, block.body) }
            if !inBlock.isEmpty {
                coreClusters = inBlock
                if block.body != block.core { unjoinedBlock = block.core }
            }
        }

        var coreBox = (coreClusters.first ?? bodyCandidates[0]).exactBounds
        for c in coreClusters.dropFirst() {
            coreBox = coreBox.union(c.exactBounds)
        }

        let maxHorizGap = max(16, Int((Double(width) * 0.08).rounded()))
        let maxVertGap = max(24, Int((Double(height) * configuration.maxHeaderFooterGapFraction).rounded()))
        let horizTol = Int((Double(width) * configuration.headerFooterHorizontalToleranceFraction).rounded())

        var retainedBody: [Cluster] = []
        var rejected: [RejectedCluster] = splitEdgeRejected
        var marginCandidates = peripheralOrSmall

        for cluster in bodyCandidates {
            let box = cluster.exactBounds
            // Strict margins: a cluster that is neither core nor mostly inside the core block is judged as a
            // header, footer or page number below.
            if strict, !coreClusters.contains(cluster) {
                let inside = box.intersection(coreBox).map { $0.width * $0.height } ?? 0
                if inside * 2 < box.width * box.height {
                    marginCandidates.append(cluster)
                    continue
                }
            }
            // Horizontal distance from coreBox
            let hDist: Int
            if box.maxX < coreBox.minX {
                hDist = coreBox.minX - box.maxX
            } else if box.minX > coreBox.maxX {
                hDist = box.minX - coreBox.maxX
            } else {
                hDist = 0
            }

            // A small cluster far out in the left/right margin (outside the core text column) is a margin smudge
            let isSmallMarginOutlier = hDist > maxHorizGap
                && cluster.foregroundPixels * 25 < totalCandidateMass
                && box.width < width / 6

            if isSmallMarginOutlier {
                rejected.append(RejectedCluster(box: box, reason: .marginOutlier))
            } else {
                retainedBody.append(cluster)
            }
        }

        if retainedBody.isEmpty {
            retainedBody = bodyCandidates
            rejected = splitEdgeRejected
            marginCandidates = peripheralOrSmall
        }

        var mainBodyBox = retainedBody[0].exactBounds
        for c in retainedBody.dropFirst() {
            mainBodyBox = mainBodyBox.union(c.exactBounds)
        }

        // Step 3: Evaluate smaller/peripheral clusters to rescue running headers, footers, and page numbers
        // (which may consist of just 1-3 digits above or below the main body text, or centered horizontally).
        var retainedAll = retainedBody
        let pageCenterX = width / 2
        let centerBandHalfW = max(width / 6, mainBodyBox.width / 2)

        func strictGap(_ body: Rect2I) -> Int {
            max(2 * brickH, Int((Double(body.height) * configuration.strictMarginGapFraction).rounded()))
        }
        let strictVertGap = strictGap(mainBodyBox)
        let bodyBox = mainBodyBox
        // The header test of a camera page (strict margins) against a body and the columns of what is kept: whether
        // the cluster passes, and whether it is sparse line art. The page may sit anywhere in a camera slice, so
        // "centered" means under the body, not the slice.
        func headerTest(of cluster: Cluster, body: Rect2I, columns: Rect2I, maxGap: Int) -> (passes: Bool, lineArt: Bool) {
            let box = cluster.exactBounds
            let centerX = box.minX + box.width / 2
            let withinColumns = box.minX >= (columns.minX - horizTol) && box.maxX <= (columns.maxX + horizTol)
            let vDist = max(0, max(body.minY - box.maxY, box.minY - body.maxY))
            let area = max(1, box.width * box.height)
            let isLineArt = cluster.foregroundPixels * 100 < area * 8 && (box.width >= 4 * brickW || box.height >= 4 * brickH)
            let underBody = centerX >= body.minX && centerX <= body.maxX
            // Headers, footers and page numbers are horizontal type; a tall sliver is a crease or an edge.
            let passes = !isLineArt
                && box.height <= 2 * box.width
                && (withinColumns || underBody)
                && vDist <= maxGap
                && cluster.foregroundPixels >= max(4, minClusterPx / 4)
            return (passes, isLineArt)
        }
        // The body as it stood before the join of head and foot paragraphs (`nil` when nothing joined).
        let unjoinedBody: Rect2I? = unjoinedBlock.flatMap { block in
            retainedBody.filter { mostlyInside($0, block) }.map(\.exactBounds).reduce(nil) { $0?.union($1) ?? $1 }
        }
        // The header test against the body. A cluster that passes only because the body grew by the join must look
        // like type by itself: 4 % of a taller body reaches the bands of a cutting mat and the paper's edge.
        let strictHeaderTest: (Cluster) -> (passes: Bool, lineArt: Bool) = { cluster in
            let test = headerTest(of: cluster, body: bodyBox, columns: bodyBox, maxGap: strictVertGap)
            guard test.passes, let before = unjoinedBody,
                  !headerTest(of: cluster, body: before, columns: before, maxGap: strictGap(before)).passes else { return test }
            return (Self.looksLikeHeaderType(cluster, width: width, height: height, scale: scale), test.lineArt)
        }
        // Clusters rejected below as merely misplaced, for the header and folio rules that follow.
        let misplaced: Set<RejectionReason> = [.outerEdge, .loneGlyph, .notHeaderOrFooter, .deskResidue]
        var setAside: [(cluster: Cluster, reason: RejectionReason)] = []
        for cluster in marginCandidates {
            let box = cluster.exactBounds
            let isBorderLine = borderLines.contains(cluster)
            guard interiorRect.intersection(box) != nil, max(box.width, box.height) >= minSpeckSpan else {
                let span = max(box.width, box.height)
                // A cluster wholly inside the strip at the cut is not judged further: a speck by its size, else
                // `gutterStrip` (drawn where the box reaches over it).
                let reason: RejectionReason = inSplitStrip(box) ? (span < minSpeckSpan ? .speck : .gutterStrip)
                    : isBorderLine ? .borderLine
                    : (span < minSpeckSpan ? .speck : (!strict && span <= maxGlyphSpan ? .loneGlyph : .outerEdge))
                rejected.append(RejectedCluster(box: box, reason: reason))
                if misplaced.contains(reason) { setAside.append((cluster, reason)) }
                continue
            }

            let centerX = box.minX + box.width / 2
            let withinBodyColumns = box.minX >= (mainBodyBox.minX - horizTol) && box.maxX <= (mainBodyBox.maxX + horizTol)
            let nearPageCenterHorizontally = abs(centerX - pageCenterX) <= centerBandHalfW

            let vDist: Int
            if box.maxY < mainBodyBox.minY {
                vDist = mainBodyBox.minY - box.maxY
            } else if box.minY > mainBodyBox.maxY {
                vDist = box.minY - mainBodyBox.maxY
            } else {
                vDist = 0
            }

            let plausibleHeaderOrPageNumber: Bool
            var sparseLineArt = false
            if strict {
                let test = strictHeaderTest(cluster)
                sparseLineArt = test.lineArt
                plausibleHeaderOrPageNumber = test.passes
            } else {
                plausibleHeaderOrPageNumber = (withinBodyColumns || nearPageCenterHorizontally)
                    && vDist <= maxVertGap
                    && cluster.foregroundPixels >= max(4, minClusterPx / 4)
            }

            if plausibleHeaderOrPageNumber {
                retainedAll.append(cluster)
            } else {
                let reason: RejectionReason = isBorderLine ? .borderLine
                    : (sparseLineArt ? .lineArt : (strict ? .deskResidue
                        : (max(box.width, box.height) <= maxGlyphSpan ? .loneGlyph : .notHeaderOrFooter)))
                rejected.append(RejectedCluster(box: box, reason: reason))
                if misplaced.contains(reason) { setAside.append((cluster, reason)) }
            }
        }

        // Headers, folios and the rule of a header that step 3 set aside (finding A1). A book scanned tight at the
        // head has its running headers and folios in the outer edge strip, where they do not reach the interior; a
        // folio at the outer end of a header line can lie past the body's columns. Run until nothing changes, over
        // the clusters rejected above as merely misplaced. Never one that touches the border of the bitmap (within
        // 3 px) or lies wholly inside the strip at the cut.
        let minTextHeight = max(2, Int((24.0 * scale).rounded()))
        let maxTextHeight = max(minTextHeight, Int((180.0 * scale).rounded()))
        let hasTextHeight: (Rect2I) -> Bool = { box in
            box.height >= minTextHeight && box.height <= maxTextHeight && box.height <= 3 * box.width
        }
        let touchesBitmapBorder: (Rect2I) -> Bool = { box in
            box.minX <= 3 || box.minY <= 3 || box.maxX >= width - 3 || box.maxY >= height - 3
        }
        let outsideBodyRows: (Rect2I) -> Bool = { box in box.maxY <= mainBodyBox.minY || box.minY >= mainBodyBox.maxY }
        let maxEdgeStripGap = Int((210.0 * scale).rounded())
        let maxFootWidth = Int((450.0 * scale).rounded())
        let minRuleWidth = Int((300.0 * scale).rounded())
        let maxRuleGap = Int((72.0 * scale).rounded())
        var pendingEdge = setAside.filter { !touchesBitmapBorder($0.cluster.exactBounds) && !inSplitStrip($0.cluster.exactBounds) }
        var takenBack: [(cluster: Cluster, reason: RejectionReason)] = []
        var changed = true
        while changed && !pendingEdge.isEmpty {
            changed = false
            // Headers and footers kept so far: retained, not body, wholly above or below the body.
            let headerLines = retainedAll.filter { !retainedBody.contains($0) && outsideBodyRows($0.exactBounds) }
            let columns = retainedAll.dropFirst().reduce(retainedAll[0].exactBounds) { $0.union($1.exactBounds) }
            for (index, item) in pendingEdge.enumerated().reversed() {
                let cluster = item.cluster
                let box = cluster.exactBounds
                // A: a header, a folio or a catchword wholly in the top or bottom edge strip, close to the body. At
                // the foot at most 0.75 in wide: a wide line there is far more often a download stamp.
                let inTopStrip = box.maxY <= interiorRect.minY
                let inBottomStrip = box.minY >= interiorRect.maxY
                let vDist = max(0, max(mainBodyBox.minY - box.maxY, box.minY - mainBodyBox.maxY))
                let ruleA = interiorRect.intersection(box) == nil && (inTopStrip || inBottomStrip)
                    && hasTextHeight(box)
                    && box.minX >= mainBodyBox.minX - horizTol && box.maxX <= mainBodyBox.maxX + horizTol
                    && vDist <= maxEdgeStripGap
                    && cluster.foregroundPixels >= max(4, minClusterPx / 4)
                    && (!strict || strictHeaderTest(cluster).passes)
                    && (!inBottomStrip || box.width <= maxFootWidth)
                // B: on the line of a header or footer kept so far, inside the columns of what is kept. In the
                // bottom strip it too is at most 0.75 in wide: a download stamp level with a folio stays out.
                let ruleB = hasTextHeight(box) && outsideBodyRows(box)
                    && (!inBottomStrip || box.width <= maxFootWidth)
                    && headerLines.contains { line in
                        let l = line.exactBounds
                        let rows = min(l.maxY, box.maxY) - max(l.minY, box.minY)
                        return l.height <= maxTextHeight && 2 * rows >= min(l.height, box.height)
                    }
                    && box.minX >= columns.minX - horizTol && box.maxX <= columns.maxX + horizTol
                // C: the rule under or over a header or footer kept so far.
                let ruleC = box.height < minTextHeight && box.width >= minRuleWidth
                    && headerLines.contains { line in
                        let l = line.exactBounds
                        // The header is a line of type, not another rule: rules do not chain (leaf edges at the head).
                        return hasTextHeight(l) && max(l.minY - box.maxY, box.minY - l.maxY) <= maxRuleGap
                            && l.minX < box.maxX && box.minX < l.maxX
                    }
                if ruleA || ruleB || ruleC {
                    retainedAll.append(cluster)
                    takenBack.append(item)
                    pendingEdge.remove(at: index)
                    changed = true
                }
            }
        }
        for item in takenBack {
            if let index = rejected.firstIndex(where: { $0.box == item.cluster.exactBounds && $0.reason == item.reason }) {
                rejected.remove(at: index)
            }
        }

        // A column of section or page numbers beside the text can sit in the outer edge strip of a tightly cut
        // scan, where it was set aside above as border noise: take it back when it is one. Not in the strip at the
        // cut: the dots of a gutter shadow are glyph-sized and stacked.
        let marginRuns = allClusters.filter { Self.isTurnedWord($0, scale: scale) }
        let spareGlyphs = allClusters.filter { cluster in
            let box = cluster.exactBounds
            return !retainedAll.contains(cluster) && !inSplitStrip(box)
                && max(box.width, box.height) >= minSpeckSpan
                && cluster.foregroundPixels >= max(4, minClusterPx / 4)
                && box.minY >= mainBodyBox.minY - maxVertGap && box.maxY <= mainBodyBox.maxY + maxVertGap
        }
        let rescuedLeft = Self.marginalGlyphColumn(
            spareGlyphs.filter { $0.exactBounds.maxX <= mainBodyBox.minX }, besideX: mainBodyBox.minX, runs: marginRuns, scale: scale)
        let rescuedRight = Self.marginalGlyphColumn(
            spareGlyphs.filter { $0.exactBounds.minX >= mainBodyBox.maxX }, besideX: mainBodyBox.maxX, runs: marginRuns, scale: scale)
        let rescued = rescuedLeft.kept + rescuedRight.kept
        // The pieces of a run down the margin stay out; the reason says what they are.
        let edgePieces = Set((rescuedLeft.ofRuns + rescuedRight.ofRuns).map(\.exactBounds))
        if !edgePieces.isEmpty {
            rejected = rejected.map {
                edgePieces.contains($0.box) && Self.marginalCandidateReasons.contains($0.reason)
                    ? RejectedCluster(box: $0.box, reason: .marginRun) : $0
            }
        }
        if !rescued.isEmpty {
            let rescuedBoxes = Set(rescued.map { [$0.exactBounds.minX, $0.exactBounds.minY, $0.exactBounds.maxX, $0.exactBounds.maxY] })
            rejected.removeAll { rescuedBoxes.contains([$0.box.minX, $0.box.minY, $0.box.maxX, $0.box.maxY]) }
            retainedAll += rescued
        }

        var finalContentBox = retainedAll[0].exactBounds
        for c in retainedAll.dropFirst() {
            finalContentBox = finalContentBox.union(c.exactBounds)
        }

        // Step 4: Reject edge textures (page-edge stacks, gutter shadows) that sit behind an empty gap.
        if configuration.edgeNoiseIsolationGapFraction > 0,
           let area = finalContentBox.clamped(to: Rect2I(x: 0, y: 0, width: width, height: height)) {
            let counts = TextColumnAnalysis.columnInk(cleaned, area: area)
            if let extent = TextColumnAnalysis.mainTextExtent(
                counts: counts, areaHeight: area.height, gapFraction: configuration.edgeNoiseIsolationGapFraction
            ) {
                let keepRange = (area.minX + extent.lowerBound)..<(area.minX + extent.upperBound)
                var kept = retainedAll.filter { $0.exactBounds.maxX > keepRange.lowerBound && $0.exactBounds.minX < keepRange.upperBound }
                // A column of page numbers or section numbers (a table of contents, marginal numbering) carries
                // little ink behind a gap too, but it is a stack of separate glyph-sized clusters beside the text,
                // not a texture: keep it.
                let dropped = retainedAll.filter { !kept.contains($0) }
                let numbersLeft = Self.marginalGlyphColumn(
                    dropped.filter { $0.exactBounds.maxX <= keepRange.lowerBound }, besideX: keepRange.lowerBound, runs: marginRuns, scale: scale)
                let numbersRight = Self.marginalGlyphColumn(
                    dropped.filter { $0.exactBounds.minX >= keepRange.upperBound }, besideX: keepRange.upperBound, runs: marginRuns, scale: scale)
                kept += numbersLeft.kept + numbersRight.kept
                let runPieces = numbersLeft.ofRuns + numbersRight.ofRuns
                // A header or a folio behind the gap is not a texture: of text height, wholly above or below the kept
                // body rows, inside the kept clusters' columns (a folio at the head corner of a narrow block).
                let keptBodyRows = retainedBody.filter { kept.contains($0) }.map(\.exactBounds)
                if let firstRow = keptBodyRows.first, let firstKept = kept.first {
                    let rows = keptBodyRows.dropFirst().reduce(firstRow) { $0.union($1) }
                    let columns = kept.dropFirst().reduce(firstKept.exactBounds) { $0.union($1.exactBounds) }
                    let exempt = retainedAll.filter { cluster in
                        let box = cluster.exactBounds
                        return !kept.contains(cluster) && hasTextHeight(box) && !touchesBitmapBorder(box) && !inSplitStrip(box)
                            && (box.maxY <= rows.minY || box.minY >= rows.maxY)
                            && box.minX >= columns.minX - horizTol && box.maxX <= columns.maxX + horizTol
                    }
                    kept += exempt
                }
                if !kept.isEmpty && kept.count < retainedAll.count {
                    for cluster in retainedAll where !kept.contains(cluster) {
                        rejected.append(RejectedCluster(
                            box: cluster.exactBounds, reason: runPieces.contains(cluster) ? .marginRun : .isolatedColumn))
                    }
                    retainedAll = kept
                    finalContentBox = kept[0].exactBounds
                    for c in kept.dropFirst() { finalContentBox = finalContentBox.union(c.exactBounds) }
                    let keptBody = retainedBody.filter { kept.contains($0) }
                    if let first = keptBody.first {
                        mainBodyBox = keptBody.dropFirst().reduce(first.exactBounds) { $0.union($1.exactBounds) }
                    }
                }
            }
        }

        // Step 5: marginal print (findings A2, A3). Steps 2 to 4 judge a cluster beside the text by its distance and
        // its ink, which drops side notes, marginal references and numbers, contents labels and page numbers, and a
        // word that sticks out of a title. A rejected cluster beside the text block that looks like type and stands
        // level with a retained line, or in a column of such clusters, is taken back (see `keepMarginalPrint`).
        let marginal = Self.keepMarginalPrint(
            retained: retainedAll, rejected: rejected, clusters: allClusters, body: mainBodyBox,
            width: width, height: height, scale: scale, strict: strict, inSplitStrip: inSplitStrip
        )
        rejected = marginal.rejected
        if !marginal.kept.isEmpty {
            retainedAll += marginal.kept
            finalContentBox = marginal.kept.reduce(finalContentBox) { $0.union($1.exactBounds) }
        }

        // Strict margins: the header test once more, now that marginal print is kept. Step 3 measured the columns
        // on the body alone, so a folio or a header over a column of marginal dates failed it (torrell.2015 p1, p2).
        // Only clusters wholly above or below the body's rows, and only when they look like type by themselves:
        // beside the body's rows a photo holds slivers of the desk and the facing page.
        if strict && !marginal.kept.isEmpty {
            let columns = retainedAll.dropFirst().reduce(retainedAll[0].exactBounds) { $0.union($1.exactBounds) }
            var byBox: [Rect2I: Cluster] = [:]
            for cluster in allClusters where byBox[cluster.exactBounds] == nil { byBox[cluster.exactBounds] = cluster }
            var taken: [Cluster] = []
            for item in rejected where item.reason == .deskResidue && outsideBodyRows(item.box) {
                guard let cluster = byBox[item.box], !retainedAll.contains(cluster), !taken.contains(cluster),
                      headerTest(of: cluster, body: mainBodyBox, columns: columns, maxGap: strictVertGap).passes,
                      Self.looksLikeHeaderType(cluster, width: width, height: height, scale: scale) else { continue }
                taken.append(cluster)
            }
            if !taken.isEmpty {
                let boxes = Set(taken.map(\.exactBounds))
                rejected.removeAll { $0.reason == .deskResidue && boxes.contains($0.box) }
                retainedAll += taken
                finalContentBox = taken.reduce(finalContentBox) { $0.union($1.exactBounds) }
            }
        }

        // What a printed rule ties to the body stays in, as when the closing chained it (losing print is worse than
        // keeping a little junk): a rule within the closing brick of a retained cluster, and what lies within it of
        // such a rule (the cells of a table whose rules stand apart, a note beside a marginal rule), are retained.
        // Not what was rejected as a crease, leaf edges or line art: creases, leaf edges and the line art of strict
        // margins were erased before the closing and never tied; the sparse line art that the header test of strict
        // margins rejects was not erased before, but it is no print to tie (the loss guard still lists it when it
        // is print-sized).
        // And what lies wholly under the rectangle of such a chain stays drawn: the renderer does not erase a
        // rejected cluster under a retained cluster's rectangle, and the chain was one cluster before (a row number
        // of a table that the edge-noise step drops, under the rectangle of the table its rule held together, SLE.2
        // p2). Such a cluster is retained too, but not listed as marginal print: it was never judged to be print. A
        // cluster only partly under the rectangle stays rejected and is erased, where before its part under the
        // rectangle was drawn; the loss guard lists it when it is print-sized (erased inside the box, or left out).
        var coveredByChains: Set<Rect2I> = []
        if !ruleClusters.isEmpty {
            let erasedBefore: Set<RejectionReason> = [.creaseSliver, .edgeStack, .lineArt]
            var byBox: [Rect2I: Cluster] = [:]
            for cluster in allClusters where byBox[cluster.exactBounds] == nil { byBox[cluster.exactBounds] = cluster }
            let retainedBoxes = Set(retainedAll.map(\.exactBounds))
            var candidates: [Rect2I] = []
            var seen: Set<Rect2I> = []
            for item in rejected where !erasedBefore.contains(item.reason) && byBox[item.box] != nil
                && !retainedBoxes.contains(item.box) && !seen.contains(item.box) {
                candidates.append(item.box)
                seen.insert(item.box)
            }
            let chains = Self.ruleChains(
                retained: retainedAll.map(\.exactBounds), rules: Set(ruleClusters.map(\.exactBounds)),
                candidates: candidates, reachX: brickW, reachY: brickH
            )
            var taken = Set(chains.tied.map { candidates[$0] })
            for item in rejected where item.reason.erasedInsideBox && !erasedBefore.contains(item.reason)
                && seen.contains(item.box) && !taken.contains(item.box)
                && chains.rectangles.contains(where: { $0.intersection(item.box) == item.box }) {
                coveredByChains.insert(item.box)
                taken.insert(item.box)
            }
            if !taken.isEmpty {
                rejected.removeAll { taken.contains($0.box) && !erasedBefore.contains($0.reason) }
                for box in candidates where taken.contains(box) {
                    if let cluster = byBox[box] { retainedAll.append(cluster) }
                    finalContentBox = finalContentBox.union(box)
                }
            }
        }

        // Print cut off by a gap inside the final box. Step 4 drops a column group behind an empty gap for its little
        // ink. On a page of few lines the word gaps of the full lines can fall under the gap after a number at the
        // left (pellegrino.1988 p4, "xii" and "14."); the full lines keep the box wide, so the number would be erased
        // inside it. Such a cluster that is like type is kept. "Inside" allows 0.01 in: the numeral can stand a pixel
        // higher than the line beside it, and the box takes it in whole.
        let boxSlack = Int((6.0 * scale).rounded())
        var typeInside: [Cluster] = []
        for item in rejected where item.reason == .isolatedColumn && item.passesPositionalTests != false {
            let box = item.box
            guard box.minX >= finalContentBox.minX - boxSlack, box.maxX <= finalContentBox.maxX + boxSlack,
                  box.minY >= finalContentBox.minY - boxSlack, box.maxY <= finalContentBox.maxY + boxSlack,
                  let cluster = allClusters.first(where: { $0.exactBounds == box }),
                  Self.isGlyphLike(cluster, scale: scale) else { continue }
            typeInside.append(cluster)
        }
        if !typeInside.isEmpty {
            let boxes = Set(typeInside.map(\.exactBounds))
            rejected.removeAll { $0.reason == .isolatedColumn && boxes.contains($0.box) }
            retainedAll += typeInside
            finalContentBox = typeInside.reduce(finalContentBox) { $0.union($1.exactBounds) }
        }

        // A mark at a line end hangs with its line. A full stop after a raised footnote figure, a closing quotation
        // mark or a hanging hyphen can stand farther from the last letter than the closing brick reaches and is
        // then a speck by its size. Outside the box, level with a retained cluster and within 0.2 in of its side,
        // it is taken for that line's punctuation and is drawn where it stands, in the margin; it does not widen
        // the box, so dust beside the text cannot move the page. (Specks inside the box need no rule: they are
        // drawn.) The lines are retained clusters larger than a speck, so specks do not chain outwards.
        let minHangPixels = max(4, minClusterPx / 4)
        let lines = retainedAll.map(\.exactBounds)
        var hangingMarks: [Rect2I] = []
        for mark in allClusters where !retainedAll.contains(mark) {
            let box = mark.exactBounds
            guard max(box.width, box.height) < minSpeckSpan, mark.foregroundPixels >= minHangPixels,
                  finalContentBox.intersection(box) != box else { continue }
            // A speck that sticks out of the box under or over a line whose box it meets (a broken descender, dust
            // under the last line) hangs with it too: it is not part of the line's cluster, which counts only the
            // ink connected to it, so it no longer sets the box with it.
            let meetsLine = lines.contains { max($0.width, $0.height) >= minSpeckSpan && $0.intersection(box) != nil }
            if meetsLine || Self.hangs(box, from: lines, scale: scale) { hangingMarks.append(box) }
        }
        if !hangingMarks.isEmpty { rejected.removeAll { hangingMarks.contains($0.box) } }

        // Pieces freed from a crease count as print joined to it only where they fused with a retained cluster.
        let retainedBounds = Set(retainedAll.map(\.exactBounds))
        let joinedPrint = creaseJoined.indices.filter { creaseJoinedClusters[$0].map(retainedBounds.contains) ?? false }
            .map { creaseJoined[$0] }

        // Line art removed outside the content box is reported as rejected (rules removed inside it are not noise).
        for box in lineArt {
            let inside = box.intersection(finalContentBox).map { $0.width * $0.height } ?? 0
            if inside * 2 < box.width * box.height { rejected.append(RejectedCluster(box: box, reason: .lineArt)) }
        }

        let retainedMass = retainedAll.reduce(0) { $0 + $1.foregroundPixels }
        let rejectedMass = allClusters.reduce(0) { $0 + $1.foregroundPixels } - retainedMass
        let confidence: Double
        if retainedMass + rejectedMass > 0 {
            let ratio = Double(retainedMass) / Double(retainedMass + max(0, rejectedMass))
            // No floor: a page that lost most of its clustered ink says so.
            confidence = min(1.0, max(0.0, ratio))
        } else {
            confidence = 1.0
        }

        // What a printed rule held together with the text before rules were erased for the clustering: the rule
        // (with the letters touching it), what lies within the closing brick of it, and what lies wholly under a
        // chain's rectangle. The chain was one cluster with text and the width trim of pass 2 kept it; it keeps
        // these too (``Cluster/ruleChain``).
        let ruleBoxes = ruleClusters.map(\.exactBounds)
        let retainedOut = ruleBoxes.isEmpty ? retainedAll : retainedAll.map { cluster -> Cluster in
            let box = cluster.exactBounds
            let chained = coveredByChains.contains(box)
                || ruleBoxes.contains { Self.withinBrick($0, box, reachX: brickW, reachY: brickH) }
            return chained ? cluster.inRuleChain : cluster
        }

        return DetectionResult(
            contentBox: finalContentBox,
            mainBodyBox: mainBodyBox,
            retainedClusters: retainedOut,
            rejectedClusters: rejected,
            hangingMarks: hangingMarks,
            creaseJoinedPieces: joinedPrint,
            textBlockBox: marginal.textBlock,
            marginaliaBoxes: Self.marginaliaBoxes(
                of: retainedAll.map(\.exactBounds).filter { !coveredByChains.contains($0) }, beside: marginal.textBlock
            ),
            columnProfile: strict ? nil : ColumnProfile.measure(bitmap, body: mainBodyBox, scale: scale),
            confidence: confidence
        )
    }

    /// A connected component of a cluster, by the size of its box and its ink.
    struct Piece {
        var height: Int
        var width: Int
        var ink: Int
    }

    /// The ink-weighted median of `values`: the smallest value `v` such that the entries no larger than `v` hold
    /// at least half the ink. `nil` when there are none or they hold no ink.
    static func inkWeightedMedian(_ values: [(value: Int, ink: Int)]) -> Int? {
        let total = values.reduce(0) { $0 + $1.ink }
        guard total > 0 else { return nil }
        var sum = 0
        for entry in values.sorted(by: { $0.value < $1.value }) {
            sum += entry.ink
            if 2 * sum >= total { return entry.value }
        }
        return values.map(\.value).max()
    }

    /// Reasons of the clusters the marginal rules may take back: what was left out for its distance, its ink or
    /// its place, not what was identified as a crease, leaf edges, a border line or line art.
    static let marginalCandidateReasons: Set<RejectionReason> = [
        .marginOutlier, .isolatedColumn, .marginRun, .notHeaderOrFooter, .outerEdge, .loneGlyph, .deskResidue, .speck,
    ]

    /// Whether a cluster has the shape of type, by itself (lengths at 600 dpi, times `scale`):
    /// - it is text-like (``isTextLike(_:scale:)``);
    /// - its pieces are glyph-sized: their ink-weighted median height (``Cluster/pieceHeight``) is 0.04 to 0.3 in;
    /// - it is not thin: its box is at least 0.015 in wide and the ink-weighted median width of its pieces at least
    ///   0.012 in (a streak, a paper fibre);
    /// - it is not a vertical run: two or more pieces, taller than 1.5 times its width and taller than 0.15 in
    ///   (text or marks running down the margin, a download stamp);
    /// - if it is of one piece, it is not a sliver (more than four times as tall as wide) nor a blot (ink at least
    ///   75 % of its box, no taller than 2.5 times its width, both sides at least 0.04 in).
    ///
    /// A cluster without piece statistics (results written before they were recorded) is not glyph-like.
    static func isGlyphLike(_ cluster: Cluster, scale: Double) -> Bool {
        let inch = 600.0 * scale
        guard let pieceHeight = cluster.pieceHeight, let pieceWidth = cluster.pieceWidth, let pieces = cluster.pieceCount,
              isTextLike(cluster, scale: scale) else { return false }
        let w = Double(cluster.exactBounds.width), h = Double(cluster.exactBounds.height)
        guard Double(pieceHeight) >= 0.04 * inch, Double(pieceHeight) <= 0.3 * inch else { return false }
        guard w >= 0.015 * inch, Double(pieceWidth) >= 0.012 * inch else { return false }
        if pieces >= 2 && h > 1.5 * w && h > 0.15 * inch { return false }
        if pieces <= 1 {
            // One piece more than four times as tall as wide: a sliver of an edge or a shadow, not a glyph. (A lone
            // "l" or "1" falls to it too; the page review lists it among the ink left out.)
            if h > 4 * w { return false }
            // One piece that fills its box: a blot or a tab, not a glyph.
            if Double(cluster.foregroundPixels) >= 0.75 * w * h && h <= 2.5 * w && w >= 0.04 * inch && h >= 0.04 * inch {
                return false
            }
        }
        return true
    }

    /// Whether a cluster is a run down the margin: at least 0.3 in tall, three times as tall as wide, of three or
    /// more pieces (a vertical stamp line, a streak). Glyph-like clusters in its columns are not taken for print.
    static func isRunDownTheMargin(_ cluster: Cluster, scale: Double) -> Bool {
        let box = cluster.exactBounds
        return Double(box.height) >= 0.3 * 600.0 * scale && box.height >= 3 * box.width && (cluster.pieceCount ?? 0) >= 3
    }

    /// Whether a run down the margin (``isRunDownTheMargin(_:scale:)``) looks like a word turned 90 degrees, by the
    /// ink-weighted medians of its pieces: four letters or more, each about as wide as the run (0.4 of it at least: one
    /// letter to a row), one after the other down its height (not two abreast), and wider than tall (a letter on its
    /// side). Only such a run takes the short pieces in its column along: a side note has many narrow pieces to a row,
    /// and figures one above the other are taller than wide. In doubt it is none, and the column is kept.
    static func isTurnedWord(_ cluster: Cluster, scale: Double) -> Bool {
        guard isRunDownTheMargin(cluster, scale: scale), let count = cluster.pieceCount, count >= 4,
              let width = cluster.pieceWidth, let height = cluster.pieceHeight else { return false }
        return width > height && Double(width) >= 0.4 * Double(cluster.exactBounds.width)
            && Double(count * height) <= 1.6 * Double(cluster.exactBounds.height)
    }

    /// Whether a cluster looks like a short word turned 90 degrees, by the ink-weighted medians of its pieces: two
    /// letters or more, wider than tall, one below the other. The figures of a number are taller than wide.
    static func isShortTurnedWord(_ cluster: Cluster) -> Bool {
        guard let count = cluster.pieceCount, count >= 2, let width = cluster.pieceWidth, let height = cluster.pieceHeight else { return false }
        return width > height && Double(count * height) <= 1.6 * Double(cluster.exactBounds.height)
    }

    /// Whether a cluster looks like a number of two figures or more set upright, by the same medians: its pieces are
    /// taller than wide and stand side by side, each at most 0.6 of the cluster's width. The letters of a turned word
    /// stand one below the other; a turned "m", which is taller than wide, takes up the width of its word but for an
    /// ascender. A lone figure cannot be told from it.
    static func isUprightNumber(_ cluster: Cluster) -> Bool {
        guard let count = cluster.pieceCount, count >= 2, let width = cluster.pieceWidth, let height = cluster.pieceHeight else { return false }
        return height > width && Double(width) <= 0.6 * Double(cluster.exactBounds.width)
            && Double(count * height) >= 1.6 * Double(cluster.exactBounds.height)
    }

    /// The text block of a page: the columns of its wide lines, the rows of `body`.
    ///
    /// The wide lines are the retained clusters at least 0.8 in wide (and a quarter of the body's width) whose rows
    /// meet the body's. On each side the outermost column counts (lines that start within 30 % of the body's width of
    /// the leftmost start, or end within it of the rightmost end): its edge is the commonest end, by bins of
    /// 0.02 in (ties: the outer bin), so a marginal number fused with one line does not move it. With fewer than
    /// three wide lines it is `body`.
    ///
    /// On a camera page (`strict`) the commonest end is an edge only when at least a quarter of the lines of that column
    /// end within a bin of it; else the edge is the outermost end. A photographed page that still leans has no edge
    /// there: its ends spread over half an inch, and the two or three that happen to agree lie inside the text, so the
    /// words beyond them would stand for side notes and the page for one narrower than the book's.
    static func textBlockBox(retained: [Rect2I], body: Rect2I, scale: Double, strict: Bool = false) -> Rect2I {
        let minWide = max(0.8 * 600.0 * scale, 0.25 * Double(body.width))
        let wide = retained.filter { Double($0.width) >= minWide && $0.maxY > body.minY && $0.minY < body.maxY }
        guard wide.count >= 3, let lo = wide.map(\.minX).min(), let hi = wide.map(\.maxX).max() else { return body }
        let reach = 0.3 * Double(body.width)
        let bin = max(1, Int((12.0 * scale).rounded()))
        func edge(_ ends: [Int], outermost: Int, low: Bool) -> Int {
            let commonest = modeEdge(ends, low: low, bin: bin)
            guard strict else { return commonest }
            let there = ends.filter { abs($0 - commonest) <= bin }.count
            return there * 4 >= ends.count ? commonest : outermost
        }
        let left = edge(wide.map(\.minX).filter { Double($0) <= Double(lo) + reach }, outermost: lo, low: true)
        let right = edge(wide.map(\.maxX).filter { Double($0) >= Double(hi) - reach }, outermost: hi, low: false)
        guard right > left else { return body }
        return Rect2I(minX: left, minY: body.minY, maxX: right, maxY: body.maxY)
    }

    /// The commonest of `values` by bins of `bin` (ties: the lowest bin when `low`, else the highest): the smallest
    /// value in it when `low`, else the largest.
    static func modeEdge(_ values: [Int], low: Bool, bin: Int) -> Int {
        var counts: [Int: Int] = [:]
        for v in values { counts[v / bin, default: 0] += 1 }
        let top = counts.values.max() ?? 0
        let bins = counts.filter { $0.value == top }.map(\.key)
        guard let chosen = low ? bins.min() : bins.max() else { return 0 }
        let inBin = values.filter { $0 / bin == chosen }
        return (low ? inBin.min() : inBin.max()) ?? 0
    }

    /// Whether a box stands left (`true`) or right (`false`) of a text block's columns, by its centre; `nil` when
    /// its centre lies between them.
    static func side(of box: Rect2I, beside block: Rect2I) -> Bool? {
        let centre2 = box.minX + box.maxX
        if centre2 < 2 * block.minX { return true }
        if centre2 > 2 * block.maxX { return false }
        return nil
    }

    /// The boxes among `retained` that stand wholly beside the columns of `block`, their rows meeting its rows.
    static func marginaliaBoxes(of retained: [Rect2I], beside block: Rect2I?) -> [Rect2I] {
        guard let block else { return [] }
        return retained.filter { box in
            (box.maxX <= block.minX || box.minX >= block.maxX) && box.maxY > block.minY && box.minY < block.maxY
        }
    }

    /// What the page rule for marginal print takes back.
    struct MarginalPrint {
        /// The clusters taken back, to be retained.
        var kept: [Cluster]
        /// The rejected clusters without them; each marginal candidate carries its cluster and whether it passed
        /// the positional tests.
        var rejected: [RejectedCluster]
        /// The page's text block (``textBlockBox(retained:body:scale:)``).
        var textBlock: Rect2I
    }

    /// The page rule for marginal print (findings A2 and A3): "does it look like type" in place of "little ink
    /// behind a gap".
    ///
    /// The candidates are the rejected clusters whose reason is in ``marginalCandidateReasons`` (a speck only when
    /// its longer side is at least 0.03 in), whose centre lies left or right of the text block's columns and whose
    /// rows meet the block's rows. A candidate is taken back when it is glyph-like (``isGlyphLike(_:scale:)``),
    /// passes the positional tests (not wholly inside the strip at the cut, not touching the bitmap border within
    /// 3 px, not in the column of a run down the margin on its side: sharing half its width with a candidate that
    /// is ``isRunDownTheMargin(_:scale:)``), and
    /// - is level with a retained line: its vertical centre within 0.06 in of the rows of a retained cluster at most
    ///   0.35 in tall. (Being level with a taller cluster, a paragraph whose lines fused, does not count: on the
    ///   calibration table of session 4 it kept 17 more junk clusters on flatbed pages and no more print.) A
    ///   candidate of one piece more than 0.75 in from the block counts as level only when another level candidate
    ///   on its side shares its left or right end within 0.05 in (on the table: 7 junk clusters fewer, no print);
    /// - or stands in a stack of three or more such candidates on its side whose left or right ends agree within
    ///   0.05 in and that follow one another at vertical gaps of at most 0.5 in (a column of page or line numbers).
    ///
    /// On a camera page (`strict`) only the level rule counts, and only within 1.0 in of the text block: a photo's
    /// margins hold desk residue and show-through, which stack as readily as numbers do. There a candidate of one
    /// piece needs the partner at any distance from the block, and a mark with crumbs of under 2 % of its ink beside it
    /// is of one piece.
    static func keepMarginalPrint(
        retained: [Cluster],
        rejected: [RejectedCluster],
        clusters: [Cluster],
        body: Rect2I,
        width: Int,
        height: Int,
        scale: Double,
        strict: Bool,
        inSplitStrip: (Rect2I) -> Bool
    ) -> MarginalPrint {
        let inch = 600.0 * scale
        let block = textBlockBox(retained: retained.map(\.exactBounds), body: body, scale: scale, strict: strict)
        var byBox: [Rect2I: Cluster] = [:]
        for cluster in clusters where byBox[cluster.exactBounds] == nil { byBox[cluster.exactBounds] = cluster }

        struct Candidate {
            var index: Int
            var cluster: Cluster
            var left: Bool
        }
        var candidates: [Candidate] = []
        for (index, item) in rejected.enumerated() where marginalCandidateReasons.contains(item.reason) {
            let box = item.box
            if item.reason == .speck && Double(max(box.width, box.height)) < 0.03 * inch { continue }
            guard let cluster = byBox[box], let left = side(of: box, beside: block),
                  box.maxY > block.minY, box.minY < block.maxY else { continue }
            candidates.append(Candidate(index: index, cluster: cluster, left: left))
        }
        guard !candidates.isEmpty else { return MarginalPrint(kept: [], rejected: rejected, textBlock: block) }

        let runs = candidates.filter { isRunDownTheMargin($0.cluster, scale: scale) }
        let positional = candidates.map { candidate -> Bool in
            let box = candidate.cluster.exactBounds
            let touchesBorder = box.minX <= 3 || box.minY <= 3 || box.maxX >= width - 3 || box.maxY >= height - 3
            let inRunColumn = runs.contains { run in
                let r = run.cluster.exactBounds
                return run.left == candidate.left && r != box && 2 * (min(r.maxX, box.maxX) - max(r.minX, box.minX)) >= box.width
            }
            return !inSplitStrip(box) && !touchesBorder && !inRunColumn
        }
        let eligible = candidates.indices.map { positional[$0] && isGlyphLike(candidates[$0].cluster, scale: scale) }

        let lineHeight = Int((0.35 * inch).rounded())
        let slack = Int((0.06 * inch).rounded())
        let lines = retained.map(\.exactBounds)
        func isLevel(_ box: Rect2I) -> Bool {
            let centre2 = box.minY + box.maxY
            return lines.contains { line in
                line.height <= lineHeight && 2 * (line.minY - slack) <= centre2 && centre2 < 2 * (line.maxY + slack)
            }
        }

        let endTolerance = Int((30.0 * scale).rounded())
        // Stacks: for each eligible candidate, those on its side whose left (or right) end is within 0.05 in of its
        // own, chained top to bottom while the vertical gap is at most 0.5 in; a chain of three or more is a column.
        var stacked = Set<Int>()
        if !strict {
            let maxGap = Int((300.0 * scale).rounded())
            for left in [true, false] {
                let pool = candidates.indices.filter { eligible[$0] && candidates[$0].left == left }
                for end in [\Rect2I.minX, \Rect2I.maxX] {
                    for k in pool {
                        let key = candidates[k].cluster.exactBounds[keyPath: end]
                        let column = pool.filter { abs(candidates[$0].cluster.exactBounds[keyPath: end] - key) <= endTolerance }
                            .sorted { candidates[$0].cluster.exactBounds.minY < candidates[$1].cluster.exactBounds.minY }
                        var chain: [Int] = []
                        for j in column {
                            if let last = chain.last,
                               candidates[j].cluster.exactBounds.minY - candidates[last].cluster.exactBounds.maxY > maxGap {
                                if chain.count >= 3 { stacked.formUnion(chain) }
                                chain = []
                            }
                            chain.append(j)
                        }
                        if chain.count >= 3 { stacked.formUnion(chain) }
                    }
                }
            }
        }

        // Level, with the reach of a lone mark: a candidate of one piece more than 0.75 in from the block is level
        // only when another eligible candidate level with a line on its side shares its left or right end within
        // 0.05 in (a page number of one digit in a column of numbers too far apart to stack). Single specks far out
        // in the margin are paper-edge dots and show-through far more often than print. On a camera page this holds
        // at any distance: of the one-piece candidates of the session 4 table on camera pages, 200 were junk and one
        // was print, and that one was not level (torrell.2015 p11: a fragment of the paper's rim, 0.65 in out).
        let farReach = 0.75 * inch
        let levelWithLine = candidates.indices.map { eligible[$0] && isLevel(candidates[$0].cluster.exactBounds) }
        func gap(_ k: Int) -> Int {
            let box = candidates[k].cluster.exactBounds
            return candidates[k].left ? block.minX - box.maxX : box.minX - block.maxX
        }
        /// Whether a candidate is one mark: one piece, or on a camera page one with crumbs beside it, together under 2 %
        /// of its ink. A full stop or the dot of an i is several times that.
        func isOneMark(_ cluster: Cluster) -> Bool {
            if (cluster.pieceCount ?? 0) <= 1 { return true }
            guard strict, let largest = cluster.largestComponentPixels else { return false }
            return (cluster.foregroundPixels - largest) * 50 < largest
        }
        let level = candidates.indices.map { k -> Bool in
            guard levelWithLine[k] else { return false }
            guard isOneMark(candidates[k].cluster), strict || Double(gap(k)) > farReach else { return true }
            let box = candidates[k].cluster.exactBounds
            return candidates.indices.contains { j in
                j != k && levelWithLine[j] && candidates[j].left == candidates[k].left
                    && (abs(candidates[j].cluster.exactBounds.minX - box.minX) <= endTolerance
                        || abs(candidates[j].cluster.exactBounds.maxX - box.maxX) <= endTolerance)
            }
        }

        var annotated = rejected
        var keptIndices = Set<Int>()
        var kept: [Cluster] = []
        for (k, candidate) in candidates.enumerated() {
            let box = candidate.cluster.exactBounds
            annotated[candidate.index] = RejectedCluster(
                box: box, reason: rejected[candidate.index].reason,
                cluster: candidate.cluster, passesPositionalTests: positional[k]
            )
            guard eligible[k] else { continue }
            let keep: Bool
            if strict {
                keep = level[k] && Double(gap(k)) <= inch
            } else {
                keep = level[k] || stacked.contains(k)
            }
            if keep {
                keptIndices.insert(candidate.index)
                kept.append(candidate.cluster)
            }
        }
        let remaining = annotated.indices.filter { !keptIndices.contains($0) }.map { annotated[$0] }
        return MarginalPrint(kept: kept, rejected: remaining, textBlock: block)
    }

    /// Index of the coarse component of `closed` that holds the seed pixel of `fine`. The bounding boxes decide
    /// when only one contains the seed; when several do, their masks decide (made on first use and kept in
    /// `masks`, by index). When no mask holds it, the first coarse component whose box contains the centre of `fine`
    /// or meets its box, as before. For a fine component of the bitmap that was closed this cannot happen, closing
    /// being extensive; it can for a probe on pixels that were erased before the closing (a printed rule).
    static func coarseIndex(
        holding fine: ConnectedComponent,
        in coarse: [ConnectedComponent],
        closed: borrowing BinaryBitmap,
        masks: inout [Int: BinaryBitmap]
    ) -> Int? {
        let seed = fine.seedPoint
        let candidates = coarse.indices.filter { coarse[$0].boundingBox.contains(seed) }
        if candidates.count == 1 { return candidates[0] }
        for idx in candidates {
            let box = coarse[idx].boundingBox
            if masks[idx] == nil {
                // Cropped to its own box, the component spans the whole crop and holds its own seed.
                let own = Point2I(x: coarse[idx].seedPoint.x - box.minX, y: coarse[idx].seedPoint.y - box.minY)
                masks[idx] = ConnectedComponentAnalyzer.extractComponentsWithMasks(from: closed.cropped(to: box), connectivity: .eight)
                    .first { piece in
                        piece.component.boundingBox == Rect2I(x: 0, y: 0, width: box.width, height: box.height) && piece.mask[own.x, own.y]
                    }?.mask
            }
            if let mask = masks[idx], mask[seed.x - box.minX, seed.y - box.minY] { return idx }
        }
        let center = Point2I(x: fine.boundingBox.minX + fine.boundingBox.width / 2, y: fine.boundingBox.minY + fine.boundingBox.height / 2)
        return coarse.firstIndex { $0.boundingBox.contains(center) || $0.boundingBox.intersection(fine.boundingBox) != nil }
    }

    /// Whether a speck's box is level with one of `lines` (its centre within the line's rows) and within 0.2 in of
    /// that line's left or right side. Lines smaller than a speck do not count.
    static func hangs(_ box: Rect2I, from lines: [Rect2I], scale: Double) -> Bool {
        let maxGap = max(8, Int((120.0 * scale).rounded()))
        let minSpeckSpan = max(4, Int((36.0 * scale).rounded()))
        let centerY = box.minY + box.height / 2
        return lines.contains { line in
            max(line.width, line.height) >= minSpeckSpan
                && centerY >= line.minY && centerY < line.maxY
                && max(line.minX - box.maxX, box.minX - line.maxX) <= maxGap
        }
    }

    /// What erasing the spine of a crease leaves, in the frame of the crease component's mask.
    struct CreaseSpine {
        /// The pixels to erase: the spine, the crumbs of its edge and the pieces still taller than a crease.
        var erased: BinaryBitmap
        /// The boxes recorded as ``RejectionReason/creaseSliver``: one per stretch of the spine (about 0.5 in of
        /// height, so a tilted spine gives narrow boxes), and one per piece still taller than a crease.
        var boxes: [Rect2I]
        /// The pieces left on the page that have the height of a glyph (0.04 to 0.3 in).
        var freedGlyphs: [Rect2I]
        /// A pixel of each of ``freedGlyphs``, in the same order.
        var freedSeeds: [Point2I]
        /// The pieces left on the page that are 0.04 in tall or larger than a speck.
        var keptPieces: [Rect2I]
        /// A pixel of each of ``keptPieces``, in the same order.
        var keptSeeds: [Point2I]
    }

    /// The spine of a crease component of the strip at the cut, when letters are joined to it (`nil` when the
    /// component is to be erased whole, as before).
    ///
    /// The spine is the running centre `c(y)` of the crease: in each row the column where the mask's column counts
    /// over ±0.15 in of rows peak (the middle of the plateau within 80 % of the peak), smoothed by a running median
    /// over ±0.05 in so it follows a tilted or bowed crease and does not jump to a letter. Its running width `w(y)` is
    /// the lower quartile, over ±0.15 in of rows, of the widths of the mask's runs that hold `c(y)`, so the rows
    /// widened by a joined letter do not count. The pixels within `w(y)/2` plus 0.004 in of `c(y)` are erased.
    ///
    /// What is left falls into pieces. A piece taller than `minCreaseHeight` (a second crease line, a shadow flank)
    /// is erased. A piece that reaches no farther past the erased band than the larger of 0.01 in and `w(y)/2` is a
    /// crumb of the crease's ragged edge and is erased with the spine. Every other piece stays on the page, to be
    /// clustered with it.
    ///
    /// The component is erased whole when it has no spine to speak of (`w(y)` is at least half the component's
    /// width in at least half its rows: a shadow band or a blob), or when no piece stays that is 0.04 in tall or
    /// larger than a speck (0.06 in): then nothing is joined to the crease, and the result is the same as before.
    /// ``detect(in:dpi:splitSide:)`` also erases it whole when none of those pieces fuses with a retained cluster.
    /// - Parameters:
    ///   - mask: The component's own pixels, cropped to its box.
    ///   - scale: The page's resolution divided by 600 dpi.
    ///   - minCreaseHeight: A piece taller than this is a crease, never a glyph.
    static func creaseSpine(of mask: borrowing BinaryBitmap, scale: Double, minCreaseHeight: Int) -> CreaseSpine? {
        if case .spine(let spine) = creaseCut(of: mask, scale: scale, minCreaseHeight: minCreaseHeight) { return spine }
        return nil
    }

    /// What to do with a component of the strip at the cut taller than a crease.
    enum CreaseCut {
        /// Not a crease: at most 0.5 in tall and less than twice as tall as wide. A group of glyphs joined together
        /// (a pilcrow and the letters under it, simpson.1968 p12) or a curved stroke across the strip (p13) is left
        /// on the page and clustered like any ink.
        case notACrease
        /// Erased whole (a shadow band or a blob, or nothing of glyph size joined to it).
        case eraseWhole
        /// Only its spine is erased (``creaseSpine(of:scale:minCreaseHeight:)``).
        case spine(CreaseSpine)
    }

    /// The cut of a crease component of the strip: see ``creaseSpine(of:scale:minCreaseHeight:)`` and ``CreaseCut``.
    static func creaseCut(of mask: borrowing BinaryBitmap, scale: Double, minCreaseHeight: Int) -> CreaseCut {
        let width = mask.width
        let height = mask.height
        guard width > 2, height > 2 else { return .eraseWhole }
        let window = max(2, Int((90.0 * scale).rounded()))
        let medianWindow = max(1, Int((30.0 * scale).rounded()))
        let pad = max(1, Int((2.4 * scale).rounded(.up)))
        let crumbReach = max(2, Int((6.0 * scale).rounded()))
        let minSpeckSpan = max(4, Int((36.0 * scale).rounded()))
        let minGlyphHeight = max(2, Int((24.0 * scale).rounded()))

        // The runs of each row, as half-open column ranges.
        var runStart: [Int] = []
        var runEnd: [Int] = []
        var rowRuns = [Int](repeating: 0, count: height + 1)
        for y in 0..<height {
            rowRuns[y] = runStart.count
            var x = 0
            while x < width {
                guard mask[x, y] else { x += 1; continue }
                let start = x
                while x < width && mask[x, y] { x += 1 }
                runStart.append(start)
                runEnd.append(x)
            }
        }
        rowRuns[height] = runStart.count

        // The ridge: the peak of the column counts over a window of rows.
        var counts = [Int](repeating: 0, count: width)
        func add(row: Int, _ delta: Int) {
            for r in rowRuns[row]..<rowRuns[row + 1] {
                for x in runStart[r]..<runEnd[r] { counts[x] += delta }
            }
        }
        for row in 0..<min(height, window + 1) { add(row: row, 1) }
        var ridge = [Double](repeating: 0, count: height)
        for y in 0..<height {
            if y > 0 {
                if y + window < height { add(row: y + window, 1) }
                if y - window - 1 >= 0 { add(row: y - window - 1, -1) }
            }
            var peak = 0
            var at = 0
            for x in 0..<width where counts[x] > peak { peak = counts[x]; at = x }
            var lo = at, hi = at
            while lo > 0 && counts[lo - 1] * 5 >= peak * 4 { lo -= 1 }
            while hi + 1 < width && counts[hi + 1] * 5 >= peak * 4 { hi += 1 }
            ridge[y] = Double(lo + hi + 1) / 2
        }
        let centre = (0..<height).map { y -> Double in
            let values = ridge[max(0, y - medianWindow)...min(height - 1, y + medianWindow)].sorted()
            return values[values.count / 2]
        }

        // The width of the run that holds the centre in each row (0 when no run does).
        let runWidth = (0..<height).map { y -> Int in
            let x = Int(centre[y])
            for r in rowRuns[y]..<rowRuns[y + 1] where runStart[r] <= x && x < runEnd[r] { return runEnd[r] - runStart[r] }
            return 0
        }
        let spineWidth = (0..<height).map { y -> Int in
            let values = runWidth[max(0, y - window)...min(height - 1, y + window)].filter { $0 > 0 }.sorted()
            return values.isEmpty ? 0 : values[values.count / 4]
        }
        // A shadow band or a blob: no spine to speak of.
        let bandRows = spineWidth.filter { $0 * 2 >= width }.count
        guard bandRows * 2 < height else { return .eraseWhole }
        // Nor is a short component that is not at least twice as tall as wide: a crease is a line, and such a
        // component (0.5 in tall at most) is a group of glyphs joined to one another (simpson.1968 p12: a pilcrow
        // and the first letters of the two lines under it, 0.27 × 0.32 in).
        if height < 2 * width && Double(height) <= 300.0 * scale { return .notACrease }

        // Erase the spine. `spine` holds the spine and the crumbs of its edge, `erased` also the tall pieces.
        var spine = BinaryBitmap(width: width, height: height, initialBlack: false)
        var residual = copy mask
        for y in 0..<height {
            let half = Double(spineWidth[y]) / 2 + Double(pad)
            // The pixels whose centres lie within `half` of the centre.
            let lo = max(0, Int((centre[y] - half - 0.5).rounded(.up)))
            let hi = min(width - 1, Int((centre[y] + half - 0.5).rounded(.down)))
            guard lo <= hi else { continue }
            for x in lo...hi where mask[x, y] {
                spine[x, y] = true
                residual[x, y] = false
            }
        }
        var erased = spine

        // Sort what is left.
        var tallBoxes: [Rect2I] = []
        var freedGlyphs: [Rect2I] = []
        var keptPieces: [Rect2I] = []
        var freedSeeds: [Point2I] = []
        var keptSeeds: [Point2I] = []
        for piece in ConnectedComponentAnalyzer.extractComponentsWithMasks(from: residual, connectivity: .eight) {
            let b = piece.component.boundingBox
            let isTall = b.height > minCreaseHeight
            var isCrumb = !isTall
            if isCrumb {
                rows: for y in 0..<b.height {
                    let reach = Double(spineWidth[b.minY + y]) / 2 + Double(pad) + Double(max(crumbReach, spineWidth[b.minY + y] / 2))
                    for x in 0..<b.width where piece.mask[x, y] && abs(Double(b.minX + x) + 0.5 - centre[b.minY + y]) > reach {
                        isCrumb = false
                        break rows
                    }
                }
            }
            if isTall || isCrumb {
                for y in 0..<b.height {
                    for x in 0..<b.width where piece.mask[x, y] {
                        erased[b.minX + x, b.minY + y] = true
                        if isCrumb { spine[b.minX + x, b.minY + y] = true }
                    }
                }
                if isTall { tallBoxes.append(b) }
                continue
            }
            if b.height >= minGlyphHeight || max(b.width, b.height) >= minSpeckSpan {
                keptPieces.append(b)
                keptSeeds.append(piece.component.seedPoint)
            }
            if b.height >= minGlyphHeight {
                freedGlyphs.append(b)
                freedSeeds.append(piece.component.seedPoint)
            }
        }
        guard !keptPieces.isEmpty else { return .eraseWhole }

        // One box per stretch of the spine, so a tilted spine is not recorded as one wide box. Pieces taller than a
        // crease are recorded by their own boxes.
        let stretch = max(8, Int((300.0 * scale).rounded()))
        var boxes: [Rect2I] = []
        var top = 0
        while top < height {
            let bottom = min(height, top + stretch)
            var minX = width, maxX = -1, minY = -1, maxY = -1
            for y in top..<bottom {
                for x in 0..<width where spine[x, y] {
                    minX = min(minX, x); maxX = max(maxX, x)
                    if minY < 0 { minY = y }
                    maxY = y
                }
            }
            if maxX >= minX { boxes.append(Rect2I(minX: minX, minY: minY, maxX: maxX + 1, maxY: maxY + 1)) }
            top = bottom
        }
        return .spine(CreaseSpine(
            erased: erased, boxes: boxes + tallBoxes, freedGlyphs: freedGlyphs, freedSeeds: freedSeeds,
            keptPieces: keptPieces, keptSeeds: keptSeeds
        ))
    }

    /// Full-height column bands holding a page-edge stack, at most one per outer side: the left third of a verso,
    /// the right third of a recto, either third of an unsplit page.
    ///
    /// The leaf edges are found in horizontal strips 0.5 in tall, so lines that meet at the foot or head of the
    /// stack still count one by one: a piece spans at least 80 % of its strip and is four times as tall as wide (a
    /// leaf edge or the board's dark edge; no glyph is that tall). A band qualifies when its pieces cover 40 % of the
    /// page height, average one and a half parallel lines per strip (one rule beside the text is not a stack), make
    /// it no wider than a quarter of the page, and carry at least half of its ink (ruled tables have more text than
    /// rules; broken leaf edges are the rest). The band then grows over broken leaf edges (slivers at least 0.2 in
    /// tall and four times as tall as wide, within 0.15 in of it and in the same outer third) and is widened by
    /// 0.05 in on each side.
    /// - Parameters:
    ///   - bitmap: The cleaned page.
    ///   - splitSide: Which half of the scan the page is, to pick its outer side.
    ///   - scale: The page's resolution divided by 600 dpi.
    /// - Returns: The bands, each as tall as the page.
    public static func edgeStackBands(in bitmap: borrowing BinaryBitmap, splitSide: PageSide, scale: Double) -> [Rect2I] {
        let width = bitmap.width
        let height = bitmap.height
        let stripHeight = max(20, Int((300.0 * scale).rounded()))
        let minPiece = stripHeight * 4 / 5
        let pad = max(2, Int((30.0 * scale).rounded()))
        let minSliver = max(8, Int((120.0 * scale).rounded()))
        let sliverReach = max(4, Int((90.0 * scale).rounded()))
        var pieces: [(box: Rect2I, pixels: Int, strip: Int)] = []
        var slivers: [Rect2I] = []
        var strip = 0
        while strip * stripHeight + minPiece <= height {
            let rect = Rect2I(minX: 0, minY: strip * stripHeight, maxX: width, maxY: min(height, (strip + 1) * stripHeight))
            for c in ConnectedComponentAnalyzer.extractComponents(from: bitmap.cropped(to: rect), connectivity: .eight) {
                let b = c.boundingBox
                guard b.height >= 4 * b.width, b.height >= minSliver else { continue }
                slivers.append(Rect2I(x: b.minX, y: rect.minY + b.minY, width: b.width, height: b.height))
                guard b.height >= minPiece else { continue }
                pieces.append((Rect2I(x: b.minX, y: rect.minY + b.minY, width: b.width, height: b.height), c.pixelCount, strip))
            }
            strip += 1
        }
        var sides: [(Rect2I) -> Bool] = []
        if splitSide != .rightRecto { sides.append { ($0.minX + $0.width / 2) * 3 < width } }
        if splitSide != .leftVerso { sides.append { ($0.minX + $0.width / 2) * 3 > 2 * width } }
        return sides.compactMap { onSide -> Rect2I? in
            let side = pieces.filter { onSide($0.box) }
            let strips = Set(side.map(\.strip)).count
            guard let first = side.first, strips * stripHeight * 5 >= height * 2, 2 * side.count >= 3 * strips else { return nil }
            var band = side.dropFirst().reduce(first.box) { $0.union($1.box) }
            guard band.width * 4 <= width else { return nil }
            let strokeInk = side.reduce(0) { $0 + $1.pixels }
            var bandInk = 0
            for y in 0..<height {
                for x in band.minX..<band.maxX where bitmap[x, y] { bandInk += 1 }
            }
            guard bandInk <= 2 * strokeInk else { return nil }
            var grown = true
            while grown {
                grown = false
                for s in slivers where onSide(s) && (s.maxX > band.maxX && s.minX <= band.maxX + sliverReach
                    || s.minX < band.minX && s.maxX >= band.minX - sliverReach) {
                    band = band.union(s)
                    grown = true
                }
            }
            return Rect2I(minX: max(0, band.minX - pad), minY: 0, maxX: min(width, band.maxX + pad), maxY: height)
        }
    }

    /// The clusters on one side of the text that form a column of numbers: the page numbers or section numbers
    /// of a table of contents, or marginal line and paragraph numbers.
    ///
    /// Only clusters within 0.5 in of the text count. Each must be glyph-sized (0.04 to 0.3 in tall, at most 0.75 in
    /// wide, and no more than three times as tall as wide, so a `§` passes but a leaf edge does not). There must
    /// be at least three, stacked one above another with blank space between them (together they fill at most
    /// 60 % of the height they span), and the column must be at most 0.75 in wide.
    ///
    /// The clusters among them that share half their width with a run down the margin on their side are no numbers but
    /// pieces of it (the short words of a download stamp turned 90 degrees, whose long words are runs) when their
    /// letters lie on their side (``isShortTurnedWord(_:)``), or when they follow the run or another such piece at a
    /// word space (1.5 times its width at most) and are no upright number (``isUprightNumber(_:)``). They are returned
    /// apart. The others are kept when they form a column with those pieces or without them.
    /// - Parameters:
    ///   - clusters: Clusters on one side of the text, all left or all right of it.
    ///   - besideX: The text's edge on that side.
    ///   - runs: The page's runs down the margin (``isRunDownTheMargin(_:scale:)``), on either side.
    ///   - scale: The page's resolution divided by 600 dpi.
    /// - Returns: The column's clusters to keep, and those that are pieces of a run; nothing when they form no column.
    static func marginalGlyphColumn(
        _ clusters: [Cluster], besideX: Int, runs: [Cluster], scale: Double
    ) -> (kept: [Cluster], ofRuns: [Cluster]) {
        let maxGap = Int((300.0 * scale).rounded())
        let maxHeight = Int((180.0 * scale).rounded())
        // A digit or a section sign is at least 0.04 in tall; crumbs of a page edge are not.
        let minHeight = max(2, Int((24.0 * scale).rounded()))
        let maxWidth = Int((450.0 * scale).rounded())
        let column = clusters.filter { cluster in
            let box = cluster.exactBounds
            let gap = box.maxX <= besideX ? besideX - box.maxX : box.minX - besideX
            return gap <= maxGap && box.height >= minHeight && box.height <= maxHeight && box.width <= maxWidth
                && box.height <= 3 * box.width
        }
        func isColumn(_ column: [Cluster]) -> Bool {
            guard column.count >= 3, let first = column.first else { return false }
            let span = column.dropFirst().reduce(first.exactBounds) { $0.union($1.exactBounds) }
            let filledRows = column.reduce(0) { $0 + $1.exactBounds.height }
            return span.width <= maxWidth && filledRows * 10 <= span.height * 6
        }
        guard let first = column.first else { return ([], []) }
        let left = first.exactBounds.maxX <= besideX
        let besideRuns = runs.map(\.exactBounds).filter { left ? $0.minX + $0.maxX < 2 * besideX : $0.minX + $0.maxX > 2 * besideX }
        func sharesColumns(_ box: Rect2I, _ run: Rect2I) -> Bool {
            run != box && 2 * (min(run.maxX, box.maxX) - max(run.minX, box.minX)) >= box.width
        }
        // Words whose letters lie on their side belong to the run however far off they stand (a stamp of several fields).
        var ofRuns = besideRuns
        var pieces = Set(clusters.filter { cluster in
            Self.isShortTurnedWord(cluster) && besideRuns.contains { sharesColumns(cluster.exactBounds, $0) }
        }.map(\.exactBounds))
        ofRuns += pieces
        // From there outwards, word by word (also over words that are too long for a number and too short for a run):
        // what stands in the same columns farther off, a line number above the stamp, is no piece of it.
        var others = clusters.filter { !Self.isUprightNumber($0) }.map(\.exactBounds).filter { !pieces.contains($0) }
        while !ofRuns.isEmpty {
            let next = others.filter { box in
                ofRuns.contains { run in
                    sharesColumns(box, run) && 2 * max(box.minY - run.maxY, run.minY - box.maxY) <= 3 * max(run.width, box.width)
                }
            }
            pieces.formUnion(next)
            ofRuns = next
            others.removeAll { pieces.contains($0) }
        }
        let isPiece = column.map { pieces.contains($0.exactBounds) }
        let numbers = column.indices.filter { !isPiece[$0] }.map { column[$0] }
        if isColumn(column) { return (numbers, column.indices.filter { isPiece[$0] }.map { column[$0] }) }
        return isColumn(numbers) ? (numbers, []) : ([], [])
    }

    /// The strokes along the border of the scan (the edge of the glass, of the platen or of a camera slice), cut for
    /// the clustering. A stroke runs parallel to a border of `bitmap`, at least 0.5 in long (an opening by a segment
    /// of that length, outside the bitmap white, in the strip of width reach + thickness at that border), with its
    /// outer edge within 0.03 in of the border, and thin: at most 0.06 in of ink per unit length, and at least eight
    /// times as long as that. What is cut, in each row (or column) the stroke spans: the ink from the border to the
    /// stroke's inner edge plus 0.01 in. What touches the stroke beyond that pad (line ends) stays, as with the
    /// crease's spine. A ragged tip past the ends of the stroke's run, wholly within the band of the stroke and its
    /// pad and within the pad of the cut, goes with it. Print that runs off the border holds no such run (its glyphs are a line tall); a diagonal
    /// streak holds none either. One entry per stroke; the strokes of a corner may share pixels.
    static func scanEdgeStrokes(in bitmap: borrowing BinaryBitmap, scale: Double) -> [ConnectedComponentWithMask] {
        let width = bitmap.width, height = bitmap.height
        let reach = Int((18.0 * scale).rounded())
        let minLength = max(16, Int((300.0 * scale).rounded()))
        let maxThickness = 36.0 * scale
        let pad = Int((6.0 * scale).rounded())
        let stripWidth = reach + Int(maxThickness.rounded(.up)) + 1
        enum Side { case left, right, top, bottom }
        var strokes: [ConnectedComponentWithMask] = []
        for side in [Side.left, .right, .top, .bottom] {
            let vertical = side == .left || side == .right
            guard (vertical ? height : width) >= minLength else { continue }
            let strip: Rect2I
            switch side {
            case .left: strip = Rect2I(minX: 0, minY: 0, maxX: min(width, stripWidth), maxY: height)
            case .right: strip = Rect2I(minX: max(0, width - stripWidth), minY: 0, maxX: width, maxY: height)
            case .top: strip = Rect2I(minX: 0, minY: 0, maxX: width, maxY: min(height, stripWidth))
            case .bottom: strip = Rect2I(minX: 0, minY: max(0, height - stripWidth), maxX: width, maxY: height)
            }
            let crop = bitmap.cropped(to: strip)
            let opened = BinaryMorphology.openBrick(
                crop, width: vertical ? 1 : minLength, height: vertical ? minLength : 1, borderFillBlack: false
            )
            guard opened.countBlackPixels() > 0 else { continue }
            for piece in ConnectedComponentAnalyzer.extractComponentsWithMasks(from: opened, connectivity: .eight) {
                let b = piece.component.boundingBox.offsetBy(dx: strip.minX, dy: strip.minY)
                let length = vertical ? b.height : b.width
                let outer: Int
                switch side {
                case .left: outer = b.minX
                case .right: outer = width - b.maxX
                case .top: outer = b.minY
                case .bottom: outer = height - b.maxY
                }
                let ink = piece.component.pixelCount
                guard outer <= reach, length >= minLength, Double(ink) <= Double(length) * maxThickness,
                      8 * ink <= length * length else { continue }
                // The cut, in the band of the border that holds the stroke and its pad (`region`): row by row (or
                // column by column) from the border to the stroke's inner edge plus the pad.
                let band = min(vertical ? width : height, stripWidth + pad)
                let region: Rect2I
                switch side {
                case .left: region = Rect2I(minX: 0, minY: 0, maxX: band, maxY: height)
                case .right: region = Rect2I(minX: width - band, minY: 0, maxX: width, maxY: height)
                case .top: region = Rect2I(minX: 0, minY: 0, maxX: width, maxY: band)
                case .bottom: region = Rect2I(minX: 0, minY: height - band, maxX: width, maxY: height)
                }
                var cut = BinaryBitmap(width: region.width, height: region.height, initialBlack: false)
                var rest = bitmap.cropped(to: region)
                let mask = piece.mask
                for i in 0..<length {
                    var lo = Int.max, hi = Int.min
                    if vertical {
                        for x in 0..<b.width where mask[x, i] { lo = min(lo, x); hi = max(hi, x) }
                    } else {
                        for y in 0..<b.height where mask[i, y] { lo = min(lo, y); hi = max(hi, y) }
                    }
                    guard lo <= hi else { continue }
                    // Across the band, in region coordinates: the border is at 0 on the left and top, at `band` on
                    // the right and foot.
                    let along = (vertical ? b.minY : b.minX) + i
                    let from: Int, to: Int
                    switch side {
                    case .left: (from, to) = (0, min(band, b.minX + hi + 1 + pad))
                    case .right: (from, to) = (max(0, b.minX - region.minX + lo - pad), band)
                    case .top: (from, to) = (0, min(band, b.minY + hi + 1 + pad))
                    case .bottom: (from, to) = (max(0, b.minY - region.minY + lo - pad), band)
                    }
                    for t in from..<to {
                        let (x, y) = vertical ? (t, along) : (along, t)
                        if rest[x, y] { cut[x, y] = true; rest[x, y] = false }
                    }
                }
                // A ragged or tilted stroke runs on past the ends of its run: what is left of it there, wholly in the
                // band and within the pad of the cut (the closing joined it to the stroke), goes with it (a tip of 0.03 x 0.11 in at the end of the scan-edge line
                // of cajetan-ii-ii-64-7 p2 was otherwise a glyph left out of the box). Line ends touch the stroke from
                // the inside, within its run, and stay.
                let runStart = vertical ? b.minY : b.minX, runEnd = vertical ? b.maxY : b.maxX
                for remnant in ConnectedComponentAnalyzer.extractComponentsWithMasks(from: rest, connectivity: .eight) {
                    let r = remnant.component.boundingBox
                    let (alongMin, alongMax) = vertical ? (r.minY, r.maxY) : (r.minX, r.maxX)
                    let inner: Bool
                    switch side {
                    case .left: inner = r.maxX >= band
                    case .right: inner = r.minX <= 0
                    case .top: inner = r.maxY >= band
                    case .bottom: inner = r.minY <= 0
                    }
                    guard !inner, alongMin < runStart || alongMax > runEnd else { continue }
                    var touches = false
                    outer: for y in 0..<r.height {
                        for x in 0..<r.width where remnant.mask[x, y] {
                            for dy in -pad...pad {
                                for dx in -pad...pad {
                                    let cx = r.minX + x + dx, cy = r.minY + y + dy
                                    if cx >= 0, cy >= 0, cx < cut.width, cy < cut.height, cut[cx, cy] { touches = true; break outer }
                                }
                            }
                        }
                    }
                    guard touches else { continue }
                    for y in 0..<r.height {
                        for x in 0..<r.width where remnant.mask[x, y] { cut[r.minX + x, r.minY + y] = true }
                    }
                }
                guard cut.countBlackPixels() > 0 else { continue }
                var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min, count = 0
                var seed = Point2I(x: 0, y: 0)
                for y in 0..<cut.height {
                    for x in 0..<cut.width where cut[x, y] {
                        if count == 0 { seed = Point2I(x: x + region.minX, y: y + region.minY) }
                        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                        count += 1
                    }
                }
                let local = Rect2I(minX: minX, minY: minY, maxX: maxX + 1, maxY: maxY + 1)
                strokes.append(ConnectedComponentWithMask(
                    component: ConnectedComponent(
                        id: strokes.count, boundingBox: local.offsetBy(dx: region.minX, dy: region.minY),
                        pixelCount: count, seedPoint: seed
                    ),
                    mask: cut.cropped(to: local)
                ))
            }
        }
        return strokes
    }

    /// The printed vertical rules of `bitmap` that stand by themselves (lengths at 600 dpi, times `scale`).
    ///
    /// A run is a connected piece of the vertical runs of ink at least 0.5 in long (the opening by a vertical segment
    /// of that length) that is thin: no more than 0.04 in of ink per row on average, and at least eight times as tall
    /// as wide. No glyph has such a run; a solid area (a photograph, a dark border) is not thin. A rule is a connected
    /// component of `bitmap` that holds such runs, and whose ink is at least three quarters theirs: a column rule, or
    /// one with a letter touching it. A rule joined to rules across (a table, a frame, the rim of a page at a
    /// corner) is no rule here: its component is left whole. Each comes with its mask, cropped to its box.
    static func verticalRules(in bitmap: borrowing BinaryBitmap, scale: Double) -> [ConnectedComponentWithMask] {
        let minLength = max(16, Int((300.0 * scale).rounded()))
        guard bitmap.height >= minLength else { return [] }
        let maxThickness = max(2.0, 24.0 * scale)
        let opened = BinaryMorphology.openBrick(bitmap, width: 1, height: minLength, borderFillBlack: false)
        guard opened.countBlackPixels() > 0 else { return [] }
        var runs = BinaryBitmap(width: bitmap.width, height: bitmap.height, initialBlack: false)
        var any = false
        for piece in ConnectedComponentAnalyzer.extractComponentsWithMasks(from: opened, connectivity: .eight) {
            let box = piece.component.boundingBox
            guard box.height >= minLength, 8 * box.width <= box.height,
                  Double(piece.component.pixelCount) <= Double(box.height) * maxThickness else { continue }
            any = true
            for y in 0..<box.height {
                for x in 0..<box.width where piece.mask[x, y] { runs[box.minX + x, box.minY + y] = true }
            }
        }
        guard any else { return [] }
        let holders = SeedFill.reconstruct(seed: runs, mask: bitmap, connectivity: .eight)
        return ConnectedComponentAnalyzer.extractComponentsWithMasks(from: holders, connectivity: .eight).filter { piece in
            let box = piece.component.boundingBox
            var runInk = 0
            for y in 0..<box.height {
                for x in 0..<box.width where piece.mask[x, y] && runs[box.minX + x, box.minY + y] { runInk += 1 }
            }
            return 4 * runInk >= 3 * piece.component.pixelCount
        }
    }

    /// Whether boxes `a` and `b` come within the closing brick of each other (`reachX` across, `reachY` down), or
    /// meet: before rules were erased for the clustering the closing would have joined them.
    static func withinBrick(_ a: Rect2I, _ b: Rect2I, reachX: Int, reachY: Int) -> Bool {
        a.minX - reachX < b.maxX && b.minX - reachX < a.maxX && a.minY - reachY < b.maxY && b.minY - reachY < a.maxY
    }

    /// The chains that printed rules made before they were erased for the closing: the clusters (retained, or
    /// rejected `candidates`) and the `rules` among them, linked where a rule's box comes within the closing brick
    /// (`reachX` across, `reachY` down) of another cluster's box. Only links through a rule count: other clusters
    /// were apart before as well. A chain that holds a rule and a retained cluster other than a rule was one
    /// retained cluster before. Returns the indices in `candidates` that lie in such a chain, and the rectangle of
    /// each such chain (the union of its boxes).
    static func ruleChains(
        retained: [Rect2I], rules: Set<Rect2I>, candidates: [Rect2I], reachX: Int, reachY: Int
    ) -> (tied: [Int], rectangles: [Rect2I]) {
        func near(_ a: Rect2I, _ b: Rect2I) -> Bool { withinBrick(a, b, reachX: reachX, reachY: reachY) }
        let boxes = retained + candidates
        var parent = Array(boxes.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        let ruleIndices = boxes.indices.filter { rules.contains(boxes[$0]) }
        for r in ruleIndices {
            for j in boxes.indices where j != r && near(boxes[r], boxes[j]) {
                let a = root(r), b = root(j)
                if a != b { parent[a] = b }
            }
        }
        // The chains that hold a rule and a retained cluster other than a rule.
        var hasRule: Set<Int> = [], hasBody: Set<Int> = []
        for r in ruleIndices { hasRule.insert(root(r)) }
        for i in retained.indices where !rules.contains(boxes[i]) { hasBody.insert(root(i)) }
        let tiedRoots = hasRule.intersection(hasBody)
        var rectangles: [Int: Rect2I] = [:]
        for i in boxes.indices where tiedRoots.contains(root(i)) {
            rectangles[root(i)] = rectangles[root(i)]?.union(boxes[i]) ?? boxes[i]
        }
        let tied = candidates.indices.filter { tiedRoots.contains(root(retained.count + $0)) }
        return (tied, Array(rectangles.values))
    }

    /// The text block of a camera page (strict margins), before and after the join of head and foot paragraphs.
    struct StrictTextBlock: Equatable {
        /// The heaviest block grown by the blocks that share its rows (further text columns).
        var core: Rect2I
        /// ``core`` grown by the blocks of type above and below it (``textBlock(_:fine:brickWidth:brickHeight:scale:)``).
        var body: Rect2I
    }

    /// The text block of a camera page: blocks of `bitmap` closed with a `brickWidth × brickHeight` brick.
    ///
    /// The ``StrictTextBlock/core`` is the heaviest block grown by those with at least 10 % of its ink that share at
    /// least half their rows with the block so far (the ink of a block is that of the fine components its mask holds, not
    /// of all that lie in its rectangle).
    ///
    /// The ``StrictTextBlock/body`` is the core grown by the head and foot paragraphs that a blank line or two
    /// keeps apart from it (finding C4: a heading, the first lines of a page, a closing section). A block joins
    /// when (lengths at 600 dpi, times `scale`):
    /// 1. it lies above or below the core: it shares at most half its rows with it;
    /// 2. it lies in the core's columns: at least half its width is within 0.15 in of them (the facing page's bleed,
    ///    a strip of the next leaf and another column are beside them);
    /// 3. it is within 4 in of the body so far, so blocks chain (a heading, then a paragraph);
    /// 4. it looks like type (``joinsAsType(_:box:scale:)``).
    ///
    /// The nearest such block joins first, until none is left. Thin strokes (the paper's rim, printed rules) were
    /// erased before, as strict line art; a desk band, a shadow, a finger or a blot is one large piece and a
    /// cutting mat's grid is too sparse and too coarse, so none of them joins.
    static func textBlock(
        _ bitmap: borrowing BinaryBitmap, fine: [ConnectedComponent], brickWidth: Int, brickHeight: Int, scale: Double
    ) -> StrictTextBlock? {
        let closed = BinaryMorphology.closeBrick(bitmap, width: brickWidth, height: brickHeight)
        let blocks = ConnectedComponentAnalyzer.extractComponents(from: closed, connectivity: .eight)
        guard !blocks.isEmpty else { return nil }
        // The ink of a block is that of the components its own mask holds. Its rectangle holds more where the block is a
        // stroke round a corner of the page: there the ink of the text would count as the stroke's.
        var masks: [Int: BinaryBitmap] = [:]
        var mass = [Int](repeating: 0, count: blocks.count)
        for component in fine {
            if let index = coarseIndex(holding: component, in: blocks, closed: closed, masks: &masks) { mass[index] += component.pixelCount }
        }
        guard let peak = mass.max(), peak > 0, let first = mass.firstIndex(of: peak) else { return nil }
        // Grow from the heaviest block by further text columns, which share its rows.
        var core = blocks[first].boundingBox
        for index in mass.indices.sorted(by: { mass[$0] > mass[$1] }) where index != first && mass[index] * 10 >= peak {
            let b = blocks[index].boundingBox
            let rows = min(b.maxY, core.maxY) - max(b.minY, core.minY)
            if rows * 2 >= b.height { core = core.union(b) }
        }

        // The join: blocks above or below the core, in its columns, that look like type.
        let reach = Int((90.0 * scale).rounded())
        let maxGap = Int((2400.0 * scale).rounded())
        let placed = Set(blocks.indices.filter { index in
            let b = blocks[index].boundingBox
            let rows = max(0, min(b.maxY, core.maxY) - max(b.minY, core.minY))
            let across = max(0, min(b.maxX, core.maxX + reach) - max(b.minX, core.minX - reach))
            return index != first && rows * 2 <= b.height && across * 2 >= b.width
        })
        guard !placed.isEmpty else { return StrictTextBlock(core: core, body: core) }
        // The pieces of each placed block: the fine components its closed mask holds.
        var pieces = [Int: [ConnectedComponent]]()
        for component in fine where placed.contains(where: { blocks[$0].boundingBox.contains(component.seedPoint) }) {
            if let index = coarseIndex(holding: component, in: blocks, closed: closed, masks: &masks), placed.contains(index) {
                pieces[index, default: []].append(component)
            }
        }
        var joinable = placed.filter { joinsAsType(pieces[$0] ?? [], box: blocks[$0].boundingBox, scale: scale) }
        var body = core
        func gap(_ index: Int) -> Int {
            let b = blocks[index].boundingBox
            return max(0, max(b.minY - body.maxY, body.minY - b.maxY))
        }
        while let next = joinable.filter({ gap($0) <= maxGap }).min(by: { (gap($0), $0) < (gap($1), $1) }) {
            body = body.union(blocks[next].boundingBox)
            joinable.remove(next)
        }
        return StrictTextBlock(core: core, body: body)
    }

    /// Whether a block of the tall closing looks like type, by its connected components `pieces` and its `box`
    /// (lengths at 600 dpi, times `scale`): at least 6 pieces of 20 px or more, their ink-weighted median height
    /// 0.03 to 0.25 in, the largest piece at most 15 % of the ink, and the ink 8 to 60 % of the box. Text measured
    /// 36 to 122 px tall, its largest piece 0.4 to 11 % and its density 0.10 to 0.24 on the camera pages of the
    /// corpus; the grid of a cutting mat 0.27 to 0.44, 128 to 152 px and 0.05 to 0.07, a paper or desk band 0.54 to
    /// 0.62.
    static func joinsAsType(_ pieces: [ConnectedComponent], box: Rect2I, scale: Double) -> Bool {
        let minPieceInk = max(1, Int((20.0 * scale * scale).rounded()))
        guard pieces.filter({ $0.pixelCount >= minPieceInk }).count >= 6 else { return false }
        let ink = pieces.reduce(0) { $0 + $1.pixelCount }
        guard let largest = pieces.map(\.pixelCount).max(), largest * 100 <= ink * 15,
              let height = inkWeightedMedian(pieces.map { ($0.boundingBox.height, $0.pixelCount) }),
              Double(height) >= 18.0 * scale, Double(height) <= 150.0 * scale else { return false }
        let area = Double(max(1, box.width * box.height))
        return Double(ink) >= 0.08 * area && Double(ink) <= 0.60 * area
    }

    /// Whether a cluster outside the body looks like a line of type or a folio, by itself (lengths at 600 dpi, times
    /// `scale`): 0.04 to 0.30 in tall and no taller than three times its width, not touching the border of the
    /// `width × height` bitmap (within 3 px), and
    /// - wider than 0.5 in: its largest piece holds at most 30 % of its ink;
    /// - 0.25 to 0.5 in wide: at most 50 %;
    /// - narrower (a folio): its ink fills at least 25 % of its box.
    ///
    /// On a camera page the header test asks it of a cluster that passes only because the body grew, by the join
    /// of head and foot paragraphs or by marginal print: 4 % of a taller body reaches the bands of a cutting mat,
    /// the paper's edge and rim strokes at the head of a photo.
    static func looksLikeHeaderType(_ cluster: Cluster, width: Int, height: Int, scale: Double) -> Bool {
        let box = cluster.exactBounds
        let h = Double(box.height), w = Double(box.width), inch = 600.0 * scale
        guard h >= 0.04 * inch, h <= 0.30 * inch, box.height <= 3 * box.width,
              box.minX > 3, box.minY > 3, box.maxX < width - 3, box.maxY < height - 3 else { return false }
        let ink = cluster.foregroundPixels
        if w > 0.25 * inch {
            guard let largest = cluster.largestComponentPixels else { return false }
            return largest * 100 <= ink * (w > 0.5 * inch ? 30 : 50)
        }
        return Double(ink) >= 0.25 * w * h
    }

    /// Pass 2 Book-Wide Outlier Rejection:
    /// If a page's Pass 1 content box width exceeds `canonicalWidth * (1 + maxWidthExcessFraction)`, finds the
    /// horizontal band of width `allowedMaxWidth` that encloses the most foreground pixels and, if it holds at least
    /// 80 % of them, trims the clusters not wholly inside it that are not text-like (``isTextLike(_:scale:)``: a tall
    /// sliver, a thin line, one dominant component larger than a glyph, sparse line art) and that no printed rule held
    /// together with the text (below). A text-like cluster stays
    /// wherever it lies (a line longer than the block, a caption, a column of marginal numbers): losing print is
    /// worse than keeping a little junk, so the box may stay wider than the book's text block, and the page review
    /// says so. When nothing is trimmed the detection is returned unchanged.
    ///
    /// The marginal print (``DetectionResult/marginaliaBoxes``) is left out of all of it: the width tested is that
    /// of ``DetectionResult/contentBoxWithoutMarginalia``, the window is sought over the other clusters, and a
    /// marginal cluster is never trimmed. A page that keeps its side notes is not trimmed for them, and a printed
    /// bracket or rule beside its text does not go with them.
    ///
    /// Nor is what a printed rule held together with the text (``Cluster/ruleChain``: the rule with the letters
    /// touching it, what lies within the closing brick of it). Before rules were erased for the clustering it was
    /// one cluster with the text, text-like and kept; trimmed now, it would be erased and, being a sliver, not
    /// listed by the page review.
    ///
    /// A hanging mark stays only while a cluster it can hang from is still retained (`dpi` gives the reach).
    public func refineWithCanonicalWidthPrior(
        _ detection: DetectionResult,
        canonicalWidth: Int,
        maxWidthExcessFraction: Double = 0.10,
        dpi: Int = 600
    ) -> DetectionResult {
        // Marginal print (side notes, marginal numbers) is judged by its own rules: the width is that of the box
        // without it, and it is never trimmed.
        let marginal = Set(detection.marginaliaBoxes)
        let clusters = detection.retainedClusters.filter { !marginal.contains($0.exactBounds) }
        guard canonicalWidth > 0,
              let currentBox = detection.contentBoxWithoutMarginalia,
              clusters.count > 1 else {
            return detection
        }

        let allowedMaxWidth = Int((Double(canonicalWidth) * (1.0 + max(0.0, maxWidthExcessFraction))).rounded())
        guard currentBox.width > allowedMaxWidth else {
            return detection
        }

        // Collect candidate left edges from existing cluster minX and (maxX - allowedMaxWidth).
        var candidateLefts: [Int] = []
        for c in clusters {
            candidateLefts.append(c.exactBounds.minX)
            candidateLefts.append(c.exactBounds.maxX - allowedMaxWidth)
        }

        var bestMass = -1
        var bestInside: [Bool] = []
        var bestLeft = currentBox.minX

        for left in candidateLefts {
            let right = left + allowedMaxWidth
            var mass = 0
            // Clusters that lie within [left, right].
            let inside = clusters.map { $0.exactBounds.minX >= left && $0.exactBounds.maxX <= right }
            for (c, isInside) in zip(clusters, inside) where isInside { mass += c.foregroundPixels }
            if mass > bestMass || (mass == bestMass && abs(left - currentBox.minX) < abs(bestLeft - currentBox.minX)) {
                bestMass = mass
                bestInside = inside
                bestLeft = left
            }
        }

        let totalMass = clusters.reduce(0) { $0 + $1.foregroundPixels }
        // Only apply the trim if the optimal canonical-width window retains at least 80% of the page's foreground mass.
        guard bestInside.contains(true), bestMass * 100 >= totalMass * 80 else {
            return detection
        }

        let scale = Double(max(72, dpi)) / 600.0
        let trims = clusters.indices.map {
            !bestInside[$0] && clusters[$0].ruleChain != true && !Self.isTextLike(clusters[$0], scale: scale)
        }
        guard trims.contains(true) else { return detection }

        var newRejected = detection.rejectedClusters
        let trimmedBoxes = Set(clusters.indices.filter { trims[$0] }.map { clusters[$0].exactBounds })
        var retained: [Cluster] = []
        for c in detection.retainedClusters {
            if trimmedBoxes.contains(c.exactBounds) {
                newRejected.append(RejectedCluster(box: c.exactBounds, reason: .widthTrim))
            } else {
                retained.append(c)
            }
        }
        // At least one cluster inside the window is retained, so `retained` is not empty.
        let newContentBox = retained.dropFirst().reduce(retained[0].exactBounds) { $0.union($1.exactBounds) }

        return DetectionResult(
            contentBox: newContentBox,
            mainBodyBox: newContentBox,
            retainedClusters: retained,
            rejectedClusters: newRejected,
            // A mark stays while a cluster it hangs from, or whose box it meets, is still retained.
            hangingMarks: detection.hangingMarks.filter { mark in
                let lines = retained.map(\.exactBounds)
                let minSpeckSpan = max(4, Int((36.0 * scale).rounded()))
                return Self.hangs(mark, from: lines, scale: scale)
                    || lines.contains { max($0.width, $0.height) >= minSpeckSpan && $0.intersection(mark) != nil }
            },
            creaseJoinedPieces: detection.creaseJoinedPieces,
            textBlockBox: detection.textBlockBox,
            marginaliaBoxes: detection.marginaliaBoxes.filter { box in retained.contains { $0.exactBounds == box } },
            confidence: detection.confidence
        )
    }

    /// Whether the width trim must keep a cluster: it is text-like unless one of these holds (lengths at 600 dpi,
    /// times `scale`):
    /// - a tall sliver: taller than 0.35 in and at least three times as tall as wide;
    /// - a thin line: under 0.04 in thick and at least 0.5 in long;
    /// - one dominant component larger than a glyph: the largest component holds at least half the ink, and the
    ///   cluster is taller than 0.35 in or wider than 1.5 in (a rim, a crease, a thumb mark, a blot; in text no glyph
    ///   holds half of its line or block). Not applied when the largest component is unknown;
    /// - sparse line art: ink under 3 % of the bounding box, the longer side at least 0.5 in.
    /// - Parameters:
    ///   - cluster: A retained cluster.
    ///   - scale: The page's resolution divided by 600 dpi.
    static func isTextLike(_ cluster: Cluster, scale: Double) -> Bool {
        let inch = 600.0 * scale
        let w = Double(cluster.exactBounds.width), h = Double(cluster.exactBounds.height)
        if h > 0.35 * inch && h >= 3 * w { return false }
        if (h < 0.04 * inch && w >= 0.5 * inch) || (w < 0.04 * inch && h >= 0.5 * inch) { return false }
        if let largest = cluster.largestComponentPixels, largest * 2 >= cluster.foregroundPixels,
           h > 0.35 * inch || w > 1.5 * inch {
            return false
        }
        if Double(cluster.foregroundPixels) < 0.03 * w * h && max(w, h) >= 0.5 * inch { return false }
        return true
    }
}

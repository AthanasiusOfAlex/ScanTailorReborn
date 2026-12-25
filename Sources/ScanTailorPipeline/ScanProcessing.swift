import Foundation
import ScanTailorContracts
import ScanTailorCore

/// The pass-1 edits that change a page's pixels. A cached page is reused only when they match, and a page
/// whose final edits differ from the ones it was processed with is processed again.
struct HeavyPageEdits: Sendable, Equatable, Codable {
    var skewDegrees: Double?
    var disableDewarp: Bool
    var borderFallback: BorderFallbackPolicy
    /// Resolution at which the page is smoothed and thresholded (`nil` follows the book).
    var binarizeDPI: Int?

    init(_ override: PageManualOverride?) {
        skewDegrees = override?.overrideSkewDegrees
        disableDewarp = override?.disableDewarp ?? false
        borderFallback = override?.borderFallback ?? .automatic
        binarizeDPI = override?.binarizeDPI
    }

    var cacheDescription: String {
        "skew=\(skewDegrees.map { "\($0)" } ?? "auto");dewarp=\(!disableDewarp);fallback=\(borderFallback.rawValue)"
            + ";binarize=\(binarizeDPI.map { "\($0)" } ?? "book")"
    }

    /// How many times finer than the processing raster the page is thresholded (`nil` follows the book).
    func supersampling(processingDPI: Int) -> Int? {
        binarizeDPI.map { $0 > processingDPI ? 2 : 1 }
    }
}

/// Where pass 1 gets its scans: loaded one at a time, so a book never has to fit in memory as raw rasters.
struct ScanSource: Sendable {
    /// Number of scans.
    let count: Int
    /// Size of each raster in pixels, known without loading it (used for the landscape split veto).
    let sizes: [Size2I]
    /// Loads one scan, stamped at the processing DPI. The flag says whether a dithered bilevel scan may be
    /// descreened on the way.
    let load: @Sendable (Int, Bool) async throws(BookPipelineCoordinator.PipelineError) -> LoadedScan
    /// What identifies the scan's pixels for the cache (`nil` disables caching of that scan).
    let identity: @Sendable (Int) -> String?
}

/// One scan as pass 1 receives it.
struct LoadedScan: Sendable {
    let buffer: GrayscaleBuffer
    /// Set when the scan was a dithered bilevel image and its dither was turned back into gray.
    let descreen: DescreenRecord?
    /// Whether the scan is a 1-bit image: its greys come from the resampling, not from the scan. It has no flat tint to find, only dots.
    var isBilevel = false
}

/// What pass 1 is asked to do with one scan.
struct ScanJob: Sendable {
    let index: Int
    /// Stored geometry record, with any rectification or desk-mask edits merged in.
    let priorGeometry: SourcePageGeometryRecord?
    /// Split mode after the landscape veto and any `split` edit.
    var splitMode: PageSplitMode
    /// An exact cut position from the adjustments file.
    let splitX: AdjustmentLength?
    /// The pixel-changing edits for each half the scan may produce.
    var edits: [PageSide: HeavyPageEdits]
    /// The part of the scan that is a cover to be drawn whole (``BookEnds/covers(grounds:sizes:firstScan:lastScan:tolerance:)``,
    /// when covers are kept): that page is taken from the scan as it came (not rectified, desk-masked or cropped) and
    /// not cut to a content box. A whole cover's scan skips those steps; a half cover's scan goes through them for the
    /// page beside it.
    var cover: BookEnds.CoverPart? = nil

    func edits(for side: PageSide) -> HeavyPageEdits { edits[side] ?? HeavyPageEdits(nil) }

    /// Whether the page on `side` of this scan is the cover to draw whole.
    func drawsWhole(_ side: PageSide) -> Bool {
        switch (cover, side) {
        case (.whole?, _), (.left?, .leftVerso), (.right?, .rightRecto): return true
        default: return false
        }
    }

    /// Everything scan-level that the result depends on, for the cache key.
    var cacheDescription: String {
        var parts = ["scan=\(index)", "split=\(splitMode)", "splitX=\(splitX?.description ?? "-")"]
        if let cover { parts.append("cover=\(cover.rawValue)") }
        if let prior = priorGeometry, let override = prior.manualOverride {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let json = (try? encoder.encode(override)).map { String(decoding: $0, as: UTF8.self) } ?? "?"
            parts.append("geometry=\(json)@\(prior.rasterSize.width)x\(prior.rasterSize.height)")
        }
        return parts.joined(separator: ";")
    }
}

/// The scan-level part of a pass-1 result.
struct ScanHeader: Sendable, Codable {
    var geometry: SourcePageGeometryRecord
    var split: PageSplitDecision
    var sides: [PageSide]
    /// The ground of the source scan, for the cover test (`nil` in headers cached before it was measured).
    var ground: SheetGround?

    init(geometry: SourcePageGeometryRecord, split: PageSplitDecision, sides: [PageSide], ground: SheetGround? = nil) {
        self.geometry = geometry
        self.split = split
        self.sides = sides
        self.ground = ground
    }

    private enum CodingKeys: String, CodingKey { case geometry, split, sides, ground }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        geometry = try c.decode(SourcePageGeometryRecord.self, forKey: .geometry)
        split = try c.decode(PageSplitDecision.self, forKey: .split)
        sides = try c.decode([PageSide].self, forKey: .sides)
        ground = try c.decodeIfPresent(SheetGround.self, forKey: .ground)
    }
}

/// One cleaned page (half of a spread, or a whole scan) as pass 1 leaves it, before any content-box edit.
struct SliceOutcome: Sendable, Codable {
    let side: PageSide
    /// The edits it was processed with.
    let edits: HeavyPageEdits
    let skewEstimate: SkewEstimate
    let appliedSkewDegrees: Double
    let dewarpApplied: Bool
    let dewarpVerticalSagPixels: Double
    /// Peak excursion of the depth profile over the range of u the traced lines cover, in pixels.
    let dewarpCoveredSagPixels: Double
    let dewarpResidualRMSPixels: Double
    var tracedLines: [PolyLine2D]
    var cleaned: BinaryBitmap
    let borderFallback: MacroBorderResult?
    /// Automatic content-box detection.
    var detection: ContentBoxDetector.DetectionResult
    var inkDensity: Double
    /// Whether the blank check found the page empty (`nil` when it was not checked: enough ink, or pruning off).
    var isBlank: Bool?
    /// Whether the page is a cover drawn whole: not deskewed, and its content box is the whole bitmap.
    var drawnWhole: Bool = false
    /// What the blank check found on a low-ink page (`nil` when it was not checked: enough ink).
    var blankEvidence: BlankEvidence? = nil
    /// The blank check's OCR threw, so the verdict came from the evidence alone (review B D3).
    var ocrFailed: Bool = false
    /// How dark the ink near the foot is in the scan (`nil` for a 1-bit scan, a cover drawn whole, and in
    /// results cached before it was measured). Dropped once the book's light marks are known.
    var edgeGrey: EdgeInkGrey? = nil
    /// The ink at the foot of the scan before it was turned (as ``edgeGrey``: there and dropped with it).
    var scanFoot: ScanFoot? = nil
    /// The ink that fills small openings of the type (`nil` on a cover drawn whole).
    var fillings: PageFillings? = nil
    /// The flat printed tints of the page (`nil` when it has none, or they are not looked for). Their pixels are black
    /// in ``cleaned``, so that everything that measures the page takes them for print; the screen is drawn last.
    var tint: TintLayer? = nil
    /// Tints found on the page and left as the threshold leaves them (`nil` when there are none).
    var undrawnTints: [Rect2I]? = nil
    /// Flat grey areas that may be no tint, or whose print dots would bury; never drawn (`nil` when there are none).
    var doubtfulTints: [Rect2I]? = nil
    /// A cover drawn as a picture in dots (`--tint halftone`), the size of ``cleaned``. It is what the output shows;
    /// ``cleaned`` stays the page that is measured and read.
    var picture: BinaryBitmap? = nil

    private enum CodingKeys: String, CodingKey {
        case side, edits, skewEstimate, appliedSkewDegrees, dewarpApplied, dewarpVerticalSagPixels
        case dewarpCoveredSagPixels, dewarpResidualRMSPixels, tracedLines, cleaned, borderFallback, detection, inkDensity, isBlank
        case drawnWhole, blankEvidence, ocrFailed, edgeGrey, scanFoot, fillings, tintRegions, tintMask, picture, undrawnTints, doubtfulTints
    }

    init(
        side: PageSide, edits: HeavyPageEdits, skewEstimate: SkewEstimate, appliedSkewDegrees: Double,
        dewarpApplied: Bool, dewarpVerticalSagPixels: Double, dewarpCoveredSagPixels: Double,
        dewarpResidualRMSPixels: Double,
        tracedLines: [PolyLine2D], cleaned: BinaryBitmap, borderFallback: MacroBorderResult?,
        detection: ContentBoxDetector.DetectionResult, inkDensity: Double, isBlank: Bool?
    ) {
        self.side = side
        self.edits = edits
        self.skewEstimate = skewEstimate
        self.appliedSkewDegrees = appliedSkewDegrees
        self.dewarpApplied = dewarpApplied
        self.dewarpVerticalSagPixels = dewarpVerticalSagPixels
        self.dewarpCoveredSagPixels = dewarpCoveredSagPixels
        self.dewarpResidualRMSPixels = dewarpResidualRMSPixels
        self.tracedLines = tracedLines
        self.cleaned = cleaned
        self.borderFallback = borderFallback
        self.detection = detection
        self.inkDensity = inkDensity
        self.isBlank = isBlank
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        side = try c.decode(PageSide.self, forKey: .side)
        edits = try c.decode(HeavyPageEdits.self, forKey: .edits)
        skewEstimate = try c.decode(SkewEstimate.self, forKey: .skewEstimate)
        appliedSkewDegrees = try c.decode(Double.self, forKey: .appliedSkewDegrees)
        dewarpApplied = try c.decode(Bool.self, forKey: .dewarpApplied)
        dewarpVerticalSagPixels = try c.decode(Double.self, forKey: .dewarpVerticalSagPixels)
        dewarpCoveredSagPixels = try c.decodeIfPresent(Double.self, forKey: .dewarpCoveredSagPixels) ?? 0
        dewarpResidualRMSPixels = try c.decode(Double.self, forKey: .dewarpResidualRMSPixels)
        tracedLines = try c.decode([PolyLine2D].self, forKey: .tracedLines)
        guard let bitmap = try c.decode(CachedBitmap.self, forKey: .cleaned).bitmap else {
            throw DecodingError.dataCorruptedError(forKey: .cleaned, in: c, debugDescription: "bitmap size mismatch")
        }
        cleaned = bitmap
        borderFallback = try c.decodeIfPresent(MacroBorderResult.self, forKey: .borderFallback)
        detection = try c.decode(ContentBoxDetector.DetectionResult.self, forKey: .detection)
        inkDensity = try c.decode(Double.self, forKey: .inkDensity)
        isBlank = try c.decodeIfPresent(Bool.self, forKey: .isBlank)
        drawnWhole = try c.decodeIfPresent(Bool.self, forKey: .drawnWhole) ?? false
        blankEvidence = try c.decodeIfPresent(BlankEvidence.self, forKey: .blankEvidence)
        ocrFailed = try c.decodeIfPresent(Bool.self, forKey: .ocrFailed) ?? false
        edgeGrey = try c.decodeIfPresent(EdgeInkGrey.self, forKey: .edgeGrey)
        scanFoot = try c.decodeIfPresent(ScanFoot.self, forKey: .scanFoot)
        fillings = try c.decodeIfPresent(PageFillings.self, forKey: .fillings)
        if let regions = try c.decodeIfPresent([TintRegion].self, forKey: .tintRegions) {
            guard let mask = try c.decode(CachedBitmap.self, forKey: .tintMask).bitmap else {
                throw DecodingError.dataCorruptedError(forKey: .tintMask, in: c, debugDescription: "bitmap size mismatch")
            }
            tint = TintLayer(regions: regions, mask: mask)
        }
        undrawnTints = try c.decodeIfPresent([Rect2I].self, forKey: .undrawnTints)
        doubtfulTints = try c.decodeIfPresent([Rect2I].self, forKey: .doubtfulTints)
        if let stored = try c.decodeIfPresent(CachedBitmap.self, forKey: .picture) {
            guard let bitmap = stored.bitmap else {
                throw DecodingError.dataCorruptedError(forKey: .picture, in: c, debugDescription: "bitmap size mismatch")
            }
            picture = bitmap
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(side, forKey: .side)
        try c.encode(edits, forKey: .edits)
        try c.encode(skewEstimate, forKey: .skewEstimate)
        try c.encode(appliedSkewDegrees, forKey: .appliedSkewDegrees)
        try c.encode(dewarpApplied, forKey: .dewarpApplied)
        try c.encode(dewarpVerticalSagPixels, forKey: .dewarpVerticalSagPixels)
        try c.encode(dewarpCoveredSagPixels, forKey: .dewarpCoveredSagPixels)
        try c.encode(dewarpResidualRMSPixels, forKey: .dewarpResidualRMSPixels)
        try c.encode(tracedLines, forKey: .tracedLines)
        try c.encode(CachedBitmap(cleaned), forKey: .cleaned)
        try c.encodeIfPresent(borderFallback, forKey: .borderFallback)
        try c.encode(detection, forKey: .detection)
        try c.encode(inkDensity, forKey: .inkDensity)
        try c.encodeIfPresent(isBlank, forKey: .isBlank)
        try c.encode(drawnWhole, forKey: .drawnWhole)
        try c.encodeIfPresent(blankEvidence, forKey: .blankEvidence)
        if ocrFailed { try c.encode(ocrFailed, forKey: .ocrFailed) }
        try c.encodeIfPresent(edgeGrey, forKey: .edgeGrey)
        try c.encodeIfPresent(scanFoot, forKey: .scanFoot)
        try c.encodeIfPresent(fillings, forKey: .fillings)
        if let tint {
            try c.encode(tint.regions, forKey: .tintRegions)
            try c.encode(CachedBitmap(tint.mask), forKey: .tintMask)
        }
        try c.encodeIfPresent(undrawnTints, forKey: .undrawnTints)
        try c.encodeIfPresent(doubtfulTints, forKey: .doubtfulTints)
        if let picture { try c.encode(CachedBitmap(picture), forKey: .picture) }
    }
}

/// Pass 1 of one scan.
struct ScanResult: Sendable {
    var header: ScanHeader
    var slices: [SliceOutcome]
    /// Whether every part came from the cache.
    var reused: Bool
    var clock: StageClock
}

/// A kept page of pass 1 with its output number (assigned in scan order after the parallel jobs).
struct NumberedPage {
    let sourceIndex: Int
    let sliceIndex: Int
    let outputIndex: Int
    let bookSide: MarginHarmonizer.PageSide
    let manualOverride: PageManualOverride?
}

/// One page of pass 3 after rendering and recognition.
struct RenderedPage: Sendable {
    var bitmap: BinaryBitmap? = nil
    var observations: [RecognizedTextObservation] = []
    var ocrReused = false
    /// `false` when a part of the OCR engine failed on the page.
    var ocrComplete = true
    var glyphMetrics: FontScaleAnalyzer.PageGlyphMetrics? = nil
    var clock = StageClock()
}

/// The tools and settings shared by every pass-1 job of a run.
struct Pass1Context: Sendable {
    let binarizer: AdaptiveBinarizer
    let cleaner: BorderAndSpeckleCleaner
    let tracer: TextLineTracer
    let dewarpSolver: CylindricalDewarpSolver
    let contentDetector: ContentBoxDetector
    let fontScaleAnalyzer: FontScaleAnalyzer
    let accelerator: any ComputeAccelerator
    let ocrEngine: (any OCREngine)?
    let cache: PipelineCache?
    /// Hash of every setting pass 1 depends on (see ``BookPipelineCoordinator/pass1Fingerprint(effectivePageSize:accelerator:ocrEngine:)``).
    let fingerprint: String
    let effectivePageSize: PhysicalSizeSpec?
    let minSagPixels: Double
    let gutterTrimWidth: Int
}

extension BookPipelineCoordinator {
    /// Every setting the cleaned pages of pass 1 depend on, as one hashed string.
    func pass1Fingerprint(
        effectivePageSize: PhysicalSizeSpec?,
        accelerator: any ComputeAccelerator,
        ocrEngine: (any OCREngine)?
    ) -> String {
        let c = configuration
        var hasher = KeyHasher()
        for part in [
            "dpi=\(c.processingDPI);out=\(c.outputDPI);gutter=\(c.gutterTrimWidth)",
            "blank=\(c.blankPageInkDensityThreshold);blankCheck=glyphLines+marks+figures+rules+leafEdges;ground=grid",
            "dewarp=\(c.enableDewarp);sag=\(c.minDewarpSagPixelsAt600DPI);heldBeyondLines=1",
            String(reflecting: c.binarizerConfiguration),
            String(reflecting: c.cleanerConfiguration),
            String(reflecting: c.contentDetectorConfiguration),
            "detection=columnProfile+turnedWords+typeInsideBox;fillings=3",
            String(reflecting: c.fontScaleConfiguration),
            "rectify=\(c.enablePerspectiveRectification);flatCopy=1",
            String(reflecting: c.quadDetectorConfiguration),
            String(reflecting: c.rectifierConfiguration),
            "deskMask=\(c.enableDeskMasking);descreen=\(c.enableDescreen);bilevel=marksOfType;edgeGrey=foot;scanFoot=1",
            String(reflecting: c.deskMaskerConfiguration),
            "tint=\(c.tint.rawValue);tintRules=3",
            "fallback=\(c.enableBorderFallback);marginal=\(c.borderFallbackMarginalConfidence);depth=sustained",
            "pageSize=\(String(reflecting: effectivePageSize))",
            "accelerator=\(String(reflecting: type(of: accelerator)))",
            "ocr=\(ocrEngine?.cacheIdentity ?? "none");languages=\(c.ocrLanguages)",
        ] {
            hasher.add(part)
        }
        return hasher.hex
    }

    /// Runs pass 1 on one scan, reusing cached results where the cache has them.
    func processScan(_ job: ScanJob, source: ScanSource, context: Pass1Context) async throws(PipelineError) -> ScanResult {
        var clock = StageClock()
        let cache = context.cache
        let scanKey: String? = cache.flatMap { cache in
            source.identity(job.index).map { cache.key("scan", [context.fingerprint, $0, job.cacheDescription]) }
        }
        func sliceKey(_ side: PageSide) -> String? {
            scanKey.flatMap { key in cache?.key("slice", [key, side.rawValue, job.edits(for: side).cacheDescription]) }
        }

        // Everything from the cache: the scan is not even loaded.
        if let cache, let scanKey, let header = clock.measure("pass1.cacheRead", { cache.load(ScanHeader.self, kind: "scan", key: scanKey) }) {
            var slices: [SliceOutcome] = []
            for side in header.sides {
                guard let key = sliceKey(side),
                      let slice = clock.measure("pass1.cacheRead", { cache.load(SliceOutcome.self, kind: "slice", key: key) }),
                      slice.side == side, slice.edits == job.edits(for: side)
                else { break }
                slices.append(slice)
            }
            if slices.count == header.sides.count {
                return ScanResult(header: header, slices: slices, reused: true, clock: clock)
            }
        }

        let start = ContinuousClock.now
        let allowDescreen = configuration.enableDescreen && job.priorGeometry?.manualOverride?.disableDescreen != true
        let loaded = try await source.load(job.index, allowDescreen)
        let unrectified = loaded.buffer
        clock.add("pass1.rasterize", ContinuousClock.now - start)
        // The ground of the scan as it came, for the cover test after pass 1.
        let ground = clock.measure("pass1.ground") { SheetGround.measure(unrectified) }

        var rawScan: GrayscaleBuffer
        var geometry: SourcePageGeometryRecord
        let rectified: GrayscaleBuffer
        if job.cover == .whole {
            // A cover drawn whole: the scan as it came. The paper-quad, desk and camera steps would take its dark or
            // printed ground for desk and cut it to fragments (finding C5). A cover that is half of a spread leaves
            // these steps to the scan, for the page beside it (review A3); only the cover half is taken as it came.
            rectified = unrectified
            rawScan = unrectified
            geometry = SourcePageGeometryRecord(
                sourcePageIndex: job.index,
                rasterSize: Size2I(width: unrectified.width, height: unrectified.height),
                detection: nil,
                rectified: false,
                plan: nil
            )
            geometry.manualOverride = job.priorGeometry?.manualOverride
        } else {
            // 0a. Document quadrangle detection & perspective rectification (desk excision).
            let rectification = clock.measure("pass1.rectify") {
                rectifySourcePage(unrectified, sourcePageIndex: job.index, priorRecord: job.priorGeometry, targetPageSize: context.effectivePageSize)
            }
            rectified = rectification.0
            // 0b. Residual desk/background masking.
            (rawScan, geometry) = clock.measure("pass1.deskMask") { maskDeskOfSourcePage(rectified, record: rectification.1) }
        }
        geometry.descreen = loaded.descreen
        // 0b'. Paper in a dark surround (a camera photo or a flat copy): crop to the paper outline, traced on the
        //      photo before masking painted the desk over. Evenly lit paper with a straight-edged candidate is a
        //      flat copy, not a camera photo; its crop reaches 0.02 in past the top and bottom paper edges.
        let cameraOutline = geometry.hasDarkSurround
            ? clock.measure("pass1.cameraOutline") { CameraGutterLocator.Outline(photo: rectified) }
            : nil
        if let cameraOutline {
            geometry.illuminationSpread = cameraOutline.illuminationSpread
            geometry.isFlatCopy = SourcePageGeometryRecord.isFlatCopy(
                illuminationSpread: geometry.illuminationSpread, quadConfidence: geometry.detection?.confidence
            )
        }
        let edgeGrowth = geometry.isFlatCopy ? 0.02 : 0
        if let cameraOutline, let (cropped, result) = clock.measure("pass1.cameraOutline", {
            CameraPaperMasker.mask(rawScan, outline: cameraOutline, edgeGrowthInches: edgeGrowth)
        }), !Self.paperOutlineMissesAPage(result, scanWidth: rawScan.width, scanHeight: rawScan.height) {
            rawScan = cropped
            geometry.cameraPaperMask = result
        }

        // 0c. Spread split.
        let (splitDecision, splitSlices) = clock.measure("pass1.split") { () -> (PageSplitDecision, [SplitPageSlice]) in
            let decision: PageSplitDecision
            if let splitX = job.splitX {
                // An exact cut from the adjustments file: a straight vertical line at the requested position.
                let centerX = AdjustmentResolver.splitCenter(splitX, width: rawScan.width, dpi: configuration.processingDPI)
                decision = PageSplitDecision(
                    layoutType: .twoPageSpread,
                    splitLine: GutterSplitLine(centerX: centerX, normalizedCenterX: centerX / Double(max(1, rawScan.width))),
                    confidence: 1.0
                )
            } else if let cameraOutline,
                      let camera = PageSplitEstimator.estimateCameraSplit(outline: cameraOutline, mode: job.splitMode) {
                // A camera photo: cut at the fold of the paper outline.
                decision = camera
            } else {
                decision = PageSplitEstimator.estimateSplit(in: rawScan, mode: job.splitMode)
            }
            return (decision, PageSplitEstimator.split(rawScan, using: decision, gutterTrimWidth: context.gutterTrimWidth))
        }
        var slices = splitSlices
        if let part = job.cover, part != .whole, slices.count == 2 {
            // The cover half of a spread, from the scan as it came (review A3): the scan was rectified, masked, cropped
            // and split as it would be without the cover, so the page beside it is unchanged. The cut is the scan's
            // own where the frame is the same; where the scan was rectified, the scan's cut mapped back onto the scan
            // as it came (a straight line stays straight), so that no strip of the cover by the fold is in no page
            // (review B F3). Only without a plan, which does not happen, the middle of the scan.
            let side: PageSide = part == .left ? .leftVerso : .rightRecto
            let sameFrame = !geometry.rectified && rawScan.width == unrectified.width && rawScan.height == unrectified.height
            let decision = sameFrame ? splitDecision : (geometry.plan.flatMap {
                Self.coverCut(splitDecision, rectifiedToSource: $0.rectifiedToSource,
                              rectifiedSize: Size2I(width: rawScan.width, height: rawScan.height),
                              sourceSize: Size2I(width: unrectified.width, height: unrectified.height))
            } ?? PageSplitDecision(
                layoutType: .twoPageSpread,
                splitLine: GutterSplitLine(centerX: Double(unrectified.width) / 2, normalizedCenterX: 0.5),
                confidence: splitDecision.confidence
            ))
            if let whole = PageSplitEstimator.split(unrectified, using: decision, gutterTrimWidth: context.gutterTrimWidth).first(where: { $0.side == side }),
               let k = slices.firstIndex(where: { $0.side == side }) {
                slices[k] = whole
            }
        }
        let header = ScanHeader(geometry: geometry, split: splitDecision, sides: slices.map(\.side), ground: ground)
        if let cache, let scanKey { clock.measure("pass1.cacheWrite") { cache.store(header, kind: "scan", key: scanKey) } }

        var outcomes: [SliceOutcome] = []
        outcomes.reserveCapacity(slices.count)
        for slice in slices {
            let key = sliceKey(slice.side)
            if let cache, let key,
               let stored = clock.measure("pass1.cacheRead", { cache.load(SliceOutcome.self, kind: "slice", key: key) }),
               stored.side == slice.side, stored.edits == job.edits(for: slice.side) {
                outcomes.append(stored)
                continue
            }
            let outcome = try await processSlice(
                slice.buffer,
                side: slice.side,
                edits: job.edits(for: slice.side),
                geometry: geometry,
                drawWhole: job.drawsWhole(slice.side),
                measuresGrey: !loaded.isBilevel,
                findsTints: !loaded.isBilevel,
                context: context,
                clock: &clock
            )
            if let cache, let key { clock.measure("pass1.cacheWrite") { cache.store(outcome, kind: "slice", key: key) } }
            outcomes.append(outcome)
        }
        return ScanResult(header: header, slices: outcomes, reused: false, clock: clock)
    }

    /// The cut of a rectified spread scan, `decision`, mapped back onto the scan as it came: the line through the
    /// images of its top and bottom ends under `rectifiedToSource` (review B F3). `nil` when the decision has no line
    /// or the line cannot be mapped (a degenerate plan).
    static func coverCut(
        _ decision: PageSplitDecision, rectifiedToSource: Homography2D, rectifiedSize: Size2I, sourceSize: Size2I
    ) -> PageSplitDecision? {
        guard let line = decision.splitLine, rectifiedSize.height > 0, sourceSize.width > 0 else { return nil }
        let h = Double(rectifiedSize.height)
        guard let top = rectifiedToSource.transform(Point2D(x: line.x(atY: 0, height: rectifiedSize.height), y: 0)),
              let bottom = rectifiedToSource.transform(Point2D(x: line.x(atY: h, height: rectifiedSize.height), y: h)),
              abs(bottom.y - top.y) > 1 else { return nil }
        let slope = (bottom.x - top.x) / (bottom.y - top.y)   // dx/dy in the scan as it came
        let centerX = top.x + slope * (Double(sourceSize.height) / 2 - top.y)
        guard centerX.isFinite else { return nil }
        return PageSplitDecision(
            layoutType: .twoPageSpread,
            splitLine: GutterSplitLine(
                centerX: centerX, normalizedCenterX: centerX / Double(sourceSize.width),
                tiltDegrees: atan(-slope) * 180 / .pi, isDarkCrease: line.isDarkCrease
            ),
            confidence: decision.confidence
        )
    }

    /// Deskews, binarizes, cleans, dewarps and measures one page, and checks whether it is blank.
    private func processSlice(
        _ buffer: GrayscaleBuffer,
        side: PageSide,
        edits: HeavyPageEdits,
        geometry: SourcePageGeometryRecord,
        drawWhole: Bool = false,
        measuresGrey: Bool = true,
        findsTints: Bool = false,
        context: Pass1Context,
        clock: inout StageClock
    ) async throws(PipelineError) -> SliceOutcome {
        let accelerator = context.accelerator
        if drawWhole {
            return clock.measure("pass1.cover") { wholeCover(buffer, side: side, edits: edits, asPicture: findsTints && configuration.tint == .halftone, context: context) }
        }

        // 1a. Multi-scale deskew.
        let skewEstimate = clock.measure("pass1.deskew") { SkewEstimator.estimateSkew(in: buffer) }
        let appliedSkew = edits.skewDegrees ?? skewEstimate.angleDegrees
        let deskewedGray = clock.measure("pass1.deskew") { SkewEstimator.deskew(buffer, by: appliedSkew, accelerator: accelerator) }

        // 1b. Binarize for text-line tracing and possible 3D cubic-sheet dewarping.
        let supersampling = edits.supersampling(processingDPI: configuration.processingDPI)
        let trace = ThresholdTrace()
        let initialBinary = clock.measure("pass1.binarize") {
            context.binarizer.binarize(deskewedGray, accelerator: accelerator, supersampling: supersampling, trace: trace)
        }
        let fallbackContext = configuration.enableBorderFallback
            ? geometry.borderFallbackContext(
                splitSide: side,
                policy: edits.borderFallback,
                marginalConfidence: configuration.borderFallbackMarginalConfidence
            )
            : nil
        let (initialCleaned, initialFallback) = clock.measure("pass1.clean") { context.cleaner.clean(initialBinary, fallback: fallbackContext) }
        var borderFallbackResult = initialFallback

        let tracedLines = clock.measure("pass1.trace") { context.tracer.traceLines(in: initialCleaned) }
        let pageSize = Size2I(width: deskewedGray.width, height: deskewedGray.height)

        var finalCleaned = initialCleaned
        var finalGray = deskewedGray
        var dewarpApplied = false
        var verticalSagPixels = 0.0
        var coveredSagPixels = 0.0
        var residualRMS = 0.0

        if configuration.enableDewarp && !edits.disableDewarp {
            let solution = clock.measure("pass1.dewarp") { context.dewarpSolver.solve(pageSize: pageSize, lines: tracedLines) }
            if let model = solution.model {
                residualRMS = model.residualRMSPixels
                coveredSagPixels = model.coveredSagPixels
                // Peak vertical excursion across u in [-0.85, 0.85] of the unclamped profile: the gate. (The warp holds the
                // profile flat beyond the range the traced lines cover; see `SurfaceModel.clampedDepthProfile`.)
                var minZ = 0.0
                var maxZ = 0.0
                for step in -17...17 {
                    let z = model.depthProfile(u: Double(step) * 0.05)
                    if z < minZ { minZ = z }
                    if z > maxZ { maxZ = z }
                }
                verticalSagPixels = (maxZ - minZ) * model.halfHeight

                if verticalSagPixels >= context.minSagPixels {
                    let dewarpedGray = clock.measure("pass1.dewarp") {
                        accelerator.meshWarp(deskewedGray, displacementGrid: solution.grid, outputSize: pageSize)
                    }
                    let glyphScale = context.fontScaleAnalyzer.analyzePage(
                        in: initialCleaned,
                        declaredDPI: deskewedGray.dpi,
                        ocrObservations: []
                    ).map { BackgroundNormalizer.GlyphScale(metrics: $0) }
                    let dewarpedBinary = clock.measure("pass1.binarize") {
                        context.binarizer.binarize(dewarpedGray, accelerator: accelerator, glyphScale: glyphScale, supersampling: supersampling, trace: trace)
                    }
                    let (dewarpedCleaned, dewarpedFallback) = clock.measure("pass1.clean") {
                        context.cleaner.clean(dewarpedBinary, fallback: fallbackContext)
                    }
                    finalCleaned = dewarpedCleaned
                    finalGray = dewarpedGray
                    borderFallbackResult = dewarpedFallback
                    dewarpApplied = true
                }
            }
        }

        // 1b'. Flat printed tints, which the threshold leaves white.
        let (tint, undrawnTints, doubtfulTints) = findsTints ? clock.measure("pass1.tint") {
            applyTints(to: &finalCleaned, page: finalGray)
        } : (nil, [], [])

        let measured = await measureCleanedPage(finalCleaned, tint: tint, side: side, geometry: geometry, context: context, clock: &clock)
        // 1e. The ink that fills the small openings of the type. Whether it is taken away is decided for the whole book.
        let type = tint.map { finalCleaned.subtracting($0.mask) } ?? finalCleaned   // a tint is no type, nor a light mark
        let fillings = clock.measure("pass1.fillings") {
            CounterOpener.fillings(of: type, trace: trace, accelerator: accelerator)
                .flatMap { PageFillings($0.ink, found: $0.found, strokeWidth: trace.strokeWidth) }
        }

        var outcome = SliceOutcome(
            side: side,
            edits: edits,
            skewEstimate: skewEstimate,
            appliedSkewDegrees: appliedSkew,
            dewarpApplied: dewarpApplied,
            dewarpVerticalSagPixels: verticalSagPixels,
            dewarpCoveredSagPixels: coveredSagPixels,
            dewarpResidualRMSPixels: residualRMS,
            tracedLines: tracedLines,
            cleaned: finalCleaned,
            borderFallback: borderFallbackResult,
            detection: measured.detection,
            inkDensity: measured.inkDensity,
            isBlank: measured.isBlank
        )
        outcome.blankEvidence = measured.blankEvidence
        outcome.ocrFailed = measured.ocrFailed
        if measuresGrey {
            outcome.edgeGrey = clock.measure("pass1.edgeGrey") {
                EdgeInkGrey.measure(type, gray: finalGray, dpi: configuration.processingDPI)
            }
            outcome.scanFoot = clock.measure("pass1.edgeGrey") { ScanFoot.measure(buffer, dpi: configuration.processingDPI) }
        }
        outcome.fillings = fillings
        outcome.tint = tint
        outcome.undrawnTints = undrawnTints.isEmpty ? nil : undrawnTints
        outcome.doubtfulTints = doubtfulTints.isEmpty ? nil : doubtfulTints
        return outcome
    }

    /// Finds the tints of `page` and draws them black in `cleaned`, its cleaned bitmap; the scribble that the threshold
    /// made of their grain goes. With ``TintRendering/solid`` a tint that holds print is left as it was, and with
    /// ``TintRendering/off`` every one: `undrawn` holds their bounds. `doubtful` holds those of flat grey areas that no
    /// setting draws.
    func applyTints(
        to cleaned: inout BinaryBitmap, page: borrowing GrayscaleBuffer
    ) -> (drawn: TintLayer?, undrawn: [Rect2I], doubtful: [Rect2I]) {
        let detector = TintDetector()
        var found = detector.search(in: page, ink: cleaned)
        let doubtful = found.doubtful
        guard configuration.tint != .off else { return (nil, found.layer.regions.map(\.box), doubtful) }
        var undrawn: [Rect2I] = []
        if configuration.tint == .solid {
            undrawn = found.layer.regions.filter(\.holdsPrint).map(\.box)
            if !undrawn.isEmpty { found = detector.search(in: page, ink: cleaned, keepingTintsWithPrint: false) }
        }
        guard !found.layer.regions.isEmpty else { return (nil, undrawn, doubtful) }
        cleaned = found.print
        cleaned.formBitwiseOr(found.layer.mask)
        return (found.layer, undrawn, doubtful)
    }

    /// What pass 1 measures on a cleaned page.
    struct PageMeasurement {
        var detection: ContentBoxDetector.DetectionResult
        var inkDensity: Double
        var isBlank: Bool?
        var blankEvidence: BlankEvidence?
        var ocrFailed: Bool
    }

    /// Whether the page holds a bar of leaf edges and beside it nothing but a few specks.
    ///
    /// A bar of leaf edges is what the detector left out as a page-edge stack (`edgeStack`), or a cluster in the outer quarter of the page's width, at least three quarters of its height
    /// tall, of 20 pieces or more that are thin upright strokes (at most 0.03 in wide, ten times taller, by the
    /// ink-weighted medians). A few specks: every connected piece shorter than the smallest figure of type
    /// (``BlankEvidence/figureMinimumInches``) both ways, and all of them together at most 0.01 % of the page (long.2015
    /// p23: four pieces, 0.0005 %; the dots of a drawing are more).
    static func holdsOnlyLeafEdges(_ cleaned: BinaryBitmap, detection: ContentBoxDetector.DetectionResult, dpi: Int) -> Bool {
        let inch = Double(max(1, dpi))
        let clusters = (detection.retainedClusters + detection.rejectedClusters.compactMap(\.cluster)).filter { cluster in
            guard let pieces = cluster.pieceCount, let width = cluster.pieceWidth, let height = cluster.pieceHeight else { return false }
            let box = cluster.exactBounds
            return 4 * box.height >= 3 * cleaned.height && (4 * box.maxX <= cleaned.width || 4 * box.minX >= 3 * cleaned.width)
                && pieces >= 20 && Double(width) <= 0.03 * inch && height >= 10 * width
        }
        let bars = clusters.map(\.exactBounds) + detection.rejectedClusters.filter { $0.reason == .edgeStack }.map(\.box)
        guard !bars.isEmpty else { return false }
        var beside = cleaned
        for bar in bars { beside.clear(bar) }
        guard beside.countBlackPixels() * 10_000 <= cleaned.width * cleaned.height else { return false }
        return ConnectedComponentAnalyzer.extractComponents(from: beside).allSatisfy {
            Double(max($0.boundingBox.width, $0.boundingBox.height)) < BlankEvidence.figureMinimumInches * inch
        }
    }

    /// The content box and the blank check of one cleaned page. Tints count as print: the content box holds
    /// them, and the page is not blank. The page is measured without its large ones, for a black mass changes what is
    /// kept beside it (the cover sheet of boyle.1978); a small one stays, for it holds its neighbour (the squares
    /// between a folio and the text in long.2015, without which the folio stands alone and is left out).
    func measureCleanedPage(
        _ cleaned: BinaryBitmap, tint: TintLayer?, side: PageSide, geometry: SourcePageGeometryRecord, context: Pass1Context,
        clock: inout StageClock
    ) async -> PageMeasurement {
        guard let tint else { return await measureCleanedPage(cleaned, side: side, geometry: geometry, context: context, clock: &clock) }
        // The ink, the blank check and the evidence for it are those of the print alone.
        let print = cleaned.subtracting(tint.mask)
        var measured = await measureCleanedPage(print, side: side, geometry: geometry, context: context, clock: &clock)
        if measured.isBlank == true, tint.mask.countBlackPixels() > 0 { measured.isBlank = false }

        let isLarge = { (region: TintRegion) in 4 * max(region.box.width, region.box.height) > configuration.processingDPI }   // 0.25 in
        func clusters(_ regions: [TintRegion]) -> [ContentBoxDetector.Cluster] {
            regions.compactMap { region in
                let left = tint.mask.cropped(to: region.box).countBlackPixels()   // none where it was erased by hand
                return left > 0 ? ContentBoxDetector.Cluster(exactBounds: region.box, foregroundPixels: left) : nil
            }
        }
        let small = clusters(tint.regions.filter { !isLarge($0) })
        if !small.isEmpty {
            var withSmall = print
            for region in tint.regions where !isLarge(region) {
                withSmall.blit(from: tint.mask.cropped(to: region.box), at: Point2I(x: region.box.minX, y: region.box.minY), blendMode: .or)
            }
            let detection = clock.measure("pass1.contentBox") { detectContent(in: withSmall, side: side, geometry: geometry, context: context) }
            measured.detection = Self.joined(measured.detection, withTints: detection, tints: small)
        }
        measured.detection = measured.detection.adding(tints: clusters(tint.regions.filter(isLarge)))
        return measured
    }

    /// The detection of a page with small tints on it, from the one made on its print alone and the one that saw the tints
    /// black. Black squares may hold their neighbours, but they may cost the page no print: a column of them can pass for
    /// a stamp turned 90 degrees, which takes the figures in its column along. Then what was kept without them stays.
    static func joined(
        _ print: ContentBoxDetector.DetectionResult, withTints seen: ContentBoxDetector.DetectionResult, tints: [ContentBoxDetector.Cluster]
    ) -> ContentBoxDetector.DetectionResult {
        func holds(_ box: Rect2I?, _ cluster: ContentBoxDetector.Cluster) -> Bool { box.map { $0.union(cluster.exactBounds) == $0 } ?? false }
        if (print.retainedClusters + tints).allSatisfy({ holds(seen.contentBox, $0) }) { return seen }
        let more = seen.retainedClusters.filter { !holds(print.contentBox, $0) }
        return print.adding(tints: more + tints.filter { tint in !more.contains { holds($0.exactBounds, tint) } })
    }

    /// The content box of one cleaned page.
    private func detectContent(
        in cleaned: BinaryBitmap, side: PageSide, geometry: SourcePageGeometryRecord, context: Pass1Context
    ) -> ContentBoxDetector.DetectionResult {
        var detector = context.contentDetector
        if geometry.looksLikeCameraPhoto {
            // Desk residue survives in a photo's margins: keep only the body and headers set tight against it.
            var strict = detector.configuration
            strict.strictMargins = true
            detector = ContentBoxDetector(configuration: strict)
        }
        return detector.detect(in: cleaned, dpi: configuration.processingDPI, splitSide: side)
    }

    /// The content box and the blank check of one cleaned page.
    func measureCleanedPage(
        _ cleaned: BinaryBitmap, side: PageSide, geometry: SourcePageGeometryRecord, context: Pass1Context, clock: inout StageClock
    ) async -> PageMeasurement {
        // 1c. Automatic content box detection (edits from the adjustments file are applied later).
        let detection = clock.measure("pass1.contentBox") { detectContent(in: cleaned, side: side, geometry: geometry, context: context) }

        // 1d. Blank check: run on every low-ink page, whether or not blank pages are pruned (a blank page is drawn
        // blank wherever it is kept); whether it prunes depends on the page's edits and on pruning.
        let totalPixels = cleaned.width * cleaned.height
        var inkPixels = cleaned.countBlackPixels()
        if Double(inkPixels) >= configuration.blankPageInkDensityThreshold * Double(totalPixels),
           detection.holdsOnlySpecks(dpi: configuration.processingDPI) {
            // A verso that shows only the edges of the following leaves: their ink is not the page's.
            let scale = Double(max(72, configuration.processingDPI)) / 600.0
            for band in ContentBoxDetector.edgeStackBands(in: cleaned, splitSide: side, scale: scale) {
                inkPixels -= cleaned.cropped(to: band).countBlackPixels()
            }
        }
        let inkDensity = totalPixels > 0 ? Double(inkPixels) / Double(totalPixels) : 0.0
        var isBlank: Bool? = nil
        var blankEvidence: BlankEvidence? = nil
        var ocrFailed = false
        if inkDensity < configuration.blankPageInkDensityThreshold {
            // A line of glyph-sized pieces, or a picture, is print whatever OCR reads (finding C6: a faint line that
            // Vision did not read). Without either, the page is blank unless OCR reads a word on it; without OCR (or
            // when it fails) only a page that holds nothing but specks and streaks is blank. A blank page with
            // glyphs in a row or a mark on it is possibly printed (``BlankEvidence/possiblyPrinted``): drawn as found
            // where it is kept, listed where it is left out.
            let evidence = clock.measure("pass1.blankCheck") { BlankEvidence.measure(cleaned, dpi: configuration.processingDPI) }
            blankEvidence = evidence
            if evidence.hasLine || evidence.hasPicture {
                isBlank = false
            } else if let ocrEngine = context.ocrEngine {
                let checkBitmap = configuration.processingDPI >= configuration.outputDPI * 2
                    ? context.accelerator.downsampleBinaryTo300DPI(cleaned)
                    : cleaned
                let start = ContinuousClock.now
                do {
                    let observations = try await ocrEngine.recognizeText(
                        in: checkBitmap,
                        dpi: configuration.outputDPI,
                        languages: configuration.ocrLanguages
                    )
                    // At least one substantive word with letters and confidence >= 0.60, so scanner-glass dust,
                    // specks or punctuation noise (e.g. "2%" at 0.5) cannot keep an empty flatbed or cover slice.
                    isBlank = !observations.contains { $0.confidence >= 0.60 && $0.text.contains { $0.isLetter } }
                } catch {
                    isBlank = evidence.holdsOnlySpecksAndStreaks
                    ocrFailed = true
                }
                clock.add("pass1.blankCheck", ContinuousClock.now - start)
            } else {
                isBlank = evidence.holdsOnlySpecksAndStreaks
            }
            // From 1 % of ink on, that much ink is something. Only the leaf edges of a blank page are known to reach
            // it, so what is on the page beside them decides: the evidence above takes the dots of a stippled drawing
            // for specks, strokes that run off the paper for edge noise, and a lone "1" for a streak.
            if isBlank == true, inkDensity >= BlankEvidence.leafEdgeInkDensity,
               !Self.holdsOnlyLeafEdges(cleaned, detection: detection, dpi: configuration.processingDPI) {
                isBlank = false
            }
        }
        // Recorded is all the ink of the page, also what was subtracted above as the edges of the leaves: a page drawn blank
        // is listed by it, and there may be print among those strokes.
        return PageMeasurement(
            detection: detection, inkDensity: Double(cleaned.countBlackPixels()) / Double(max(1, totalPixels)), isBlank: isBlank, blankEvidence: blankEvidence, ocrFailed: ocrFailed
        )
    }

    /// `slice` without the ink inside `rects` (`erase` in the adjustments file), measured again: the content box, the ink
    /// density and the blank check are those of the page that is left. Works on a result of the cached stage, so
    /// changing a rectangle processes no scan again; the skew and the dewarp stay those measured with the ink.
    func erasing(
        _ rects: [Rect2I], from slice: SliceOutcome, geometry: SourcePageGeometryRecord, context: Pass1Context
    ) async -> (slice: SliceOutcome, cutPieces: [Rect2I], clock: StageClock) {
        var clock = StageClock()
        var slice = slice
        let cutPieces = EraseEdgeInk.pieces(cutBy: rects, of: slice.cleaned, dpi: configuration.processingDPI)
        for rect in rects {
            slice.cleaned.clear(rect)
            slice.tint?.mask.clear(rect)
            slice.picture?.clear(rect)
            slice.undrawnTints?.removeAll { rect.union($0) == rect }
            slice.doubtfulTints?.removeAll { rect.union($0) == rect }
        }
        if slice.undrawnTints?.isEmpty == true { slice.undrawnTints = nil }
        if slice.doubtfulTints?.isEmpty == true { slice.doubtfulTints = nil }
        // Text lines traced through a stamp go with it.
        slice.tracedLines.removeAll { line in
            rects.contains { r in
                line.points.allSatisfy { $0.x >= Double(r.minX) && $0.x <= Double(r.maxX) && $0.y >= Double(r.minY) && $0.y <= Double(r.maxY) }
            }
        }
        if slice.drawnWhole {
            // A cover drawn whole keeps the whole page as its box.
            slice.inkDensity = Double(slice.cleaned.countBlackPixels()) / Double(max(1, slice.cleaned.width * slice.cleaned.height))
            return (slice, cutPieces, clock)
        }
        let measured = await measureCleanedPage(slice.cleaned, tint: slice.tint, side: slice.side, geometry: geometry, context: context, clock: &clock)
        slice.detection = measured.detection
        slice.inkDensity = measured.inkDensity
        slice.isBlank = measured.isBlank
        slice.blankEvidence = measured.blankEvidence
        slice.ocrFailed = measured.ocrFailed
        return (slice, cutPieces, clock)
    }

    /// Whether the paper outline of a camera photo of a spread leaves out one of its pages: on a landscape scan, the
    /// paper starts past 40 % of the width or ends before 60 % (keenan.1993 scan 1: the advertisement on the left page
    /// was masked as desk, 49 % of the scan). Desk photos of spreads have the paper from at most 20 % to at least 78 %.
    /// Masking nothing keeps the page's print; the desk that stays is the lesser error.
    static func paperOutlineMissesAPage(_ result: CameraPaperMaskResult, scanWidth: Int, scanHeight: Int) -> Bool {
        guard Double(scanWidth) > 1.15 * Double(scanHeight) else { return false }
        return result.paperLeft > 0.4 || result.paperRight < 0.6
    }

    /// A cover drawn whole: thresholded and despeckled, but not deskewed (unless a skew edit says so), not dewarped,
    /// not cleaned of dark borders (a band of its ground can touch the edge), and its content box is the whole page.
    /// `asPicture` also draws its grey image in dots: the threshold makes weave noise of a cloth, and blotches or
    /// outlines of a dark ground.
    private func wholeCover(
        _ buffer: GrayscaleBuffer, side: PageSide, edits: HeavyPageEdits, asPicture: Bool, context: Pass1Context
    ) -> SliceOutcome {
        let accelerator = context.accelerator
        let skewEstimate = SkewEstimate(angleDegrees: 0, confidence: 1, retainedComponentCount: 0, retainedPixelCount: 0)
        let skew = edits.skewDegrees ?? 0
        let gray = skew == 0 ? buffer : SkewEstimator.deskew(buffer, by: skew, accelerator: accelerator)
        let binary = context.binarizer.binarize(
            gray, accelerator: accelerator, supersampling: edits.supersampling(processingDPI: configuration.processingDPI))
        var cleanerConfiguration = context.cleaner.configuration
        cleanerConfiguration.removeBorders = false
        let (cleaned, _) = BorderAndSpeckleCleaner(configuration: cleanerConfiguration).clean(binary, fallback: nil)
        let whole = Rect2I(x: 0, y: 0, width: cleaned.width, height: cleaned.height)
        let ink = cleaned.countBlackPixels()
        let detection = ContentBoxDetector.DetectionResult(
            contentBox: whole,
            mainBodyBox: whole,
            retainedClusters: [ContentBoxDetector.Cluster(exactBounds: whole, foregroundPixels: max(1, ink))],
            rejectedClusters: [],
            confidence: 1.0
        )
        var outcome = SliceOutcome(
            side: side,
            edits: edits,
            skewEstimate: skewEstimate,
            appliedSkewDegrees: skew,
            dewarpApplied: false,
            dewarpVerticalSagPixels: 0,
            dewarpCoveredSagPixels: 0,
            dewarpResidualRMSPixels: 0,
            tracedLines: [],
            cleaned: cleaned,
            borderFallback: nil,
            detection: detection,
            inkDensity: Double(ink) / Double(max(1, cleaned.width * cleaned.height)),
            isBlank: false
        )
        outcome.drawnWhole = true
        if asPicture { outcome.picture = TintScreen.picture(of: gray, ink: cleaned, outputDPI: configuration.outputDPI) }
        return outcome
    }
}

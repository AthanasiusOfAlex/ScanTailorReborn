# ScanTailorReborn: Changelog & Architectural Evolution

This document traces the complete development history of **ScanTailorReborn**, detailing where the project started, the real-world empirical benchmarks that identified core deficiencies, and the systematic algorithmic enhancements executed across Phases 1 through 7 (Phases 4–7 are recorded in section 6).

---

## 1. Executive Summary & Project Origins

**ScanTailorReborn** was conceived as an automated, pure **Swift 6** command-line book digitization pipeline designed to transform raw scans and smartphone photographs of books into compact, publication-quality 300 DPI 1-bit monochrome PDFs (CCITT Group 4) with invisible searchable OCR text layers.

### Initial Baseline Architecture (v1.0.0)
At inception, ScanTailorReborn implemented the core stages inspired by Scan Tailor:
- **600 DPI Internal Processing & 300 DPI Output**: Sub-pixel edge retention during deskew and thresholding, outputting CCITT Group 4 1-bit PDFs.
- **Multi-Scale Deskew**: Projection profile variance analysis and coarse-to-fine search over $\pm 45^\circ$.
- **Spread Splitting**: Basic gutter shadow valley detection to bisect dual-page spreads into recto and verso pages.
- **3D Cylindrical Dewarping**: Baseline tracing across horizontal text lines, fitting a 3D cubic sheet curvature model, and resampling warped page margins.
- **Adaptive Binarization**: Wolf-Jolion and Sauvola thresholding with illumination normalization.
- **Layout & Margin Harmonization**: 3-tier content classification (Body, Headers/Footers, Noise) to align pages across facing spreads.
- **Searchable OCR Layer**: Native macOS Apple Vision (`VNRecognizeTextRequest`) OCR embedding invisible text layers over raster glyphs.
- **Hardware Acceleration**: Apple Metal GPU shaders with Accelerate vImage and a pure-Swift portable fallback.

---

## 2. Initial Real-World Evaluation & Baseline Deficiencies

To stress-test the initial baseline under authentic digitization conditions, rigorous empirical benchmarks were conducted against two contrasting academic documents:

### Benchmark 1: `flannery.1993.pdf` (Modern Journal Scan with Digital Contamination)
- **Profile**: 16 single pages, ~204 DPI, flat typography, digital JSTOR download cover, and digital tracking footers on every page.
- **Observed Behavior**:
  - *Successes*: Flat pages auto-bypassed dewarping ($s_{\max} < 11.7\text{ px}$); `ContentBoxDetector` cleanly rejected the digital JSTOR footer ($932\text{ px}$ below text body) on 100% of pages without clipping footnotes.
  - *Deficiency 1 (False Confidence Warnings)*: The skew estimator flagged all 16 pages with low confidence warnings (`conf=0.50`) despite pristine, horizontal typography.
  - *Deficiency 2 (PDF Font Bloat)*: The 16-page PDF generated at **5.3 MB**, even though the underlying CCITT Group 4 image streams totaled only **1.4 MB**. Every text observation instantiated a separate dynamic `CTFont`, causing Quartz to embed dozens of duplicate font subsets.

### Benchmark 2: `vermeersch.1934.pdf` (Facing Spreads, Binding Warp & Ecclesiastical Latin)
- **Profile**: 10 landscape scans (20 pages), ~204 DPI photocopier scan (Ricoh MP 2555), heavy 1934 Latin typography, persistent central spine crease shadows, cylindrical binding warp, and an off-center single title page scan on flatbed.
- **Observed Behavior**:
  - *Successes*: Apple Vision achieved extraordinary accuracy transcribing 1934 Latin (diacritics, section markers `§`, legal citations, canonical abbreviations). Curled pages were flattened from $s_{\max} = 27.5\text{ px}$ to RMS residual $< 2.34\text{ px}$.
  - *Deficiency 3 (Dark Crease Flank Drift)*: The gutter corridor cost function penalized ink, interpreting dark spine seams as heavy penalties. As a result, split lines drifted into adjacent lighter paper rather than bisecting the dark crease centerline.
  - *Deficiency 4 (Spine Crease Bleeding & Content Box Corruption)*: Zero-width knife splitting left narrow dark crease remnants along slice boundaries. Morphological closing (`closeBrick(64, 14)`) bridged crease fragments into body text, causing content boxes to expand to the cut edge ($x = 2..4\text{ px}$) on Pages 4, 8, 14, 18, and 20.
  - *Deficiency 5 (Blank Slice Generation)*: Scan 1 (a single title page placed on the flatbed) produced an empty, character-less Page 1 slice ($0$ words).
  - *Deficiency 6 (Classical Language Limitation)*: Apple Vision does not support Polytonic Ancient Greek (`grc`) or Fraktur (`deu_frak`/`frk`), failing on classical multi-lingual scholarship.

---

## 3. Systematic Implementation Record

To eliminate these deficiencies, a 3-phase architectural overhaul was planned, executed, and verified under pure Swift 6 strict concurrency:

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                       Phase 1: Core Calibration & Fonts                     │
│  - Recalibrate Skew Energy Ratio Denominator (/ 1.5)                        │
│  - Single Canonical 12pt CTFont + CGContext Text Matrix Affine Scaling      │
└──────────────────────────────────────┬──────────────────────────────────────┘
                                       │
┌──────────────────────────────────────▼──────────────────────────────────────┐
│                  Phase 2: Spine Crease, Gutter & Layout                      │
│  - Substep 2.1: Dual-Mode Gutter Detection (White Valley vs Dark Crease >=75%)│
│  - Substep 2.2: Central Gutter Strip Trimming (Physical Crease Cutout)       │
│  - Substep 2.3: Split-Boundary Noise Exclusion Zone (Directional Edge Mask)  │
│  - Substep 2.4: Blank Sub-Page Auto-Pruning & IQR Outlier Filtering          │
│  - Substep 2.5: Publication Margin Engine & CLI Configuration Options        │
└──────────────────────────────────────┬──────────────────────────────────────┘
                                       │
┌──────────────────────────────────────▼──────────────────────────────────────┐
│               Phase 3: Classical OCR & Multi-Engine Dispatch                 │
│  - Substep 3.1: Swift 6 libtesseract C Bridging, LeptonicaPix RAII, & Engine│
│  - Substep 3.2: DualOCREngine Synthesis, Spatial Merging, Script Priority,   │
│                 Language Filtering & Full CLI Integration                    │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

### Phase 1: Core Calibration & PDF Font Optimization

#### Substep 1.1: Recalibrate `SkewEstimator` Confidence Metric
- **Problem**: `(ratio - 1.0) / 4.0` was overly conservative. Normal text projection peaks ($2.1\times$ median energy) yielded $0.275$, clamped to $0.50$ by `BookPipelineCoordinator`, causing 100% false-positive warnings.
- **Solution**: Recalibrated the denominator from `4.0` down to `1.5` in [SkewEstimator.swift](Sources/ScanTailorCore/Deskew/SkewEstimator.swift):
  $$\text{confidence} = \min\left(1.0, \max\left(0.0, \frac{\text{ratio} - 1.0}{1.5}\right)\right)$$
- **Result**: Clean text pages now evaluate to confidence $\ge 0.75$, completely eliminating false-positive warnings on straight documents.

#### Substep 1.2: PDF Font Stream Deduplication via Text Matrix Scaling
- **Problem**: `ApplePDFDocumentWriter` instantiated dynamic `CTFont` sizes for each text observation, forcing Quartz `CGPDFContext` to embed 28+ distinct TrueType font subsets and bloating output PDFs to 5.3 MB.
- **Solution**: Refactored [ApplePDFDocumentWriter.swift](Sources/ScanTailorAppleBackend/ApplePDFDocumentWriter.swift) to instantiate a single canonical 12 pt base font once per document. Individual text observations compute uniform horizontal and vertical scale factors applied directly via `CGContext.textMatrix` and `CGAffineTransform`.
- **Result**: Flannery output PDF file size dropped from **5.3 MB down to 1.4 MB** (a **73.6% size reduction**), exactly matching raw 1-bit CCITT Group 4 raster stream size.

---

### Phase 2: Spine Crease, Gutter & Content Filtering & Margins

#### Substep 2.1: Dual-Mode Gutter Detection & Dark Crease Centerline Tracking
- **Problem**: In [PageSplitEstimator.swift](Sources/ScanTailorCore/Layout/PageSplitEstimator.swift), `meanCorridorInk * 3.5` penalized dark spine seams, displacing the cut line into adjacent white margins.
- **Solution**: Added vertical continuity analysis ($\ge 75\%$ dark pixel continuity along candidate columns). When continuous vertical ink is present, the estimator automatically switches from **White Valley Mode** to **Dark Crease Mode**. In Dark Crease Mode, corridor ink is **maximized** rather than penalized, locking onto the dark crease midline across tilt angles $\phi \in [-3.0^\circ, +3.0^\circ]$.

#### Substep 2.2: Central Gutter Strip Trimming (Physical Crease Cutout)
- **Problem**: Zero-width knife splitting left narrow dark crease bands along inner page boundaries.
- **Solution**: Introduced configurable gutter strip trimming (`--gutter-trim-width <px>`, default: 24 px at 600 DPI) in [PageSplitEstimator.swift](Sources/ScanTailorCore/Layout/PageSplitEstimator.swift) and [BookPipelineCoordinator.swift](Sources/ScanTailorPipeline/BookPipelineCoordinator.swift). Left sub-pages clip at $X_{\text{split}} - W_{\text{gutter}} / 2$ and right sub-pages start at $X_{\text{split}} + W_{\text{gutter}} / 2$, physically cutting out dark spine shadow strips at the slicing stage.

#### Substep 2.3: Split-Boundary Noise Exclusion in `ContentBoxDetector`
- **Problem**: Residual crease ink bridged into body text during morphological closing (`closeBrick(64, 14)`), expanding content boxes to $x = 2..4\text{ px}$.
- **Solution**: Added `splitEdgeExclusionFraction = 0.04` (4% of slice width) in [ContentBoxDetector.swift](Sources/ScanTailorCore/Layout/ContentBoxDetector.swift). On sliced sub-pages (`.leftVerso` inner right margin, `.rightRecto` inner left margin), a directional boundary mask clears ink along the cut margin prior to morphological closing, disconnecting crease remnants and ensuring they are filtered as noise.

#### Substep 2.4: Blank Sub-Page Auto-Pruning & Layout Outlier Filtering
- **Problem**: Single title pages or oversize foldouts caused blank phantom pages (Vermeersch Page 1) and distorted canonical canvas dimensions.
- **Solution**:
  - Implemented automatic pruning in [BookPipelineCoordinator.swift](Sources/ScanTailorPipeline/BookPipelineCoordinator.swift): sub-page slices with foreground ink density $< 0.5\%$ and 0 recognized OCR words are automatically discarded.
  - Added interquartile range (IQR) outlier rejection in [MarginHarmonizer.swift](Sources/ScanTailorCore/Layout/MarginHarmonizer.swift) to exclude anomalous page dimensions from canonical frame calculations.

#### Substep 2.5: Publication Margin Engine & CLI Configuration
- **Problem**: Hardcoded margins lacked flexibility for print-on-demand publishing and binding clearance.
- **Solution**: Standardized default publication margins relative to detected text blocks to **0.25 in** (top/bottom) and **0.50 in** (left/right). Exposed comprehensive CLI options:
  - `--margins <spec>`: Supports inches (`in`), points (`pt`), millimeters (`mm`), and pixels (`px`), including `inner`/`outer`/`gutter` binding qualifiers.
  - `--page-range <range>`: Restricts processing (e.g. `1-10`, `5..20`).
  - `--exclude-pages <list>`: Explicitly skips source scans (e.g. `1,2,5`).
  - `--first-page-side <side>`: Configures initial logical side (`recto` or `verso`).
  - `--no-auto-prune`: Preserves blank slices when desired.

---

### Phase 3: Classical Language OCR & Multi-Engine Dispatch

#### Substep 3.1: Swift 6 `libtesseract` C Bridging & `TesseractOCREngine`
- **Problem**: Scholarly texts with Polytonic Ancient Greek or German Fraktur could not be recognized by Apple Vision.
- **Solution**:
  - Created [CTesseract](Sources/CTesseract/include/ctesseract.h) bridging `tesseract/capi.h` and `leptonica/allheaders.h`.
  - Built `LeptonicaPix` memory-safe RAII wrapper for zero-leak `PIX*` lifecycle management.
  - Implemented [TesseractOCREngine](Sources/ScanTailorTesseractBackend/TesseractOCREngine.swift) conforming to `OCREngine: Sendable` with complete coordinate space inversion (transforming bottom-left Leptonica pixel boxes to top-left ScanTailor canvas space) and multi-language support (`grc`, `deu_frak`/`frk`, `lat`, `eng`).

#### Substep 3.2: Pipeline Multi-Engine Dispatch & `DualOCREngine` Synthesis
- **Problem**: Running either Apple Vision or Tesseract alone forces a compromise between Apple Vision's superior Latin/layout neural model and Tesseract's classical script capability.
- **Solution**:
  - Implemented [DualOCREngine](Sources/ScanTailorPipeline/OCR/DualOCREngine.swift) supporting concurrent synthesis:
    1. **Spatial Bounding Box Merging**: Merges detections with vertical overlap ratio $> 0.40$ and horizontal overlap ratio $> 0.30$.
    2. **Classical Script Prioritization**: Detections containing Polytonic Greek (`U+0370...U+03FF`, `U+1F00...U+1FFF`) or Fraktur long s (`ſ`) unconditionally supersede Latin misrecognitions.
    3. **Confidence Differential Arbitration**: Favors detections with confidence differential $> 0.15$.
    4. **Unique Retention**: Retains non-overlapping words identified by either engine.
    5. **Apple Vision Language Filtering**: Strips classical language codes (`grc`, `deu_frak`, `frk`, `lat`) prior to calling Apple Vision, avoiding unsupported language errors.
    6. **Reading Order Sorting**: Emits observations sorted geometrically top-to-bottom, left-to-right.
  - Wired CLI flags in [ScanTailorCLI.swift](Sources/ScanTailorCLI/ScanTailorCLI.swift): `--ocr-engine <apple|tesseract|dual>`, `--ocr-languages <langs>` (aliases: `--languages`, `--ocr-lang`), and `--tessdata-dir <path>`.

---

## 4. Verification & Benchmark Comparison Matrix

### Before vs. After Benchmark Comparison

| Metric / Dimension | Baseline (v1.0.0) | Current Release (v2.0.0) | Impact |
| :--- | :--- | :--- | :--- |
| **Flannery PDF File Size** | 5.3 MB | 1.4 MB | **73.6% reduction** (single base font reuse) |
| **Skew Confidence Warnings** | 100% false-positive rate | 0% false positives | Calibrated denominator ($/ 1.5$) |
| **Spine Crease Slicing** | Knife-split, drift into paper | Dual-mode tracking + 24 px trim | Bects crease midline & excises fold |
| **Crease Content Bleed** | Crease bridged to body ($x=2..4$) | Crease filtered as noise | 4% boundary exclusion zone |
| **Blank Flatbed Slices** | Emitted as empty page | Automatically pruned | Ink density $< 0.5\%$ + 0 OCR words |
| **Ancient Greek OCR** | Unsupported (garbled Latin) | High accuracy polytonic Greek | Tesseract & DualOCREngine (`grc`) |
| **German Fraktur OCR** | Unsupported (garbled Latin) | Accurate Fraktur (`ſ`, ligatures) | Tesseract & DualOCREngine (`deu_frak`) |
| **Publication Margins** | Hardcoded ratios | Fully configurable via CLI | Inches, mm, pt, px; inner/outer |
| **Swift 6 Strict Concurrency**| Partial | 100% complete (`-strict-concurrency=complete`) | Zero warnings, zero data races |

### Test Suite Execution Summary

| Target Suite | Test Count | Concurrency Mode | Result |
| :--- | :---: | :---: | :---: |
| `ScanTailorContracts` | N/A (Protocols & Types) | Swift 6 Complete | Built cleanly |
| `ScanTailorCore` | 17 tests | Swift 6 Complete | **PASS** |
| `ScanTailorPortableBackend` | 5 tests | Swift 6 Complete | **PASS** |
| `ScanTailorAppleBackend` | 5 tests | Swift 6 Complete | **PASS** |
| `ScanTailorTesseractBackend` | 3 tests | Swift 6 Complete | **PASS** |
| `ScanTailorPipeline` | 9 tests | Swift 6 Complete | **PASS** |
| `ScanTailorCLI` | End-to-End CLI | Swift 6 Complete | **PASS** |
| **Total** | **39 tests** | **Swift 6 Complete** | **All Passing** |

---

## 5. Summary of Added CLI Options

| Flag | Parameter | Description |
| :--- | :--- | :--- |
| `--gutter-trim-width` | `<px>` | Central gutter strip trimming width at 600 DPI (default: `24`). |
| `--margins` | `<spec>` | Publication margins relative to text block, e.g. `"top=0.25in,bottom=0.25in,left=0.5in,right=0.5in"`. |
| `--page-range` | `<range>` | 1-based source scan range (e.g. `1-10`, `5..20`). |
| `--exclude-pages` | `<list>` | Comma-separated 1-based source scans to skip (e.g. `1,2,5`). |
| `--first-page-side` | `<side>` | Initial logical book side: `recto` (default) or `verso`. |
| `--no-auto-prune` | *None* | Disables automatic pruning of blank sub-page slices. |
| `--ocr-engine` | `<engine>` | OCR engine selection: `apple` (default on macOS), `tesseract`, or `dual`. |
| `--ocr-languages` | `<langs>` | Language codes, e.g. `"grc+lat"`, `"en-US"`, `"frk"` (aliases: `--languages`, `--ocr-lang`). |
| `--tessdata-dir` | `<path>` | Custom directory containing Tesseract `.traineddata` models. |

---

## 6. Phases 4–7: Camera Photos, Layout Control and Release (v1.0.0)

Phases 4–7 took the pipeline from flatbed scans to smartphone photographs of books, then made the layout rules explicit, inspectable and correctable. The rules are in [README.md](README.md#layout-rules).

**Phase 4: dimensions and illumination**
- Physical-scale analysis: font-size and DPI telemetry, `--input-dpi`, `--content-box-size`, `--page-size` presets.
- Dual-pass illumination flattening before binarization.

**Phase 5: camera captures**
- Document-quadrangle detection, then perspective rectification and sheet cropping (`--no-perspective`).
- Desk-surface masking before binarization (`--no-desk-mask`).
- Macro-cluster border cleaning fallback for pages with marginal geometry (`--no-border-fallback`).

**Phase 6: harmonized layout**
- Running-header detection and a vertical registration anchor (`--vertical-anchor`, `--no-running-headers`).
- Consensus dimension clustering; covers, plates and foldouts of another size stay out of the book canvas (`--dimension-consensus`).
- Manual outlier list with isolated outlier canvases (`--outlier-pages`, `--outlier-canvas`, `--outlier-tolerance`).
- Adjustments file (`--apply-manifest`), layout-only runs (`--stop-after layout`), the `inspect` command, and cached, parallel re-runs (`--cache-dir`, `--no-cache`, `--timings`).

**Phase 7: publication layout and release**
- Publication layout: the canvas is the largest clean text block plus 1/4 in top and bottom and 1/2 in left and right; pages are centered; header pages hang from the top; headerless openings that run to the foot sit on the bottom; floating pages keep their offset; the frame ignores boxes swollen by gutter or edge noise.
- Camera-photo gutter handling, strict margins, and scaling of camera pages to the book's text block.
- Speck guard, lenient headers and a "pages to check" list.
- Cover handling (`--cover-handling`), end-only blank pruning, consensus split, kept blank pages laid out blank, page-edge stacks and content-overflow re-judging.
- README rewritten against `--help`; the `scantailor-reborn` agent skill and Claude Code plugin.
- **Executable renamed** from `scantailor-cli` to `scantailor-reborn-cli`, to avoid a clash with the original Scan Tailor.
- Tagged `v1.0.0`; Homebrew tap `AthanasiusOfAlex/scantailor-reborn` builds it from source.

## 7. v1.0.1

- Documentation consolidated: the handoff notes, resume prompt and white paper are replaced by [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/PIPELINE.md](docs/PIPELINE.md) and [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md). The old files remain in git history (up to commit `e861d06`).
- **Fixed: number columns were cut off contents pages.** The edge-noise check dropped any low-ink column behind a gap, so the page numbers and section numbers of a table of contents (Anscombe 1963, pp. iii–ix) fell outside the content box. A stack of at least three glyph-sized clusters within 0.5 in of the text is now kept as a column of numbers. The same test also takes back such a column when it lies in the outer edge strip of a tightly cut scan, where border noise is set aside (Anscombe 1963, p. ix).
- **Fixed: a short dash between a header and the body hid the header.** The line profile now treats a band thinner than half the x-height and narrower than two x-heights as a speck (it was one x-height wide), so the header still stands apart and the page registers with its neighbours.

## 8. v1.1.0

**Contour smoothing and 1-bit scans**

- **New: contour smoothing** (`--smoothing both|savgol|morph|off`, default `both`). Savitzky-Golay smoothing as the page is thresholded, then removal of one-pixel bumps and notches. The combs and stair-steps that 1-bit and low-resolution scans leave along every stroke are gone. Smoothing works on the threshold margin, not on the gray page, so it does not change the weight of the strokes. Written from the published techniques; no ScanTailor Advanced code is used.
- **New: descreening of 1-bit scans.** Gutter and edge shadows that a scanner rendered as error-diffusion dither are turned back into gray and removed as uneven lighting, where they used to become a dark band of dots fused with the text (Vermeersch 1932). The text inside the shadow stays sharp. `--no-descreen` and the per-scan `disableDescreen` turn it off. The manifest records each descreened scan, and `inspect --pages` marks its pages.
- **New: resolution options.** `--binarize-dpi 1200` (and `binarizeDPI: 1200` for a single page in the adjustments file) thresholds at 1200 DPI for difficult pages, for 1 to 2 s and 0.4 GB more per page. `--output-dpi 600` writes the page unreduced. `--ocr-dpi 300` reads the reduced page.
- **Changed: OCR reads the 600 DPI page** by default; it used to read the 300 DPI output.
- **Changed: text is no longer thickened.** Three steps each moved contours outwards, and each is now neutral:
  - A 1-bit scan is drawn from its own pixels with its edges kept at mid-gray, where interpolation followed by the adaptive threshold added 8 % ink.
  - The reduction from 600 to 300 DPI sends a half-black 2×2 block to its top-left pixel, where counting it as black added a tenth. Hairlines are still kept.
  - Smoothing and 1200 DPI thresholding work on the threshold margin.

  On a 300 DPI 1-bit test page with 6.89 sq in of ink, 1.0.1 wrote 8.24 sq in and ScanTailor Advanced 7.06; this version writes 7.14. **Pages therefore look lighter than in 1.0.1**, at every setting.
- Cached scans from earlier versions are not reused.
- Skill: new section on smoothing, resolution and dither; `disableDescreen` and `binarizeDPI` added to the adjustments keys.

## 9. v1.1.1

The first remedies for the findings of the v1.1.0 stress test: losses of print inside and at the edge of the content box, and the warnings. The findings are in [docs/testing/FINDINGS.md](docs/testing/FINDINGS.md); the plan, and what is still open, in [docs/remediation/HANDOFF.md](docs/remediation/HANDOFF.md).

- **Fixed: small marks inside the text block were erased** (finding B1: 73 pages of the test corpus, 53 of them without any warning). A full stop after a footnote figure at the end of a line, a quotation mark standing between spaces, a comma, a dot of an i or a dot leader was lost when it stood farther from its line than the detector's closing brick reaches (0.107 in): it was rejected as a speck, and the page was drawn only from the rectangles of the retained clusters. Now the content box is drawn whole, and inside it only the rejected clusters larger than a glyph or two (0.15 in), and what a rule has identified as not print, are erased (a crease sliver, leaf edges, line art on a camera page, a border line, a margin smudge, a pass-2 trim, an edge texture behind a column gap, desk residue in the margins of a camera page).
- **New: marks at a line end are kept.** A speck outside the content box, level with a line and within 0.2 in of its end, is drawn where it stands (hanging punctuation, a stop after a footnote figure at the end of the longest line). It does not widen the box, so the layout of the page is unchanged.
- **Manifest:** `layoutPlan.rejectedClusters` lists every rejected cluster with the `reason` it was rejected for; `layoutPlan.hangingMarkBoxes` lists the marks at line ends. `rejectedClusterBoxes` is unchanged.
- **Fixed: a folio or a one-letter word at the edge of the text block was erased** when it lay in the outer 3.5 % of the scan or did not pass as a header (two folios and one word on the test corpus). Such a cluster, no larger than 0.15 in, is now drawn where it lies inside the content box (reason `loneGlyph`); on camera pages it stays erased.
- **Pages can show more dust than before:** a speck inside the content box, or beside a line end, that survived the cleaner is now drawn, because by its size alone it cannot be told from punctuation.
- Development: the corpus harness (`scripts/corpus/`: `ring.sh`, `check-losses.py`, `probe-diff.py`, `flags-diff.py`) and the list of known losses (`Tests/Corpus/confirmed-losses.v110.json`); see [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).
- **New: "Pages to check" has a loss guard** with nine kinds (`desk`, `blank`, `outside`, `trim`, `erased`, `gutter`, `overflow`, `flush`, `hang`). It lists a page whose print may have been left out, erased, cut at the gutter or pushed past the page edge, and also counts a page laid out blank that holds print-sized ink, and suggests an adjustments entry (the box widened to take in the ink left out, or the current box). The message "tighten it to the text" is gone.
- **Changed: a page's confidence is the lowest of three terms** (split, skew, detection) without floors, and a weak skew peak at an applied angle under 0.05 degrees does not count. The manifest stores `confidenceTerms` per page, and `inspect --pages` marks `LOW-CONF(split)`, `LOW-CONF(skew)` or `LOW-CONF(detection)`. The content-box detector's confidence lost its 0.5 floor.
- **Changed: diagnostic overlays** (`page-NNNN-diag.png`) are written for low-confidence pages and for every page listed in "Pages to check"; `--all-diagnostics` still writes all.
- **New: recurring marks are reported.** A rejected mark at the same place (within 1 px) on at least four pages is taken for a stamp and not drawn; `inspect --pages` and the end of a run print one line, `Recurring marks not drawn (taken for stamps)`, so that a running header taken for a stamp is not lost silently.
- **Fixed: line ends and line starts were cut straight at the gutter of a split spread** (finding C1: 29 pages of the test corpus). The strip at the cut of a split scan (4 % of the width) was blanked before the content box was found. Now only what is identified as crease or shadow is erased there (a component taller than 0.3 in, a tall thin sliver); the rest is clustered with the page, so a letter that continues a line stays with it and sets the box. A cluster wholly inside the strip does not set the box (reason `gutterStrip`) and is not taken for a column of numbers.
- **Fixed: a folio or a running header in the outer edge of the scan was left out** (finding A1: 13 of 17 pages). A cluster of text height in the top or bottom 3.5 % of the scan is kept when it stands within 0.35 in of the body and inside its columns (at the foot only when it is at most 0.75 in wide, so that a download stamp stays out), when it is level with a header or footer line that is kept, or when it is the thin rule under a kept header. A folio above or below the body is no longer dropped as an isolated column.
- **Fixed: a glyph could be given to a neighbouring cluster.** Each connected component now belongs to the cluster it is connected to, where it used to go to the first cluster whose rectangle held it (finding A4: a folio and a line end lost to the rim of the paper).
- **Changed: the width trim never drops text.** Where a page is wider than the book's usual text width, the second pass trims only what is not text-like: a tall sliver, a thin line, one component larger than a glyph, sparse line art. A long line, a caption, a column of numbers or a word of a title stays, and **such a page is wider than the others**.
- **New: a box larger than the book's page gets a page of its own.** Such a box was cut at the page edge (footnote lines, the foot of a page). The page is now as large as the box and the margins need, in the direction that does not fit, at the scale of the other pages; the manifest records `layoutPlan.ownCanvasReason`, and "Pages to check" lists the page ("box larger than the book's page"). **The pages of such a book differ in size.** With `--page-size` the pages keep the given size.
- **Changed: "Pages to check".** The `gutter` kind counts only the pieces of ink in the gutter strip that stick out of the box (those inside it are drawn). The `trim` kind does not report a trimmed sliver or line. A lone glyph under an erased rectangle is no longer reported: it is drawn.
- **Fixed: a mark under the rectangle of an erased cluster was not drawn** (specks of a text block under the rim of the paper).
- **Changed: a column of numbers needs members at least 0.04 in tall**, so that crumbs at the edge of the page do not pass as one.
- **Pages can keep more junk than before**: dirt of text height in the top or bottom edge of a dirty scan, pieces of a stamp near a folio, and speckle of a gutter shadow that lies close to the line starts. Where it widens the box, set `contentBox.rect` for the page.
- **Known in this version.** Where letters touch the crease or its shadow in the gutter strip, they are erased with it and nothing warns (1.1.0 blanked the whole strip there). On a camera page whose header and first lines lie outside the box (finding C4, open), the box can start one paragraph lower than in 1.1.0; the page is listed in "Pages to check". Side notes, marginal references and far-off folios (findings A2, A3), camera pages (C2 to C6) and the text layer (2.1, 2.2) are not yet remedied.
- Skill: the confidence terms and the messages of "Pages to check" with what to do for each.

## 10. v1.1.2

The second set of remedies for the findings of the v1.1.0 stress test: print beside the text block (label and number columns, side notes), letters at the crease of a split scan, and the placement of pages (centring on the text block, openings and title pages, outlier pages). Page images are stored as JBIG2. What is still open is in [docs/remediation/HANDOFF.md](docs/remediation/HANDOFF.md).

- **Changed: page images are stored as lossless JBIG2.** Quartz wrote them Flate-compressed (the documents said CCITT Group 4, which was not so). Each page is now encoded as one JBIG2 generic region (arithmetic coding, no symbol coding, so the image is the page bitmap pixel for pixel) and put in place of the Quartz image when the PDF is finished; the text layer and page boxes are unchanged. Page images take about a third of the space, and a whole file, whose text layer and font stay as they were, about 40 % (Flannery 1993: 1.41 MB to 0.58 MB; Long 2015: 2.32 MB to 0.96 MB). If the replacement fails, the PDF keeps the Flate images and the run prints a warning.
- **Fixed: print beside the text block was left out** (findings A2 and A3: 38 pages of the test corpus, 11 of them without a warning): the label or number column of a contents page, a word of a title that sticks out, side notes, marginal references, paragraph and line numbers. Two rules took it for a smudge or an edge texture because it holds little ink behind a gap. A cluster beside the text is now kept when it looks like type: its pieces are of glyph height (0.04 to 0.3 in, weighted by ink), it is not a thin streak or a run down the margin, and it is level with a kept line or stands in a column of three or more such clusters. A single mark more than 0.75 in from the text needs such a column; on a camera page the limit is 1.0 in and there is no column rule. On the corpus 38 of the 40 checks of these two findings pass (one loss lies before the content box, one signature mark far below the text is still left out and listed).
- **New: the book's marginalia zones.** Where marginal print recurs on at least three pages at a steady distance from the text block on one side, the book has a zone there, and pieces of two or more glyphs in it are put back on every page. Runs down the margin (a vertical download stamp) teach no zone, and a page whose box was set or nudged by hand neither teaches nor gets one. The manifest records `marginaliaModel` (per side: the zone in inches from the text block and the number of pages it was learned from) and, per page, `layoutPlan.textBlockBox` and `layoutPlan.marginaliaBoxes`. **The placement is unchanged:** a page with notes on one side is still centred as a whole.
- **Changed: widths are judged without the marginal print.** The book's usual text width, the width trim, the page-size consensus, the scale of camera pages and the "box wide" line of "Pages to check" measure the content box without the marginal clusters, and the width trim never drops one.
- **Fixed: letters that touch the crease at the gutter of a split scan were erased with it.** Only the spine of the crease is erased now (its running centre and its own width); what is left of the component stays and joins its line. Where the crease runs through a line, the crease is drawn there with the letters. **New kind `crease` in "Pages to check":** at least three pieces of print were joined to the crease; the letters beside it may be shaved. The manifest records them as `layoutPlan.creaseJoinedPieces`.
- **Fixed:** On a page whose traced lines cover only part of the width, the dewarp no longer moves print beyond them up or down: the contents numbers of a flat page stood up to 1.8 lines above their entries. The manifest records `dewarpCoveredSagPixels` per page (the sag over the width the lines cover); `dewarpVerticalSagPixels` and the pages that are dewarped are unchanged.
- **Pages can keep more junk than before:** a blot, a smudge or show-through specks beside the text that are of glyph height and level with a line are kept like marginal print, and the box grows over them (twelve pages of the corpus, by 0.5 to 0.9 in). Set `contentBox.rect` for such a page.
- **Known in this version.** Letters crossed by the spine of a crease are still shaved (the page is listed). A lone mark far from the text and level with no line (a folio between header and text) is still left out and listed.
- Development: ink targets for the checks of A2 and A3 (`Tests/Corpus/claim-boxes.s4.json`); the check tool takes its scale from the manifest.
- **Changed: a page is centered and framed on its text block** (ruling R8). The canonical frame is the text block (the columns of body text, without marginal print), not the content box with the side notes. A page whose text block has the full width is centered on it, and side notes, marginal numbers and stamps hang into the side margins; a narrower block (title page, contents page with a number column) is placed with its whole box, as before. Before, a page with notes on one side stood 0.27 in off centre (liguori.1905), the columns of lugo.1893 jumped 0.35 in between facing pages, and a speck kept in the margin moved the text sideways (gury.1866 p. 14, by 0.35 in).
- **Changed: side margins follow the marginalia zones.** In a book with learned zones each side margin is the larger of the configured margin and the larger zone's far end plus 0.25 in, the same on both sides. The default margins are unchanged (0.5 in at the sides, 0.25 in at head and foot).
- **New: marginal print that does not fit the margin moves the page.** The page moves by the least amount that keeps the whole box 0.05 in inside the page. The plan records `marginalFitShiftPixels`, and "Pages to check" lists the page when the shift is 0.1 in or more ("marginal print outside the side margin moved the text N in"). Nothing is lost.
- **Changed: the zones are learned only from pages with a full-width text block** (at least 0.92 of the median block width), and from two pages in a book of fewer than five. Cover, title, contents and appendix pages had taught false zones (anscombe.1963, flannery.2001). "Pages to check" judges the width of a page by its text block.
- **Changed: a page that is not a full page keeps its drop from the head** (rulings R3 and R4). It is measured against the median head of the full pages, so openings keep their sinkage and title and front-matter pages their height; before, they hung from the top (tier 1 within 8 % of the frame height) or snapped to the top or foot within 12 %. The snap is the 80th percentile of the head's jitter over the full pages, at least 0.08 in; a running header counts only within max(0.25 in, 2 × snap) of the head (liguori.1905 p. 2, sunk 2.9 in, was hung from the top as a header page); a tier 1 page stays on top unless dropped by more than that and nearer the foot; any other page hangs from the top within the snap, stands on the median foot line within the snap, or keeps its drop, 0.1 in inside the page. Where the jitter exceeds the old tolerance (12 % of the frame height; camera books) the old rules apply. Vertical registration preserves these pages (`registration:bottomAnchored`, `registration:naturalPosition`, `registration:headerRefused`). The manifest records `versoSourceFrame`, `rectoSourceFrame` and `placementSnapPixels`, and the plan `runningHeaderRefused`.
- **Changed: outlier pages are fitted** (ruling R7). With `--outlier-canvas isolated`, an outlier whose content fits the book's page is laid out on it (liguori.1905 has one page size); any other gets its content box plus the margins, the box centered, never under two thirds of the book's page in either axis (SLE.2 p. 2: 9.22 x 6.49 in; it was the scan's 11.01 x 8.14 in with the scan's offset). A manual `pageSize`, origin or offset keeps the scan-size page. `inspect --pages` reads "fitted to its content".
- **Changed: a box pushed in to fit keeps 0.05 in from the head and foot** (as it already did at the sides), and a box too tall for that is centered top to bottom. Pages that stood at 0.00 in from the edge now stand 0.05 in clear; where your margin on that edge is smaller, the page keeps that margin instead, and margins of 0 give no such line (the manifest records `marginalFitClearancePixels`). "Pages to check" says "the text block stands at the bottom edge" for them and keeps "touches" for a margin of 2 px or less.
- **Changed: a floating page that stood off the canvas stands at the frame's edge.** A title page, flap or slip whose offset from the scan would put its text off the page, or within 0.05 in of its side, now stands at the frame's edge on that side (singer.1994 p. 2, 5 and 15).
- **Changed: an indented quotation no longer sets the centring.** Where the box without marginal print is within 8 % of the book's text width, nearer to it than the measured text block, and both its edges are line ends, the page is centered on that box. Before, a page whose indented passage outnumbered the full-measure lines was centered on the indent and stood up to 0.23 in off the column of its neighbours (belmans.1979 p. 14, long.2015, pilsner.2006, keenan.1993 p. 8). The plan records `placementColumns` when this or the next rule chose the columns.
- **Changed: a title page without column edges is placed by its whole box.** A floating page without marginal print, with fewer than 10 wide lines and no edge of its text block shared by three of them (centred lines of unequal length) is no longer placed by its widest lines (vermeersch.1932 p. 1).
- **Changed: openings are kept at their scan's drop only where the full pages' heads agree to within 0.20 in.** Where they stray more (camera books whose few full pages happen to agree), the older rules apply.
- **Changed: a page whose first line disagrees with its scan stays where it was put.** In a book whose openings keep their drop, a page without a running header used to be aligned on its first body line. That alignment is now refused when it would move the page by more than the snap and would put it more than the snap away from the drop the page has on its scan. Before, such a page was pushed down by a header's depth until it stood on the foot (flannery.2001 p. 11, long.2015 p. 7, timmermann.2015 p. 1). The manifest records the flag `registration:disagreesWithScan`; "Pages to check" does not list it.
- **Changed: printed vertical rules no longer chain text into one cluster.** A column rule or the side of a frame is taken out of the picture that text is clustered on, in every mode, and drawn as a cluster of its own; before, it tied the lines of two columns and the side notes into one block, so the text block started at the notes (cajetan-ii-ii-64-7 p. 2, pushed 0.24 in). Print that a rule tied to the body stays drawn, and the width trim never trims it. A book whose rule is found on some pages only can show those pages 0.20 to 0.28 in off the column of the others (vasquez.1631 p. 4 and 13).
- **Changed: the "box N in wide, its text block M in" line of "Pages to check" counts only junk and stamps.** It fires when a piece of ink that is not marginal print stands wholly beside the text block, level with it and farther out than side notes stand, or when the same mark stands at the same place beside the text on at least three other pages ("a mark that recurs on N pages is drawn beside the text (a download stamp?)"). Full-measure lines, folios and running heads no longer trigger it: on the corpus it dropped from 51 pages to 7. The width reads "text block N in wide" where it is the text block's.
- Development: `scripts/corpus/check-placement.py` and `Tests/Corpus/placement-cases.s5.json` assert placement from a run's manifest; see [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).
- Skill: the new "Pages to check" line, and the placement, side-note and outlier rules.
- Skill: who does the work (section 7: the arbiter's model and effort, and the model for each delegated task, in a full and an economy column) and how the state is saved (section 8: one work folder for each book, `HANDOFF.md`, `RESUME.md`, and how a fresh session goes on).

## 11. v1.1.3

Rulings R5 and R6 of the v1.1.0 stress test (the PDF's pages match the book's pages; covers), findings C2 to C6 (the desk mask on flat scans, flat copies, camera pages, covers cut to fragments, a printed page pruned as blank), and the fixes of two reviews of these changes. The plan is in [docs/remediation/HANDOFF.md](docs/remediation/HANDOFF.md).

- **New: `--scope substantive|cover-to-cover`.** By default (`substantive`) the PDF holds the book's pages, from the first front-matter page to the last page with text: covers and blank pages at the start and end are left out, blank pages inside are kept. `cover-to-cover` keeps every scan, covers and blank pages included; it is the same as `--no-auto-prune --cover-handling keep`, and either flag given with it wins. The adjustments file's `book` section takes `"scope"`, and the manifest records it.
- **Changed: covers are dropped by default.** `--cover-handling auto` now drops covers as well as library cover sheets; `strip` is another name for it, `sheets` drops only the library sheets (the old `auto`), `keep` drops nothing. A cover is the first or last scan of the PDF (on a spread, its outer half) whose sheet is not a paper page (a dark, coloured or cloth ground over the whole sheet, white type on a dark ground) or that is odd-sized and carries a dark area. An odd-sized page of plain paper is no longer dropped, as `strip` did: losing print is worse than keeping a cover. On the 26 samples the test finds the five covers (anscombe.1963 p1 and p16, pilsner.2006 p1, singer.1994 p1 and p16) and nothing else; the jacket flaps of singer.1994 stay. A dropped cover is listed under "Pages left out" with the reason word `cover`.
- **New: a cover that is kept is drawn whole** (finding C5). With `--scope cover-to-cover`, `--cover-handling keep` or `sheets`, a cover is no longer cut to fragments by the paper-quad, desk and camera steps and the content box: its scan is processed without them, the page is not deskewed, and its box is the whole scan. It is laid out as an outlier page: on the book's page when it fits, else on a page fitted to it. pilsner.2006 p1 shows its publisher box, title, author and series line; singer.1994 p1 and p16 show the whole cover.
- **Fixed: a page with a line of print was left out or drawn blank** (finding C6). A low-ink page is now blank only when it holds no line of glyph-sized pieces of ink, no picture, and no word that OCR reads; a line or a picture keeps it whatever OCR reads (SLE.2 scan 16, left out with Vision and kept with Tesseract, is now kept with both). Calibrated on every low-ink page of the 26 samples. A blank page left out with a short row of glyphs on it is recorded as `possiblyPrinted`, says so under "Pages left out", and is listed in "Pages to check" as `left out (sN)`; kept, such a page is drawn as found and listed.
- **Fixed: the advertisement page of keenan.1993 was masked as desk.** The camera paper mask is no longer applied to a spread photo whose paper outline leaves out one of its pages.
- **Changed: a kept blank page is drawn blank** (ruling R5), with or without `--no-auto-prune`: the blank check runs whether or not blank pages are pruned. Before, only pages whose specks were under 0.1 in were blanked, and a scanner streak or leaf edges were drawn with a skew of their own (singer.1994 p5, donagan.1977 p14, long.2015). An edited content box keeps the page as content.
- **Changed: the desk mask refuses full mode when its flood holds type** (finding C2). On flat scans a dark strip at a frame edge (a page-edge strip, a Google footer) let the border flood run through the lines of a dense text block, and full mode painted 60 to 81 % of the scan over and switched the camera crop on (vasquez.1631 s2, s5, s6, s16; vasquez.1614 s14, s15; singer.1994 s16). Such a refusal (`skipped:textInDesk`) is not evidence of a camera photo.
- **New: flat copies** (finding C3). A scan whose paper lies in a dark surround is a flat copy, not a camera photo, when its paper is evenly lit (illumination spread at most 0.04) and the quad detector found a straight-edged candidate (confidence at least 0.30). It keeps the crop to the paper outline and the camera split, but gets neither strict margins nor text-block scaling (pellegrino.1988, a photocopy in the copier's black border, was cut to the heaviest block of each page and forced to one box size). Its crop reaches 0.02 in past the traced top and bottom paper edges, where an edge was traced. The manifest records `isFlatCopy` and `illuminationSpread`; `inspect --pages` marks pages camera or flat-copy.
- **Fixed: head and foot paragraphs of a camera page were erased as desk** (finding C4). A paragraph behind a blank line or two above or below the body had to pass as a running header; now a block above or below the body, at least half inside its columns and looking like type, joins it (within 4 in of the body; nearest first). A cluster that passes the header test only because the body grew must look like type itself, so the bands of a cutting mat and the paper's edge stay out. The header test runs once more after the rules for marginal print, so a folio or header above a column of side notes is kept (torrell.2015 p1, p2, p4 to p12; keenan.1993 p1).
- **Changed: on a camera page a lone piece beside the text needs a partner at any distance** from the text block (before: beyond 0.75 in only): another level candidate on its side sharing its left or right end. Of the one-piece candidates of the calibration on camera pages, 200 were junk and one print, and that one was not level (torrell.2015 p2, p11: a rim fragment and a fore-edge mark no longer kept). A piece left out is still judged by the loss guard.
- **Fixed: a printed rule under a rejected outline of line art was erased** (simpson.1968 p15). A rejected line-art cluster is now erased by the components of the page that lie wholly inside its rectangle, not by the rectangle; a rule that reaches past it stays.
- **Changed: strokes along the scan's edge are cut for the clustering.** A stroke parallel to a border, within 0.03 in of it, at least 0.5 in long and at most 0.06 in thick (the edge of the glass, the platen or a camera slice) is cut up to its inner edge plus 0.01 in before the clusters are found, and comes back as a cluster of its own, rejected as a border line or an outer-edge stroke. Line ends that touched it stay with their lines, and the box no longer follows an L-shaped scan edge to the corner (gury.1866 p13, belmans.1979, miranda.2014.01 p4, vasquez.1631 p1).
- **Fixed: pages that registration refuses fed the body line.** In a book without a header line the body line was the median over every body page, taken before rule N3 refused the pages whose first line disagrees with their scan; on vasquez.1614 two such pages set it 100 px low and the two good pages followed it 0.17 in down. When N3 refuses pages, the lines are now taken again without them and the pages placed once more (one more pass at most).
- **New line in "Pages to check": "registration moved the page N in down (more than the snap, M in)"** for a page registered on the header or body line and moved by more than the placement snap (0.1 in where rule V does not apply): its anchor or the book's line may be wrong.
- **Fixed: a kept low-ink page with a lone number or a figure was drawn blank without a warning** (review of the unreleased changes, A1). A blank page is laid out blank, or left out silently, only when it holds nothing but specks and streaks. A mark (a piece of ink at least 0.08 in long that is not one straight stroke: a number such as "12", a figure in outline, a blot) makes it possibly printed, as a short row of glyphs does: kept, it is drawn as found and listed in "Pages to check", and the loss guard judges its clusters; left out at an end, it is listed. With `--no-ocr` a page is blank only when it holds nothing but specks and streaks, and the reason of a blank page left out no longer speaks of OCR words. No blank page of the 26 samples holds a mark.
- **Fixed: an odd-sized end scan of a page in a desk or copier surround was taken for a cover** (review A2). The surround counted as the cover's dark area, so a title page copied alone in a black border was dropped by default. A dark area joined to the frame that borders a light page on all sides of the frame but one is now a surround and does not count. The five covers of the samples are found as before.
- **Fixed: the page beside a kept cover that is half of a spread lost the perspective, desk and camera steps** (review A3). Only the cover half is now taken from the scan as it came; the scan is rectified, masked, cropped and split as without the cover.
- **Fixed: a cover put back with `"keep": true` under the default mode was cut to fragments** (review A4). A cover that is kept for any reason is drawn whole.
- **Fixed: the crop of a flat copy grew over real paper where the paper runs off the frame** (review A5): the 0.02 in growth applies only where a paper edge was traced.
- **Fixed: pages left out were announced nowhere a person reads** (review A6). The end-of-run summary, `inspect` and `inspect --pages` now list every page left out, one line each, with the scan and half, the reason and how to keep it (singer.1994's two covers were only in the manifest).
- **Fixed: a `--scope` on the command line lost to a cover mode or pruning in the adjustments file's `book` section**, against the README's "the command line wins"; and `--apply-manifest` with a complete manifest ran under the default scope and cover mode, not the manifest's (review B5). The manifest now records `coverHandling` and `autoPruneBlankPages`.
- **Fixed: a small page photographed on a large desk at an end of the book, or the dimmer of a run of two scans, could be taken for a cover and left out** (review B1). A page bordered by a desk with a fifth or more of its sheet light is not a cover; a run needs three measured scans for the cover test.
- **Fixed: a quad or a rectification or desk-mask switch for a cover drawn whole was ignored without a word** (review B6); the adjustments report now lists it as ignored.
- **Fixed: on a page laid out blank, a line of type in the edge band was taken for a streak** (review B F2): a piece at least three times longer than wide counted as a streak whatever its thickness, so a line such as "Printed in Belgium" at the foot of a page drawn blank raised no line. A streak is now also at most 0.04 in thick; the line is reported again.
- **Fixed: a kept or left-out blank page whose only print is a small folio raised no line** (review B F1). Figures under 0.08 in (old-style figures, 8 pt digits) were specks, a "1" a streak, and two of them too few for a row. Two figures of type size side by side (down to 0.045 in tall, "1"s included) or one small piece shaped like a glyph (0.05 in or more) now make a page possibly printed: kept, it is drawn as found and listed; left out, it is listed. On a page laid out blank, "Pages to check" also counts the compact clusters of print size the detector kept on it. Calibrated on every page of the samples laid out blank or left out as blank: none becomes possibly printed, and one (long.2015 s3L) gains a line for a 0.05 x 0.04 in cluster.
- **Fixed: the cover half of a rectified spread was cut at the middle of the scan** (review B F3), not at its fold: with the book off centre, a strip of the cover by the spine was in no page and no line said so. It is now cut at the scan's split line mapped back onto the scan as it came.
- README: the "registration moved the page" line of "Pages to check" is in the table of messages, and the skill names it (review B D1); the message gives the snap with its unit ("more than the snap, 0.13 in").
- **Changed: the "registration moved the page" line skips a page whose anchor the adjustments file forced, and a clamped page** (review B P7), which was listed twice.
- PIPELINE says which pages feed the registration lines: pages left on the box top for a shift too large do (review B D2).
- **Fixed: a blank page's reason said "0 OCR words" when OCR had failed** (review B D3); it now says "OCR failed".
- **Fixed: a page whose only print is a horizontal rule counted as blank** (review B P5): a rule was a streak. A streak at least 0.5 in long within 5 degrees of horizontal now makes the page possibly printed (the streaks on the samples' blank pages all stand near vertical).
- **Changed: the reasons under "Pages left out" are in plain words**, and the heading says what `s1` and `s1L` name. A cover reads "cover: a dark sheet, not a paper page (87 % of it dark; ...)" or "cover: a first or last scan of another size, with a dark area (12 % of it)"; a blank page "blank page before the first page with print (0.12 % ink; no line of print, and OCR read no word)" (or after the last); before, "Blank leading sub-page slice (ink density 0.0012 < 0.0100, ...)". The manifest's `kind` values are unchanged.
- Cached scans from earlier versions are not reused.
- Skill: the scope and what is left out by default, the list "Pages left out" and how to keep a page from it, the "possibly printed" and "registration moved the page" lines, kept blank pages drawn blank.

## 12. v1.1.4

Findings 3.2 to 3.4 of the v1.1.0 stress test (the skill text, the installed plugin, the tool leads from the operator runs), false alarms in "Pages to check", and what a retest of the new skill with six operator runs found. The plan is in [docs/remediation/HANDOFF.md](docs/remediation/HANDOFF.md) (session 7). An automatic run draws every page of the 26 samples as v1.1.3 did; what changes is what the tool reports, what an adjustments file can do, and a page that holds next to no print.

- **The skill is rewritten** (plugin version 1.1.4; update the installed plugin, see "Releasing" in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)). It opens with four rules: judge text at reading size beside the scan; check every page of the rendered PDF; unflagged pages lose text too; every manual edit acts beyond what it names. Every message of "Pages to check" and "Pages left out" is explained as the tool prints it; the keys of the adjustments file, the frame of `contentBox.rect` and `erase`, and what a hand-made box changes are spelled out. Every statement was checked against the tool. In the retest all operators opened every unflagged page at 150 DPI or more beside its scan (in the first test: contact sheets of 20 to 70 DPI).

- **New: a run that writes a PDF saves its manifest beside it**, as `<output>-manifest.json`, when neither `--manifest` nor `--diagnostics-dir` is given. Before, a plain render wrote none, so the final run's "Pages to check" stood only in its output and `inspect` had nothing to read. The file is overwritten by each run and never read: only an explicit `--manifest <path>` is read when it exists. It does not replace the file given to `--apply-manifest`. `--no-manifest` turns it off (no effect on the two options named).
- **Fixed: the adjustments report counted an entry twice** when the `scans` and `pages` sections named the same scan (anscombe.1963: "5 applied" for four entries, a `drop` under `pages` and a note under `scans` for s16). The two sections are now counted apart, each entry once, and an entry that holds only a note is not counted. A single part of an entry that had no effect still adds an `IGNORED` line of its own.
- **New: the adjustments report lists the `book` section**, in one line, with the flag that won where the command line overrode an option, and the first line counts the options (`4 applied, 0 ignored; 2 book options`). The manifest records them (`adjustments.bookOptions`). A file with only a `book` section now gets a report too.
- **New: a message when a hand-made box changes the page size of the book.** One `contentBox` entry can resize the page every other page is placed on (torrell.2015 in the operator test: 6.15 to 5.64 in, which cut four lines off two other pages), and nothing said so. The run now prints, after the adjustments report, "The book's page is now ... in; without the hand-made boxes (...) it would be ... in. Every page is placed anew on it: look at every page again.", and again as the first line under "Pages to check", at the end of the run and in `inspect --pages`. An `erase` that changes the page is named too ("without the erasures (...)", "without the hand-made boxes and erasures (...)"), and so are edits stored in the manifest the run read, so a second run with the same files says it again. The manifest records both sizes and the entries (`adjustments.pageSizeChange`). The layout itself is unchanged.
- **New: "Pages to check" says what a hand-made box cuts and leaves out.** On a page with `contentBox.rect` or `nudge` (in the adjustments file or stored in a manifest) nothing was said about ink left out, and an operator's box cut the foot off the "p" of "séparés" on torrell.2015 p7 without a word. The run now measures the connected pieces of ink of such a page against the box and prints up to two lines: `the hand-made box cuts through 1 piece of ink at its bottom edge (...): the part outside is not drawn; widen the box if it is print`, with the box widened to hold the cut pieces as the suggested entry, and `ink left out of the hand-made box and not drawn: 3 print-sized pieces above, 1 left (the largest no taller than a line: ...)`. The piece named is the largest that can be type, not the largest of all, which is most often a shadow. The second counts shadows and desk left out on purpose as well (11 of the 12 pages of torrell.2015, all with hand-made boxes); a false alarm is the lesser error. The manifest records the measure (`handMadeBoxInk` in the page record, absent on other pages). Nothing that is drawn changes.
- **New: "Pages to check" says when the edge of an `erase` rectangle cuts through ink.** An operator erased the desk beside the text of torrell.2015 p12, and the edge of the rectangle took the right half of the comma after "Marietti," without a word. The run now measures the connected pieces of ink against the page's rectangles before it clears them, and prints `an erase rectangle cuts through 2 pieces of ink (the largest no taller than a line: ...): the part inside is erased; move the edge if they are print`. Shadows and desk that go on outside the rectangle count too. The manifest records the measure (`eraseEdgeInk` in the page record, absent on pages without `erase`). Nothing that is drawn changes.
- **New: `erase` in the adjustments file, for stamps and handwriting.** `"pages": { "s14": { "erase": [["2.6in", "8.6in", "4.95in", "9.45in"]] } }` names one or more rectangles whose ink is not print: a library stamp, a date stamp, handwriting, a blot, also inside the text block. That ink is not drawn or read by OCR, and does not count for the content box, the header, the blank check, the page size or the loss guard. It works with or without `contentBox` on the same page. On a split scan the half must be named (`s14L`): under `s14` it is applied to neither half and reported. An `erase` replaced by that of a more specific entry is reported as not used. The erasure comes after the cached cleaning, so changing a rectangle takes effect at once and processes no scan again. The run reports the number of rectangles and names one that held no ink, `inspect --pages` notes `set:erase`, and the page always gets an overlay, which outlines the rectangles in orange.
- **Fixed: edits stored in a manifest could land on another page.** The per-page edits read back with `--manifest`, or from a complete manifest given to `--apply-manifest`, were matched by output page number. When a page before was dropped or left out, or a scan was split differently, they went to other scans: on anscombe.1963 the stored edit of page 1 went to the cover before it, which came back into the book, and every edit after it landed one page too early (a page of text came out blank, without a warning). They are now matched by the scan's number in the source PDF and the half. An edit whose scan was not processed or is split differently now is not applied, and the run says so.
- The README and `--help` now say in which frame `contentBox.rect` and `erase` are measured: the cleaned page, as `page-NNNN-diag.png` shows it.
- **Fixed: an adjustments entry that holds only a note counted as an edit** and so kept a blank end page or a cover in the book. Such an entry now does nothing, as if it were absent; an entry with at least one real key keeps the page as before.
- **Fixed: false alarms in "Pages to check"** (session 7; measured on the 26 samples of run fix-s6c, where 9 pages leave the list). None of them changes a page, only the list.
  - Leaf edges beside the box are no longer reported as `ink left out of the box and not drawn`, nor taken into the suggested rect: stacks of 20 or more thin streaks, wholly beside the box and farther out than the book's side notes (long.2015, pellegrino.1988, miranda.2014.01, hofstadter.1970). A glyph-sized piece, a hairline of the paper's edge (a number may be joined to it) and a piece in the side-note zone are listed as before.
  - A piece beside the box that shares rows with it is counted as left or right. A streak that ran past the foot of the box was called "below", with a hint at a missing folio (pellegrino.1988 p8).
  - `registration: shiftTooLarge` is not listed when the "running header" it was measured from stands more than a quarter down the box and more than 1 in below its top (vasquez.1631 p8, p11, p13: a line in the middle of the page).
  - On a page laid out blank, a piece lower than 0.045 in where the blank check looked (a hair, a speck) is no longer counted as print (long.2015 s3L).
- **Fixed: the rect suggested in "Pages to check" could cut up to 3 px of the box it named.** It was rounded to the nearest 0.01 in; it is now rounded outward.
- **Fixed: a page that holds only a folio was rotated by up to 15 degrees.** The skew of a page is the angle at which its ink projects most sharply; for a lone figure that angle is chance, and it was applied whatever its confidence (the probe `end-folio`, scan 6: a lone "5", -14.99 degrees at a confidence of 0.03). The turned paper then stood against the white fill of the rotation, and its edges were drawn as long black streaks. A page with fewer than five pieces of ink of type size (at least 0.04 in tall) and a confidence under 0.5 is no longer rotated; the page above is drawn upright and listed in "Pages to check" as possibly printed. On the samples only pages that hold dust or streaks change, and they were and are drawn blank. A `skew` in the adjustments file still wins.

## 13. v1.2.0

Findings 2.1 and 2.2 of the v1.1.0 stress test (the text layer). The plan is in [docs/remediation/HANDOFF.md](docs/remediation/HANDOFF.md) (session 8). The page images are not changed by anything here: only the hidden text is. The skill's paragraph on the text layer is rewritten (plugin version 1.2.0; update the installed plugin, see "Releasing" in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)).

- **Fixed: the hidden text was written wider than the printed lines** (finding 2.1; 21 of 26 samples). Each recognized line was drawn with a text matrix that scaled its glyphs to the size of the print, but Quartz wrote the advances between the glyphs unscaled, so every line came out as wide as its text in 12 pt Helvetica: 8 to 17 % too wide on books in ordinary type, with hundreds of lines running off the right edge of the page (miranda.2014.01: 729 of 1,003 lines). The words at those line ends could not be found by a search ("asignar", the last word of a page), `pdftotext` read words as single letters ("th in k"; 59 to 76 % of the words of a page were one letter long), and running headers came out as spaced letters. Each line is now brought to the height and width of its printed line by the page's transformation matrix. On fresh runs of timmermann.2015, miranda.2014.01 and SLE.2 the lines end within half a point of the print, none reaches the page edge, and one-letter words are 2 to 5 %. The same with `--portable-backend`, which changes the image arithmetic and not the writer.
- **Fixed: words with "fi" or "fl" were split in the hidden text.** Core Text set the two letters as a ligature and Quartz wrote that glyph as a text object of its own with the letters as replacement text; poppler (`pdftotext`, and the viewers built on it) then read "classi", "fi", "catory", and a search for "classificatory" found nothing. The layer is now written without ligatures: on timmermann.2015 `pdftotext` finds "classificat…" and "defini…" 15 times, as often as in the born-digital source (5 times before).
- **Fixed: on slanted lines the hidden text had no word spaces** (finding 2.2, keenan.1993 p12 of the report). The type of a hidden line was as tall as the line's box. The box of a line that climbs across a camera page is two or three times as tall as its type, and type that tall, squeezed to the line's width, has word spaces so small against its size that `pdftotext -raw` joined every word of the line ("whenoneactsoutofignorance") and the default mode read overlapping lines as a jumble. The type is now no taller than a quarter above what the line's width gives, and such a line stands in the middle of its box. A simulation on the stored OCR results of all samples put the share of words found by `pdftotext -raw` at 0.97 or more on every sample (keenan.1993 0.60, torrell.2015 0.75 and simpson.1968 0.77 before).
- **Fixed: on pages with columns the hidden text alternated between the columns** (finding 2.2). The Apple engine, the default, lists its lines top to bottom, then left to right, so each line of the left column was followed by the line of the right column at the same height (Tesseract gives the columns in order already) (SLE.2, the two vasquez samples on every text page, EN, pellegrino.1988, simpson.1968, donagan.1977). The page's lines are now put in reading order before they are written, whatever the OCR engine (`TextLayerReadingOrder`): one column after the other; headings and text over the full width where they stand, above or below the columns; the footnotes of a column after that column. Side notes and stamps set upright in the margin come at the end of the page's text; page, line and Bekker numbers stay beside their line. A page without columns keeps its order, apart from such notes and stamps. On the stored OCR results of all samples 150 of 677 pages change; of 111 pages with columns 92 come out right, 13 right but for a few lines, 3 are arguable and 3 wrong. On SLE.2 p6 `pdftotext -raw` gives the 40 lines of the left column before the first line of the right one. Still wrong: a table that looks like a two-column index is read column by column (SLE.2 p2, a table of sigla), and a line that the OCR read across the gutter, or together with a side note, stays one line (often in vasquez.1614).
- **New: print that Apple Vision leaves out is read a second time, by Tesseract** (finding 2.2; `GapFillingOCREngine`). Vision silently skips printed lines, sometimes most of a column, on 13 of the 26 samples (lugo.1893 p1 most of the left column, SLE.2 p12 most of the right one, three clean lines on belmans.1979 p16, every page of simpson.1968), and a lone folio on an otherwise empty page is returned by no engine that reads the whole page. With the `apple` engine, the default, the run now looks for print-sized ink that no recognized line covers, has Tesseract read just those places, and adds what it reads with a confidence of at least 0.8 to the hidden text. On the 26 samples 290 lines are added; read against the page one by one, 255 are right, 33 garbled and 2 are no print (at `--ocr-dpi 300`: 172, 21 and 1). The runs of 16 or more letters without hidden text fall from 421 to 317, and from 155 to 54 without EN, vasquez.1614 and vasquez.1631, where Tesseract is hardly ever sure (Greek read with the English model, broken type of the 17th century). A first rule that kept whatever came with a confidence of 0.3 covered more (417 to 65 on 18 samples) and was dropped: of 499 of its lines read against the page, 257 were right and 237 garbled. A stain is not read as a figure (a mark with 12 or more specks within 0.25 in is left alone). The added lines go to the hidden text and nowhere else: with and without the fill the manifest, the font-scale estimate, the blank check, the test for library sheets and "Pages to check" are the same (31 pairs of runs, and all 36 manifests of the closing run equal those of the run before this work but for the engine's name), and the page images do not change. `--no-ocr-fill` turns it off; `tesseract` and `dual` are not affected. It reads with those of the OCR languages whose Tesseract data is installed, and the run names the others; a page on which Tesseract fails is named at the end of the run and read again by the next one. Tesseract's own remarks no longer reach the terminal. After an `erase` on anscombe.1963 p13 the signature "E" and three footnote lines that Vision dropped are in the text again. Still without hidden text, and without a message: small type (6 pt notes), print Tesseract is not sure of, some lone figures (Roman numerals among them).
- **Fixed: with two OCR engines, lines were written twice or three times in the hidden text** (`--ocr-engine dual`, which `--ocr-languages` with Latin, Greek or Fraktur selects by itself). The merge let each line of Apple Vision choose its best line of Tesseract. A line that Tesseract read whole and Vision in two or three pieces won against every piece and was written once for each piece; a number in the margin was set against the line beside it (two boxes on one row scored 0.6 with no width in common) and became a second copy of that line; of two lines of Tesseract under one line of Vision only one counted as matched. On SLE.2 with `--ocr-languages lat+grc+eng` the hidden text held 12,030 words where the pages have about 9,600. v1.1.4 did the same, and its spaced-out layer hid it. Lines on the same print now form a group and one engine's reading of the group is kept whole (`DualOCREngine.mergeObservations`). Of the other engine's lines in the group, one whose print the kept reading holds is dropped; one that it does not hold stays (a number in the margin, a line under a drop cap that one engine alone read, the words between two end words). Where such a line lies over a kept one, the longer stands alone if it is about as sure, both stay if it is less sure, and it goes if it is hardly print (confidence under 0.5): losing print is worse than writing a few words twice. What Tesseract reads without a letter or figure (a rule read as a stroke) or with a confidence under 0.2 is left out and ties no lines together. On 74 pages of six samples, both engines' readings stored: 425 pairs of lines on one row that share a word with the old merge, 11 now. Found by the operator test of the skill; the first form of the fix let a long unsure line displace a sure one and could lose a line under a tall box, which an independent review showed with made-up pages and on vasquez.1614.
- **Fixed: with two OCR engines, a language whose Tesseract data is missing or damaged went unsaid.** Tesseract failed on every page, the text layer held Apple Vision's reading alone, and the page was stored in the cache as if it were whole, so that installing the file did not help until the cache was cleared. Now Tesseract reads with those of the OCR languages whose data loads and the run names the others, as for the fill; with none, the run says that the text layer has only what Apple Vision reads. A page on which one of the two engines fails in mid-run is not kept in the cache and is named at the end of the run (the warning now reads "an OCR engine failed on page ..."); a cancelled run no longer passes for such a failure.
- **Fixed: characters that broke the hidden text.** A star or check mark that the engine returned as an emoji was painted on the page in colour, although the layer is invisible; such characters are now written as spaces. Letters with a separate accent mark, soft hyphens and U+FFFE split a word in poppler's reading; the text is composed (NFC) and the two characters are dropped.
- Corpus tools: `scripts/corpus/textlayer-fit.py <pdf>…` or `--run <run-id>` says per output whether the hidden lines lie on the printed ones (`good` when 95 % of the lines end within 2 % of their printed line and none lies at the page edge); `scripts/corpus/textlayer-score.py --run <run-id>` scores the hidden text against a truth where one exists (the born-digital samples and the probes). On the samples and probes of the last release 0 of 30 outputs were `good`; now 26 are, and the four others (keenan.1993, simpson.1968, vasquez.1614, vasquez.1631: slanted lines and tight gutters) have 70 to 90 % of their lines within the tolerance, against 2 to 30 %. Word recall against the born-digital sources: pilsner.2006 72.5 % to 99.0 %, timmermann.2015 27.4 % to 95.9 %.


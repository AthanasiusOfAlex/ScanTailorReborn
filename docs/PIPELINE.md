# Pipeline stages

A stage-by-stage specification, in processing order, with the defaults and the reasons behind them. Coordinates are in pixels of the 600 DPI processing raster unless stated otherwise. [ARCHITECTURE.md](ARCHITECTURE.md) gives the overall flow. Each stage ends with its known limitations.

---

## 1. Physical scale

Phone photos wrapped by tools such as `img2pdf` declare 72 DPI. A 4032 px photo then reads as a 56 in page, which rasterizes to 33,600 px at 600 DPI and prints as a billboard.

- **Gate.** Rescaling is considered only when the declared pages are oversized (`FontScaleAnalyzer.areDeclaredPagesOversized`):

  | Pages | Oversized when |
  | :--- | :--- |
  | Portrait | taller than 14 in or wider than 11.5 in |
  | Spreads | taller than 14.5 in or wider than 22 in |

  Calibrated scans skip the probe and are used at their declared size.
- **Font-scale probe** (`FontScaleAnalyzer`): measures x-height, cap height, em height, stroke width and baseline spacing on up to three interior pages:
  - takes an ink-weighted median over collinear chains of at least 4 components;
  - separates x-height from cap height with a bimodal KDE, using the OCR uppercase ratio;
  - relates the measurements to roughly 10 pt book type to infer the optical DPI.

  Typography with a median confidence below 0.55, such as a sparse display cover, is rejected.
- **Precedence:** `--input-dpi`, then `--page-size`, then `--content-box-size`, then automatic calibration.
- **Anti-billboard clamp:** when typography is missing or unreliable, the page is clamped with its aspect kept, to at most 11.5 × 14 in (portrait) or 22 × 14 in (landscape). The manifest then sets `physicalScaleAmbiguous: true` when the result is still taller than 14 in. An agent seeing that flag should ask the user for a trim size.
- **Outliers** share the body's clamp factor, so a cover keeps its size relative to the book, and are capped on their own only if still too big. A page whose box got a canvas of its own (§13) shares the factor too and is not capped. Explicit size options skip the clamp.
- **Sizes** (`PhysicalSizeSpec`): units are `in`, `mm`, `cm`, `pt` and `px`. Presets: octavo, trade-paperback, royal-octavo, crown-octavo, demy-octavo, duodecimo, mass-market, quarto, folio, a4, a5, a6, b5, jis-b5, letter, legal and executive. JSON accepts either an object or a short string such as `"a5"` or `"4.5x7.5in"`.

## 2. Perspective rectification

**`DocumentQuadDetector`** ([`DocumentQuadDetector.swift`](../Sources/ScanTailorCore/Geometry/DocumentQuadDetector.swift)) works on a raster whose long side is at most 1024 px:

1. **Paper region.** The score is local mean minus local standard deviation, split with Otsu. A second split separates a light desk from paper when dark text would otherwise group them. The region is closed, its holes filled, and its convex hull reduced to the maximum inscribed quad.
2. **Edges.** Multi-scale Canny (σ = 1, 2 and 4) keeps edges that persist across scales, are dark outside and bright inside, and separate the region from the rest. This rejects text and wood grain.
3. **Sides.** Each side is fitted by deterministic RANSAC plus total least squares. A side whose end segments disagree by more than 1.5° is a `bentSide` (an open-book spine dip) and uses corner-local lines.
4. **Refinement.** Sub-pixel, at full resolution, with MAD-trimmed refits. Corners are line intersections, so occluded corners are extrapolated.
5. **Validation.** The quad must be convex, with corner angles of 90° ± 35°, and pass checks on proportions, area, side support and contrast. A region that fills the frame counts as `fullFrame` only if the border ring is at least 80 % paper; a picture of bare wood is `rejected`.

The outcome is `detected`, `fullFrame` or `rejected`, with flags `occluded:<side>`, `bentSide:<side>`, `lowContrastDesk`, `cornerFallback:<corner>` and `noDeskDetected`. On synthetic fixtures corner errors are 0.07 px or less.

**`PerspectiveRectifier`** ([`PerspectiveRectifier.swift`](../Sources/ScanTailorCore/Geometry/PerspectiveRectifier.swift)) maps the quad onto a rectangle with a Hartley-normalized homography:

- **Aspect ratio** from the Zhang–He whiteboard method. When the solved focal length is implausible it assumes a focal length of 0.8 × the image diagonal.
- **Page-size snap:** with `--page-size`, an aspect within 15 % of a single page or a spread snaps to it.
- **Output:** no edge is downsampled, and the output is capped at 1.25× the source pixels. Resampling is bilinear, and pixels outside the source are white.

Flatbed pages (`fullFrame`, `rejected`, disabled) pass through byte-identical. The scan's override (`overrideQuad`, `disableRectification`) is keyed by source scan, because rectification comes before the split. Turn it off with `--no-perspective`.

**Limitation:** the scale probe (§1) still sees unrectified pages.

## 3. Desk and paper masking

**`PaperRegionMasker`** ([`PaperRegionMasker.swift`](../Sources/ScanTailorCore/Binarization/PaperRegionMasker.swift)) classifies paper as §2 does, then flood-fills only the **non-paper pixels connected to the image border**. Ink and figures that never reach the edge are never touched.

- **Trust gate.** Local variance at the boundary must exceed the paper's own variance by `minimumBoundarySharpnessStd` (3.0). A real paper edge is a step and passes, even against low-contrast laminate. An illumination gradient or a vignette has no step and is left alone.
- **`full` mode.** Used when the desk covers more than 25 % of the frame, which happens on unrectified pages. Nothing is masked when the "paper" itself fills the frame without a clean border ring.
- **Type is never a desk.** On a flat scan the classifier can count a dense text block as "not paper", and a dark strip at a frame edge (a page-edge strip, a digitizer's footer) then lets the flood run into the lines. Before `full` mode is applied, the masker measures how much of the flood is ink on a paper-bright ground: pixels more than `floodInkContrast` (40) gray levels below a grey closing of radius 2 × the classifier radius, where the closing is at least halfway between the paper's and the flood's mean brightness. A real desk, a dark surround or a cover holds at most about 5 %; flooded text holds 12 % or more. At `maximumFloodInkFraction` (7.5 %) or above, nothing is masked: the scan is recorded as `skipped` with the flag `skipped:textInDesk`, and the share measured is kept as `floodInkFraction`. There is no fallback to the 8 % residual band, which would still cut line starts and side notes at the strip. The refusal is not evidence of a camera photo, so it brings neither the camera crop below nor the strict margins of the content box (§8).
- **`residual` mode** (the usual case after rectification). Masks at most 8 % deep from each edge and 15 % of the area in total. A page that would exceed the cap is not masked at all and is flagged, so a misclassification leaves desk visible rather than erasing content.
- **Refinement.** The mask is eroded by one working pixel, then regrown only through dark full-resolution pixels, so text close to the paper edge survives.
- **Fill.** Masked pixels are filled with inpainted paper tone, not white, so no false ink seam appears next to shadowed paper.

Turn it off with `--no-desk-mask` or `disableDeskMask`.

**Paper in a dark surround** (`SourcePageGeometryRecord.hasDarkSurround`: the page was not rectified, and either the desk mask ran in `full` mode, or the quad detector rejected a paper region well short of the frame while the desk masker declined for `noPaper` or `coverageCapExceeded`) gets:

- **`CameraGutterLocator.Outline`:** traces the paper outline.
- **`CameraPaperMasker`:** paints everything outside the outline with inpainted paper tone.
- **The camera split** (§4).

Such a scan is a **camera photo** (`looksLikeCameraPhoto`) unless it is a **flat copy** (`isFlatCopy`): a photocopy or a flatbed scan of a book whose paper lies in the copier's black border. A flat copy has evenly lit paper and a straight paper edge, even where the paper runs off the frame:

- **Evenly lit:** `illuminationSpread` is at most 0.04. On the traced outline, the paper is cut into blocks a fiftieth of the longer side, the blocks two blocks inside the paper are kept, and the spread is the range from the 5th to the 95th percentile of their bright level (the 90th percentile of each block), divided by the paper brightness. pellegrino.1988 measures at most 0.016; the most even true photo of the test corpus, hofstadter.1970, 0.09 and more.
- **Straight edge:** the quad detector's rejected candidate has a confidence of at least 0.30. Phone photos without a clean paper edge (simpson.1968) and the dark covers score 0.

A flat copy keeps the crop to the paper outline and the camera split, which the dark surround needs: without them a left page takes in the black border. Its crop reaches 0.02 in past the traced top and bottom paper edges, so the thin sliver of the sheet's own edge (1 to 3 px at 600 DPI on pellegrino.1988) does not become a line of ink at the foot of the page; the left and right edges are not grown, because there the growth cuts into the paper and leaves a seam. Nor is a column grown where the outline's walk reached the frame without finding an edge (the paper runs off the frame, as on pellegrino.1988's head): there is no edge to grow past, and print at the frame's edge stays (review A5). It gets neither strict margins (§8) nor text-block scaling (§9): its pages are at one scale, and strict margins would keep only the heaviest block of a title page, a contents page, or a page broken by a heading. The manifest records `isFlatCopy` and `illuminationSpread` for each scan with a dark surround, and `inspect --pages` marks the pages `camera` or `flat-copy`.

## 4. Spread split

**`PageSplitEstimator`** looks for the gutter in two modes:

- **White-valley mode** for an ordinary pale gutter.
- **Dark-crease mode** when columns are at least 75 % continuously dark. It maximizes corridor ink instead of penalizing it, so the cut follows the crease midline at tilts of up to ±3°.

A strip `--gutter-trim-width` wide (default 24 px) is then cut out along the seam.

- **Camera photos:** `estimateCameraSplit` cuts at the text-free gap under the notch in the traced paper outline. On Simpson 1968, 8 of 8 cuts land on the fold.
- **Landscape veto:** in `automatic` mode, when at least 75 % of scans are portrait, a landscape scan is kept as one page (tables) and listed in `splitVetoedSourcePages`. The veto looks at scan shape only, before rectification.
- **Consensus split** (`BookEnds.consensusSplitScans`): a whole scan whose size matches at least three split scans (within 75 % of its size group) is split too. An example is a title page scanned beside a blank half. Recorded in `dimensionConsensus.splitByConsensusSourcePages`.
- **Overrides:** an adjustments-file `split` or `splitX` wins. `splitX` cuts along a straight vertical line.

## 5. Deskew and dewarp

- **Deskew** (`SkewEstimator`): projection-profile energy with a coarse-to-fine search. Confidence is `(ratio − 1) / 1.5`, clamped to 0–1, and clean text scores at least 0.75. An adjustments-file `skew` wins.
- **Dewarp** (`TextLineTracer` + `CylindricalDewarpSolver`): traces text baselines and fits a cylindrical cubic sheet. Pages whose sag is below the minimum are left flat. The vertical shift follows the fitted profile only over the range of the page width that the traced lines cover: beyond it the shift is held at its value at the nearest covered end, so print beyond the lines (the number column of a contents page, a folio, a heading word) moves up or down rigidly with the nearest line end instead of with an extrapolated cubic. The horizontal (foreshortening) term still uses the whole profile, so the width of a curled page whose lines stop short of the gutter is unchanged. The gate still measures the unclamped profile over the middle 85 % of the width (`dewarpVerticalSagPixels`); the manifest also records `dewarpCoveredSagPixels`, the profile's excursion over the covered range. The dewarped page is binarized and cleaned again, reusing the measured glyph scale. Turn it off with `--no-dewarp` or `disableDewarp`. On Simpson 1968 it traced 49 lines (sag 3509 px, RMS 12.3 px).

## 6. Illumination and binarization

**`BackgroundNormalizer`** ([`BackgroundNormalizer.swift`](../Sources/ScanTailorCore/Binarization/BackgroundNormalizer.swift)) divides the image by an estimated background before thresholding.

- **Glyph-scaled kernels.** A closing radius fixed by DPI fails on camera pages: with 200 px glyphs, a 48 px kernel erodes into the text column and starves the threshold. The kernel and blur therefore follow the measured glyphs:
  - Glyphs are measured on a probe of at most 1600 px (integral-image Sauvola, then `FontScaleAnalyzer`), below a confidence of 0.35 the DPI-based fallback is used.
  - Closing radius: R = max(1.25 · x-height, 6.25 · stroke width, 0.85 · cap height).
  - σ scales with R.
  - The pyramid factor is raised so the Gaussian is never truncated.
  - Morphology uses the van Herk/Gil-Werman algorithm (O(1) per pixel, bit-exact).
- **Dual-pass flattening.**
  - Pass 1 forms an unclipped quotient Q₁ = 255 · I / B₁ in `UInt16`.
  - Each block's paper level is a mode-seeking crest.
  - Pure-paper samples (at least 0.88 × the crest) are inpainted and smoothed into B₂. Faint edges of strokes next to ink are rejected as samples.
  - The smoothing uses point-reflected boundaries, v(−k) = 2v(0) − v(k), which reproduce edge ramps exactly and keep steep spine shadows from leaving false ink.
  - B_eff = B₁ · B₂ / 255, in Q6 fixed point.
- **Anti-starvation contrast leveling.**
  - The ink envelope is sampled from paper-supported cells only, ignoring outliers above p90 + 40 (desk strips).
  - Gain g = clamp(p90, 145, 175) / envelope, at most 2.5.
  - The gain is applied multiplicatively, A′ = A · (1 + (g − 1) · w), because glare compresses absorption multiplicatively.
  - The gate w is a smoothstep from absorption 16 to 40, driven by the 3×3 peak, so stroke edges follow their stroke while grain and bleed-through stay untouched.

**`AdaptiveBinarizer`**: Wolf-Jolion (the default) or Sauvola (`--binarize`). The window radius follows the same glyph scale, which avoids hollowing thick strokes.

### Contour smoothing

`--smoothing both|savgol|morph|off` (default `both`). A bilevel or low-resolution scan leaves combs and stair-steps along every stroke. Smoothing removes them without changing the weight of the strokes.

- **Threshold margin.** The binarizer records how far each pixel is from its threshold, clamped to ±32 gray levels. In this image 1 is solid ink, 255 is clean paper, and a pixel is ink exactly when its margin is below 128. Smoothing works on the margin, not on the gray page. The margin is symmetric about the threshold, so averaging it moves a contour no further out than in. Smoothing the gray page instead thickened text by 9 %, because the adaptive threshold sits near the paper's tone and counts a widened edge ramp as ink.
- **Savitzky-Golay** ([`SavitzkyGolaySmoother.swift`](../Sources/ScanTailorCore/Binarization/SavitzkyGolaySmoother.swift)): a separable least-squares polynomial fit. Window and degree follow the resolution: 5/3 up to 200 DPI, 7/4 up to 400, 11/4 up to 800, and 11/2 above. The smoothed margin is thresholded again at 128.
- **Thin structures.** Lines and gaps one pixel thick and at least 8 px long are put back as they were. The filter would otherwise erase them.
- **Bumps and notches** (`BinaryMorphology.smoothEdges`, [`EdgeSmoother.swift`](../Sources/ScanTailorCore/Morphology/EdgeSmoother.swift)): a run of 1 to 3 pixels standing one pixel proud of a straight edge is removed, and the same shape cut into an edge is filled, in all four orientations. A hairline, a serif tip or a dot is not a bump.
- **Thresholding at 1200 DPI** (`--binarize-dpi 1200`, or `binarizeDPI: 1200` for one page):
  - The margin is interpolated to twice the resolution, smoothed there with the 11/2 window, and reduced by averaging 2×2 blocks.
  - The threshold surface is smooth, so the interpolated margin equals the margin of the page thresholded at 1200 DPI. No 1200 DPI integral images are needed.
  - It costs 1 to 2 s and 0.4 GB more per page (a 5 × 7.5 in page to a letter-size one). It places contours more finely where the scan's gray levels allow, but it adds no detail the scan does not hold.
- The scale probes (§1) threshold without smoothing, so the measured glyph scale does not depend on the mode.
- The manifest records `smoothing` and `binarizeDPI`.

Both steps are written from the published techniques. ScanTailor Advanced does the same two things, but none of its code is used.

Ink on a 300 DPI 1-bit test page (6.89 sq in in the source):

| Build | Ink (sq in) | Contours |
| :--- | :--- | :--- |
| ScanTailor Advanced, 600 DPI | 7.06 | smooth |
| 1.0.1, 300 DPI | 8.24 | combs kept |
| Now, 300 or 600 DPI, any smoothing mode | 7.08–7.18 | smooth unless `off` |

### 1-bit scans

A page that is one upright 1-bit image covering the page is not drawn by the PDF renderer. `PDFSourceReader.nativeRaster` reads it on the image's own pixel grid, and `BilevelPageRenderer` ([`BilevelDescreener.swift`](../Sources/ScanTailorCore/Binarization/BilevelDescreener.swift)) draws it at the working size. This happens when the scan is loaded, before rectification.

- **Weight.** Interpolating a bilevel image turns each contour into a ramp one source pixel wide, and the adaptive threshold then counts most of the ramp as ink (+8 % on a 300 DPI scan). The renderer interpolates, then steepens the ramp fourfold about mid-gray. The contour stays where the interpolated scan crosses mid-gray, whatever threshold follows.
- **Dither.** A scanner in a "text/photo" mode renders gutter and edge shadows by error diffusion. Thresholding keeps every dot, and the shadow becomes a dark band fused with the text beside it. `BilevelDescreener` undoes the dither on the scan's own grid:
  - A pixel whose four neighbours all differ from it is *isolated*. Text has almost none, and dither is full of them at every gray level. The dither zone is where their smoothed density rises from 0.02 to 0.06. If the zone covers less than 0.1 % of the page, the scan is left alone.
  - Text inside the zone is found by hysteresis. Weak structures are 2×2 blocks, plus runs of three pixels where the dither is light (density under 0.10); dense dither strings its dots into such runs by itself. Seeds are 3×3 blocks, plus weak structures of at least 8 px in light dither. Seeds grow through weak structures for 8 steps, and pieces under 10 px are dropped.
  - The shade is the density of the remaining ink, averaged over the pixels that are not text (a normalized convolution). Glyphs therefore do not darken the shade around them, which is what a plain blur gets wrong.
  - A zone fades out through dither too sparse to be recognised. Isolated dots within 16 px of the zone are removed with it; left in, they survive as specks and can pull the content box over them (Vermeersch 1934, p. 195: specks above the running header).
  - The zone becomes sharp text over smooth shade, and `BackgroundNormalizer` flattens the shade like any shadow. Where the shade is darker than 0.6 to 0.7, clumps of dither cannot be told from text, and the plain average of all the ink is used.
- **Telemetry.** The manifest records `descreen { ditherFraction, nativeDPI }` for each descreened scan, the summary counts them, and `inspect --pages` marks their pages `descreened`.
- **Controls.** `--no-descreen` for the run, or `disableDescreen` for one scan. Both keep the weight-preserving drawing and turn off only the treatment of dither.

On Vermeersch 1932 (200 DPI, 1-bit), the outer tenth of the worst page holds 0.33 ink without descreening and 0.15 with it, which is the text itself.

**Limitations:**

- A picture printed as dither in a 1-bit scan is flattened like a shadow. Set `disableDescreen` for that scan.
- A 1-bit image that does not cover its page, shares it with other objects, or has more than twice the working resolution is rasterized by the PDF renderer as before, without either treatment.
- Ordered (clustered-dot) halftones have few isolated pixels and are not detected.

## 7. Border cleaning

`BorderAndSpeckleCleaner.removeScanBorders` erases components touching several edges, and edge bars up to twice the 14 % strip limit.

**Macro-border fallback** ([`MacroBorderFallback.swift`](../Sources/ScanTailorCore/Binarization/MacroBorderFallback.swift)) removes desk that the standard rules miss: blocks detached from the edge by a white band, or deeper or shorter than the strip rules allow.

- **Detection.**
  - A coarse grid (cell = short side / 64) marks cells dark at a black density of 0.30 or more.
  - From each eligible edge, a scan may cross empty cells for up to 10 % of the page, then must find a solid dark run (solidity at least 0.85).
  - A candidate is accepted when it is deeper than the strip limit, at most 35 % deep, and at least 15 % of the edge long.
  - It must not be **text-like**: at most 15 % of its pixel rows may be blank. Text has line gaps; binarized wood grain (noisy, about 40 % black) and solid blocks have none. Density alone cannot tell them apart.
- **When it runs.** Only when the page's geometry is marginal: `quad:rejected`, a quad with confidence below 0.70, `occluded`, `cornerFallback`, `lowContrastDesk`, a capped or skipped mask, or an override set to `forced`. The gutter side of a split page is never eligible.
- **Overrides.** `--no-border-fallback`, or the page's `borderFallback` set to `automatic`, `forced` or `disabled`.

**Limitations:** a dense halftone or hatched figure with no blank rows, touching an outer edge, on a marginal page, looks like grain. Set `borderFallback: disabled` for that page.

## 8. Content box

**`ContentBoxDetector`** closes the cleaned bitmap (`closeBrick(64, 14)`), without its printed vertical rules (below), clusters it, and keeps the main body plus headers, folios and side notes near it. Rejected clusters go to the overlay in red.

A cluster is a component of the closed bitmap; its ink is that of the connected components of the cleaned bitmap whose pixels lie in it (each is assigned by its seed pixel). Up to v1.1.0 a component went to the first cluster whose bounding box held its centre or met its box, so the box of an L-shaped rim at a paper corner took in the folio and the line ends beside it, and they were trimmed with the rim (finding A4). Each cluster also records the ink of its largest component (`largestComponentPixels`): in text no glyph holds much of its line; a rim, a crease or a smudge is one component.

**Printed vertical rules** (`verticalRules`). A column rule or the side of a frame chains every line that comes within the closing brick of it into one cluster, side notes with them, so the text block would start at the notes. A long thin vertical stroke that stands by itself is therefore erased from the bitmap the clusters are found on, in every mode, and comes back as a cluster of its own, judged like any other, so it is drawn. It is a connected component of the cleaned bitmap that holds vertical runs of ink at least 0.5 in long (a run is thin when it has at most 0.04 in of ink per row and is at least eight times as tall as wide), and whose ink is at least three quarters such runs: a column rule, or one with a letter touching it. A rule joined to rules across (a table, a frame, the rim of a page at a corner) is none of these; its component is left whole. What a rule would have tied to the body stays in, as when the closing chained it: a rule within the closing brick of a retained cluster, and what lies within the brick of such a rule (the cells of a table whose rules stand apart, a note beside a marginal rule), are retained. A rejected cluster that the rectangle of such a chain covers, and that would be erased inside the box, is retained too, but is not listed as marginal print (a row number of a table that the edge-noise step drops stays drawn). Everything else works on the cleaned bitmap as before; but the width trim of pass 2 never trims a cluster that a rule held to the text (the rule with the letters touching it, a cluster within the closing brick of a rule, one wholly under a chain's rectangle; recorded as `ruleChain`), since it was one cluster with the text before.

**Scan-edge strokes** (`scanEdgeStrokes`; session 6). The edge of the scanner glass, of a copier's platen or of a camera slice leaves a thin line a few pixels from the border of the bitmap. Where line ends touch it, the closing fused it with the text, and the box reached the corner of the scan (gury.1866 p13; belmans.1979 p17 to p29, where the box was the whole scan; miranda.2014.01 p4; vasquez.1631 p1). Before the printed rules are sought, such a stroke is cut from the bitmap the clusters are found on, in every mode, as the crease's spine is:

- **What a stroke is:** a run parallel to a border of the bitmap, at least 0.5 in long (an opening by a segment of that length in a strip of 0.03 + 0.06 in at that border, the outside of the bitmap counting as white), whose outer edge lies within 0.03 in of the border, with at most 0.06 in of ink per unit length and at least eight times as long as that.
- **What is cut:** in each row (or column) the stroke spans, the ink from the border to the stroke's inner edge plus 0.01 in. What touches the stroke beyond that stays with its line. Where a ragged or tilted stroke runs on past the ends of its run, what is left of it there goes with it when it lies wholly within the band of the stroke and its pad and within the pad of the cut (the tip at the end of the scan-edge line of cajetan-ii-ii-64-7 p2, otherwise a glyph-sized piece left out of the box).
- **What becomes of it:** each stroke comes back as a cluster of its own, not as a rule (nothing is tied back to the body through it). Down the sides it is a `borderLine`; along the head or the foot it is an `outerEdge` stroke, never taken for a header (it touches the border).
- Print that runs off the border (dictionary lines cut by the camera slice of simpson.1968) holds no such run, nor does a diagonal streak (donagan.1977 p14), nor a printed rule 0.1 in inside the border. On the test corpus the cut changes the box or the text block on 13 pages (gury.1866 p13; belmans.1979 p17 to p29, where only the text block was the whole scan after pass 2; long.2015 p29; miranda.2014.01 p4; vasquez.1631 p1, p5 and p15), and no print leaves the box. Fragments of a ragged paper edge that the cut frees can stand outside the box as pieces of ink left out (vasquez.1631 p1, p15): the page review lists them.

**What sets the box and what is drawn inside it are two questions.** Every rejected cluster carries the rule that rejected it (`rejectedClusters`, with a `reason`, in the detection and in the manifest's `layoutPlan`; `rejectedClusterBoxes` stays as the plain list). `MarginHarmonizer.renderPage` copies the box whole; outside it, it draws only the marks at a line end (below). Inside it, it erases only the clusters whose reason identifies them as not print (`identifiesNonPrint`), and those only where no retained cluster's rectangle covers them:

| Reason | Rule | Erased inside the box |
| :--- | :--- | :--- |
| `creaseSliver` | At the cut of a split scan: a component of the strip taller than 0.3 in (or, where letters are joined to it, its spine, one box per 0.5 in stretch), or a tall, thin sliver hugging the strip. Erased by its own pixels before clustering | yes |
| `edgeStack` | A band of leaf edges (below) | yes |
| `lineArt` | Thin line art on a camera page (strict margins) | yes, by its own pixels: the connected components wholly inside its rectangle. A printed rule that the rectangle crosses (the guide-word rule of simpson.1968 p15 under the rectangle of an outline curve of the page stack) belongs to no cluster, so no retained rectangle would bring it back |
| `borderLine` | A tall, thin line along the left or right edge of the scan (a scan-edge stroke, above, is one) | yes |
| `marginOutlier` | A small cluster more than 8 % of the page width from the text: a smudge, unless the rules for marginal print (below) take it back | yes |
| `widthTrim` | Trimmed in pass 2 because it made the box wider than the book's text block and is not text-like (below) | yes |
| `deskResidue` | On a camera page (strict margins): a cluster larger than a speck outside the body that does not pass as a header, footer or folio. Head and foot paragraphs join the body first (finding C4, below) | yes |
| `isolatedColumn` | A column group cut off from the text by an empty gap, with little ink: an edge texture, a stamp down the margin. Side notes and other print it drops are taken back by the rules for marginal print (below) | yes |
| `gutterStrip` | Larger than a speck, wholly inside the strip at the cut of a split scan (below) | no |
| `speck` | Longer side under 0.06 in | no |
| `outerEdge` | Larger than a speck, in the outer 3.5 % of the scan, not reaching the interior, and not kept as a header, folio or rule (below) | yes, for now (`erasedInsideBox`) |
| `notHeaderOrFooter` | Larger than a speck, outside the body, not placed like a header, footer or folio (nor kept by the rules below) | yes, for now |
| `loneGlyph` | Would be one of the two above, but its longer side is at most 0.15 in and the page is not a camera page: a folio at the corner of the block, a one-letter word at the start of a line | no |
| `blankPage` | The page was laid out blank | nothing is drawn |

`outerEdge` and `notHeaderOrFooter` are not identified as non-print; drawn, they brought download stamps back (a vertical stamp down the margin of boyle.1978, slivers of "Digitized by Google" at the foot of vasquez.1614), so they stay erased until the rules for folios, side notes and stamps decide them (findings A1 to A3 and 2.3). A cluster of the size of a glyph or two is too small to be such a stamp, and is drawn (`loneGlyph`). Being small is no evidence that a mark is not print: the full stop after a raised footnote figure, a quotation mark between spaces and the dot of an i are specks by their size. Up to v1.1.0 the page was drawn only from the rectangles of the retained clusters, which erased such marks on 73 pages of the test corpus.

- **The strip at the cut** of a split page, 4 % of its width:
  - A component of the strip (cut out of the page) taller than 0.3 in is erased by its own pixels before clustering, and reported as `creaseSliver`: no glyph is that tall; a crease, a shadow band or a table rule is. Except a component at most 0.5 in tall and less than twice as tall as wide (that is not a shadow band): a crease is a line, and such a component is a group of glyphs joined to one another (on simpson.1968 p12 a pilcrow and the first letters of the two lines under it, 0.27 × 0.32 in) or a curved stroke across the strip (p13); it stays on the page and is clustered like any ink. So is a component of the page that hugs the strip, at most `max(24 px, strip width)` wide and at least `max(48 px, 1/15 of the page height)` tall and three times as tall as wide.
  - Letters that touch the crease or its shadow are part of its component. So only the crease's **spine** is erased (`creaseSpine`): its running centre `c(y)` is the peak of the component's column counts over ±0.15 in of rows (the middle of the plateau within 80 % of the peak), smoothed by a running median over ±0.05 in so it follows a tilted or bowed crease; its running width `w(y)` is the lower quartile, over ±0.15 in of rows, of the widths of the runs that hold `c(y)`, so rows widened by a joined letter do not count. The pixels whose centres lie within `w(y)/2` plus 0.004 in of `c(y)` are erased. Of what is left, a piece taller than 0.3 in (a second crease line, a shadow flank) is erased too, and so is a crumb of the crease's ragged edge (a piece that reaches no farther past the erased band than the larger of 0.01 in and `w(y)/2`). Every other piece stays and is clustered with the page: a letter fuses with its line and sets the box; a piece wholly in the strip that fuses with nothing is a `speck` or `gutterStrip` as below. The spine is reported as `creaseSliver` in one box per 0.5 in stretch, so a tilted spine gives narrow boxes, and the pieces of glyph height (0.04 to 0.3 in) that stayed and belong to a retained cluster (the cluster that holds the piece's pixels: letters that fused with their line; not the slivers of a shadow flank that join nothing, even where they lie inside the box of a paragraph) are recorded in `creaseJoinedPieces` (in the plan `creaseJoinedPieceBoxes`) for the loss kind `crease`. The component is erased whole, as before, when it has no spine to speak of (`w(y)` at least half its width in at least half its rows: a shadow band or a blob), or when no piece 0.04 in tall or larger than a speck stays, or none of them belongs to a retained cluster (nothing but slivers of its shadow was joined to it; the page is then detected again with that crease erased whole, so its crumbs are not drawn). Up to v1.1.1 the whole component went, and with it the first letters of the lines beside it.
  - Everything else in the strip stays. A glyph within the closing brick of a line fuses with it, as anywhere else on the page, and sets the box with it.
  - A cluster wholly inside the strip does not set the box: it is a `speck` by its size, or else `gutterStrip`. It is not taken for a column of numbers (the dots of a gutter shadow are glyph-sized and stacked) nor for a header or folio (below). A `gutterStrip` cluster is drawn where the box reaches over it: a short line or a guide word that stands wholly in the strip.
  - Up to v1.1.0 the whole strip was blanked before clustering, which cut straight the line ends that reach into it (finding C1, 29 pages of the test corpus).
- **Headers and folios in the outer edge strip** (finding A1). A book scanned tight at the head has its running headers and folios in the outer 3.5 % of the scan, where they do not reach the interior; a folio at the outer end of a header line can lie past the body's columns. After the header test, the clusters it rejected as `outerEdge`, `loneGlyph`, `notHeaderOrFooter` or `deskResidue` are tried again, until nothing changes, by three rules. A cluster of *text height* is 0.04 to 0.3 in tall and at most three times as tall as wide. A cluster that touches the border of the scan (within 3 px) or lies wholly in the strip at the cut is never kept.
  - **A, the edge strip:** wholly in the top or bottom edge strip; of text height; inside the body's columns (± 4 % of the width; being centred on the page is not enough); at most 0.35 in from the body; with at least a quarter of the ink of a cluster; on a camera page it also passes the header test of strict margins; at the foot at most 0.75 in wide (a folio, a signature mark, a catchword: a wide line in the bottom strip is far more often a download stamp such as "Digitized by Google").
  - **B, the line of a header:** of text height and wholly above or below the body; level with a header or footer kept so far (a retained cluster outside the body, at most 0.3 in tall, wholly above or below it, that shares at least half the height of the smaller of the two); inside the columns of everything kept so far (± 4 %). In the bottom strip it too is at most 0.75 in wide, so a stamp level with a folio stays out.
  - **C, the rule of a header:** a thin horizontal line (under 0.04 in tall, at least 0.5 in wide) within 0.12 in above or below a header or footer kept so far, overlapping it horizontally.

  On flannery.2001 scan 15 A keeps the header, C the rule under it, and B the folio left of the body's columns.
- **Edge noise:**
  - A column group cut off from the text by a gap of at least 1 % of the width, and holding less than 20 % of the ink, is dropped (page-edge textures, scanner noise).
  - Except a header or folio: a cluster of text height wholly above or below the kept body rows and inside the kept clusters' columns (± 4 %), such as a folio at the head corner of a narrow block.
  - Except a column of numbers (`marginalGlyphColumn`): the page and section numbers of a table of contents, or marginal line numbers. It needs at least three clusters within 0.5 in of the text, each at most 0.3 in tall, 0.75 in wide and three times as tall as wide, stacked with blank space between them (filling at most 60 % of their height), in a column at most 0.75 in wide. The same test runs before this step on the clusters set aside so far (in the outer edge strip, or as margin smudges) that lie level with the body and are larger than specks, so a column of numbers on a tightly cut scan is kept too.
  - Columns inked over at least 70 % of the height are erased (rules, streaks).
- **Marginal print** (findings A2, A3): side notes, marginal references and line numbers, contents labels and page numbers, a word of a title that sticks out. The rules above judge a cluster beside the text by its distance and its ink; this one asks whether it looks like type. It runs after the edge-noise step and before the marks at a line end.
  - Each cluster records its pieces (its connected components): how many hold at least 20 px at 600 dpi (`pieceCount`), and the ink-weighted median height and width of their boxes (`pieceHeight`, `pieceWidth`: the size under which half the cluster's ink lies, so dither crumbs do not move it as they move the plain median).
  - **The text block** (`textBlockBox`, in the plan too): its columns are the commonest left and right ends (bins of 0.02 in, the outermost column on each side) of the wide retained lines (at least 0.8 in and a quarter of the body wide, level with the body); its rows are the body's. With fewer than three wide lines it is the body box.
  - **Candidates:** clusters rejected as `marginOutlier`, `isolatedColumn`, `notHeaderOrFooter`, `outerEdge`, `loneGlyph`, `deskResidue`, or `speck` with a longer side of at least 0.03 in, whose centre lies left or right of the block's columns and whose rows meet the block's rows. Each carries its cluster in `rejectedClusters` (`cluster`, `passesPositionalTests`), so the book-level model below can judge it without the bitmap.
  - **Glyph-like** (`isGlyphLike`): text-like (the width trim's test), pieces 0.04 to 0.3 in tall (`pieceHeight`), not thin (box at least 0.015 in wide, `pieceWidth` at least 0.012 in), not a vertical run (two or more pieces, taller than 1.5 times its width and than 0.15 in: text or marks running down the margin), and, if of one piece, neither a sliver (more than four times as tall as wide: an edge or a shadow) nor a blot (ink at least 75 % of its box, no taller than 2.5 times its width, both sides at least 0.04 in: a blot or a tab). A lone "l" or "1" falls to the sliver test; the page review lists such a stroke (at least 0.015 in wide) among the ink left out (`outside`) although it is narrower than print-sized.
  - **Positional tests:** not wholly in the strip at the cut, not touching the bitmap border (3 px), not in the column of a run down the margin (sharing half its width with a candidate at least 0.3 in tall, three times as tall as wide, of three or more pieces: a vertical stamp, a streak).
  - A glyph-like candidate that passes them is retained when it is **level with a retained line** (its vertical centre within 0.06 in of the rows of a retained cluster at most 0.35 in tall: a line, not a paragraph whose lines fused), or **stands in a stack** of three or more such candidates on its side whose left or right ends agree within 0.05 in, one below another at gaps of at most 0.5 in (a column of page or line numbers, however far from the text). A candidate of one piece more than 0.75 in from the block counts as level only when another level candidate on its side shares its left or right end within 0.05 in (a one-digit page number in a column too sparse to stack, flannery.2001 p1); single specks level with a line far out in the margin are paper-edge dots and show-through far more often than print (on the calibration table this drops 3 junk clusters on flatbed pages and 4 on camera pages, and no print). On a camera page only the level rule counts, and only within 1.0 in of the block: the margins of a photo hold desk residue and show-through, which stack as readily as numbers. On a camera page a candidate of one piece needs that partner at any distance from the block: of the one-piece candidates of the calibration table on camera pages, 200 are junk and one is print, and that one is not level (once head and foot paragraphs joined the body, a fragment of the paper's rim 0.65 in from the block came in on torrell.2015 p11, and a mark of the fore-edge 0.23 in out on p2).
  - The retained clusters wholly beside the block's columns, level with its rows, are listed in `marginaliaBoxes` (in the plan too), whichever rule kept them.
  - On the calibration table of session 4 (1,514 rejected clusters beside the text of run fix-s3b, each labelled print or junk by eye) the page rule keeps 183 of 188 print clusters and 23 of 857 junk clusters on flatbed pages, and 37 of 38 print and 16 of 273 junk on camera pages (simpson.1968 left out). Of the five flatbed print clusters it does not retain, four are drawn all the same (a line-end hyphen, a dash and an i-dot inside the box as specks, a two-line row number of a table under a retained cluster); lost is a lone contents number level with no line and in no column (the page is listed in "Pages to check"). The camera one is a list number at the block's left edge, erased inside the box by the edge-noise step (listed).
- **Marginalia zones of the book** (`ContentBoxDetector.learnMarginalia`, `applyMarginalia`), after pass 1, on the results in their final coordinates (camera pages resampled), before pass 2. On each side the glyph-like `marginaliaBoxes` of every page that have two or more pieces and share rows with a line of the body (not with a running header standing apart above it: a folio beside the header recurs at a steady gap too), not in the column of a run down the margin, their far end at most 1.0 in out, give a gap from the block's edge and a far end (gap plus width). Only pages whose text block is at least 0.92 of the median text-block width of the book teach: the labels and numbers beside the narrow block of a cover, title, contents or appendix page are not side notes. When the items stand on at least 3 pages (2 in a book of fewer than 5 pages with a text block), the side has a zone: from the 5th percentile of the gaps to the 95th percentile of the far ends, widened by 0.03 in. On every page a rejected candidate of two or more pieces that is glyph-like, passed the positional tests, lies wholly inside the zone of its side and within the block's rows (0.2 in of slack) is retained, level with a line or not: the second line of a side note, a marginal number. Download stamps recur at a steady gap too, but they are vertical runs and never teach a zone. Specks of show-through that the page rule kept recur beside the text of some books (anscombe.1963, vasquez.1631, vasquez.1614) and still teach a zone there; no evidence test tried (three or more pieces, items on 15 % of the pages, both) kept the zones of liguori.1905, lugo.1893, SLE.2, EN and pellegrino.1988 and dropped those. On the test corpus the zones put back only junk (16 clusters when one-piece items taught and were put back, 2 now) and no print: on the books with side notes the page rule had already kept everything they would have put back. So a one-piece candidate is never put back by a zone; the zones are still learned and recorded, for the side margins. The zones go into the manifest (`marginaliaModel`: per side `fromInches`, `toInches`, `pageCount`), and they set the side margins of the canvas (§13). Pages whose content box is set or nudged by hand neither teach nor get a zone (a nudge becomes an absolute box in the stored manifest, and the zones must not change between a run and the next run from it).
- **Widths without the marginal print** (`contentBoxWithoutMarginalia`, `sourceContentBoxWithoutMarginalia` in the plan): the union of the retained clusters that are not marginal. Every statistic of the book's text width measures it: the camera text-block scale, the width prior and the trim of pass 2, the consensus sizes (§12), the scale probes of the pre-raster check, and the "box N in wide/tall" reasons of "Pages to check" (there the width of a page is that of its text block, the columns of its body lines, so side notes do not make it wide). A camera page with a side note would otherwise be squeezed sideways to the book's width, and a page with notes taken for a wide page. The box that is placed and drawn still holds the notes, and so does the region the running-header detector profiles: a folio beside the header can be listed as marginal print, and the header's line needs it.
- **Page-edge stacks** (`edgeStackBands`): the edges of the following leaves, seen beside the outer margin. A band is erased before clustering when it meets all of these tests:
  - it lies in the outer third (left of a verso, right of a recto, either side of an unsplit page);
  - its pieces are at least four times as tall as wide, span 80 % of their 0.5 in strips, and cover 40 % of the page height;
  - it averages 1.5 lines per strip, so a single rule is kept;
  - it is at most a quarter of the page wide, with at least half its ink in such pieces, so ruled tables are kept.

  The band grows over broken leaf edges within 0.15 in and is padded by 0.05 in.
- **Specks:** marks whose longer side is under 0.06 in neither set the box edges nor count as rescued headers or folios. They are drawn when they lie inside the box.
- **Marks at a line end** (`hangingMarks`; `layoutPlan.hangingMarkBoxes` in the manifest): a speck outside the box, level with a retained cluster larger than a speck and within 0.2 in of its left or right side, is taken for that line's punctuation (hanging punctuation, a stop after a footnote figure at the end of the longest line; the closing brick alone reaches 0.107 in). So is a speck that sticks out of the box and meets the box of such a retained cluster (dust or a broken descender under the last line: it is not connected to the line, so it is not part of its cluster). It is drawn where it stands, in the margin, and does not widen the box: on the test corpus most such specks are dust, and a box that followed them moved the text and changed the page size of whole books. A box set by hand draws no hanging marks.
- **Strict margins** (`Configuration.strictMargins`, camera photos, not flat copies): drops line art and keeps only headers and folios close to the vertically merged text block.
  - **The text block** (`textBlock`) is found on the page closed with a brick four times as tall as the usual one (64 × 56 px at 600 dpi). Its core is the heaviest block, grown by the blocks with at least 10 % of its ink that share at least half their rows with it (further columns).
  - **The join** (finding C4). A head or foot paragraph behind a blank line or two (a heading, the first lines of a page, a closing section) is a block of its own. Up to v1.1.2 its lines had to pass as running headers within 4 % of the body's height, and were erased as `deskResidue` (torrell.2015 lost up to 16 lines a page, keenan.1993 p1 its title and two paragraphs). Now a block joins the text block when all of these hold:
    - it lies above or below the core: it shares at most half its rows with it (a block beside the core, such as the facing page's bleed, another column, side notes or the desk's edge down the side, is left to the other rules);
    - at least half its width lies within the core's columns widened by 0.15 in on each side;
    - it is within 4 in of the text block so far, so blocks chain (a heading, then a paragraph);
    - it looks like type (`joinsAsType`): at least 6 pieces (connected components of 20 px or more), their ink-weighted median height 0.03 to 0.25 in, the largest piece at most 15 % of the block's ink, and the ink 8 to 60 % of the block's box. On the camera pages of the corpus text measures 36 to 122 px tall, 0.4 to 11 % and 0.10 to 0.24; the grid of a cutting mat 128 to 152 px, 0.27 to 0.44 and 0.05 to 0.07; a paper or desk band has a largest piece of 0.54 to 0.62; a shadow, a finger or a blot is one piece. Thin strokes (the paper's rim, printed rules) were erased before as line art and never count.

    The nearest such block joins first, and the test is repeated until none joins. The clusters at least half inside the grown text block are the body.
  - **The header test**: a cluster outside the body passes as a running header, footer or folio when it is not sparse line art, no taller than twice its width, inside the body's columns (± 4 % of the width) or centred under the body, within 4 % of the body's height of it (at least 28 px at 600 dpi), and holds a quarter of the ink of a cluster. A cluster that passes only because the body grew by the join must also look like type by itself (`looksLikeHeaderType`): 0.04 to 0.30 in tall and at most three times as tall as wide, not touching the border of the scan (3 px), and, when wider than 0.5 in, its largest piece at most 30 % of its ink (at most 50 % when 0.25 to 0.5 in wide), or, when narrower (a folio), its ink at least a quarter of its box. Without it, 4 % of the taller body reached the bands of a cutting mat, rim strokes and the paper's edge at the head of the torrell.2015 photos. A cluster that fails is `deskResidue`.
  - **The header test once more, after marginal print.** The header test measures the columns on the body alone, before the rules for marginal print (below) take back a column of dates or numbers beside it. So when marginal print was kept, the clusters rejected as `deskResidue` that lie wholly above or below the body's rows are tested again, with the columns of everything retained by then (marginal print included), and are retained when they pass and also look like type by themselves (`looksLikeHeaderType`, as above). This keeps the header "CHRONOLOGIE SOMMAIRE" above the column of dates on torrell.2015 p2. (On p1 the running header joins the body, so the folio 422 beside it is level with a line of the body and the rules for marginal print keep it; without the join this test keeps it.) Clusters beside the body's rows are not tested again: there a photo holds slivers of the desk and of the facing page.
- **Width trim (pass 2):** `refineWithCanonicalWidthPrior` runs on a page whose box is more than 10 % wider than the book's text width (`canonicalWidthPrior`). It finds the window of the allowed width that holds the most ink. If the window holds at least 80 % of the ink, the clusters not wholly inside it are trimmed (`widthTrim`), but only those that are not text-like:
  - a tall sliver: taller than 0.35 in and at least three times as tall as wide;
  - a thin line: under 0.04 in thick and at least 0.5 in long;
  - one dominant component larger than a glyph: the cluster's largest connected component holds at least half its ink, and the cluster is taller than 0.35 in or wider than 1.5 in (a rim, a crease, a thumb mark, a blot; in text no glyph holds half of its line or block). It does not apply when the largest component is not known;
  - sparse line art: ink under 3 % of the bounding box, the longer side at least 0.5 in.

  Marginal print (`marginaliaBoxes`) is left out of the trim: the width tested is that of the box without it, the window is sought over the other clusters, and a marginal cluster is never trimmed, so a page that keeps its side notes is not trimmed for them (a printed bracket beside its text would go with the trim, unreported).

  A cluster that a printed rule held to the text (`ruleChain`, above) is never trimmed. Every other cluster stays wherever it lies, and the box is the union of what stays. The page may then stay wider than the book's block, and "Pages to check" reports it (`box N in wide`). On the test corpus the old trim, which dropped everything outside the window, fired on 8 pages and took print from each: text lines longer than the block, a caption, a block of a contents list, a title word, a folio. On the synthetic probes it dropped marginal line numbers and overlong lines. Losing print is worse than keeping a little junk.
- **Content overflow:** a page whose only outlier kind is `contentOverflow` is trimmed to the book's text width by the same rule, and the consensus (§12) is run again.

A dithered gutter shadow in a 1-bit scan no longer swells the box: it is removed before thresholding (§6, 1-bit scans).

### Flags: low confidence and pages to check

**Low confidence.** A page's confidence (`PageConfidenceTerms`, stored per page as `confidenceTerms` in the manifest) is the lowest of three terms, none of them floored:

- `split`: the confidence of the spread split (1 for a scan that was not split);
- `skew`: the confidence of the skew peak (§5); it is 1 on a page without a content box and on a page whose applied angle is under 0.05 degrees, where a weak peak moved nothing;
- `detection`: the share of the clustered ink that the content box retains.

A page is flagged below 0.75 (`lowConfidenceThreshold`). `inspect --pages` names the weakest term: `LOW-CONF(split)`, `LOW-CONF(skew)` or `LOW-CONF(detection)`.

**Pages to check** (`ScanTailorCLI.reviewFindings`, run after the pipeline from the manifest). A page is listed for its box, for its registration, or by the loss guard.

- Box: wider (by its text block) or taller than 1.08 times the median of the book (the message reads "text block N in wide (typical M)" where the width measured is the text block's, "box N in wide" where the page has none); or, when the page is not wide by that test, a retained cluster beside the text block that is junk or a stamp. Only a retained cluster that is not marginal print and lies wholly beside the text block counts: one that crosses the block's edge is a line, a rule, a heading or a table running on from the block, and a folio or a running head stands above the block's rows. The page is listed when such a cluster stands level with the block's rows and farther out than the farther end of the book's marginalia zones plus 0.25 in (0.25 in in a book without zones): "box N in wide, its text block M in: a piece stands X in beyond the text block at the left/right, farther than side notes stand"; or when it stands at the same place (within 1 px) on at least 3 other pages: "a mark that recurs on N pages is drawn beside the text (a download stamp?)". The two texts are joined when both apply. A box that starts within 0.05 in of the top of the scan is listed too. Not for a page with a manual box.
- Own page: a box larger than the book's page, which got a page of its own (§13, `ownCanvasReason`). Nothing is lost, so it has no loss kind; the message asks to check that the box holds only print.
- Fit shift: the page's text was moved by 0.1 in or more (`marginalFitShiftPixels` in the plan, §13) so that marginal print outside the side margin stays on the page. Nothing is lost, so it has no loss kind; the message names the distance and the direction.
- Registration: `ambiguousTop`, `lowConfidence`, `shiftTooLarge` or `sinkage` on a page placed by box top or preserved, and `clamped`, on a book with at least three header pages.
- Registration move: a page registered on the header or body line (§14) that registration moved by more than the placement snap of rule V (§13; 0.1 in where rule V did not apply), in any book: "registration moved the page N in down (more than the snap, M in); check its head against its neighbours'". Not on a page whose anchor an adjustment forced (`override:anchor`), nor on a clamped page, which has its own line. The page's anchor or the book's line may be wrong.
- Loss guard: ten kinds, reported in `lossKinds`. Sizes are in units of the body's core height `c` (the height of a lower-case letter, from the running-header model; 0.06 in if it is missing or outside 0.03 to 0.12 in).

| Kind | Fires when |
| :--- | :--- |
| `desk` | The desk mask removed at least 55 % of the scan. |
| `blank` | The page is laid out blank (no content box), but a rejected cluster of print size was found on it (`blankPage` clusters count here). On a page the blank check laid out blank (nothing but specks and streaks) a streak (at least three times longer than wide and at most 0.04 in thick, as the reports round it: under 0.045 in; also in the 0.1 in edge band the check does not look at) does not count, nor does a long `blankPage` cluster that lies wholly 0.1 in inside the page, where the check saw its pixels (a slanted hairline has a wide box; `blankEvidence.pageSize` gives the band), or that reaches into the band when the band holds nothing of type size that is not a streak (`blankEvidence.edgeBandMarks` is 0: donagan.1977 s14's hairline runs into it). A compact `blankPage` cluster of print size counts (a folio the check missed), and so does a thicker cluster, such as a line of type in the edge band (review B F1, F2). A possibly printed page is reported as such and judged like any page. |
| `outside` | A rejected cluster of print size lies outside the box and is not drawn. |
| `trim` | The same, rejected as `widthTrim` (taken for a rim, a rule or line art; print joined to it may be lost). |
| `erased` | A rejected cluster of print size inside the box is erased (its reason is erased inside the box) and no retained cluster covers it. A drawn cluster never counts; a speck or a lone glyph is kept also under the rectangle of an erased cluster. |
| `gutter` | At least three `gutterStrip` clusters the height of a text line (0.5c to 2.5c) lie level with the box and not wholly inside it (inside the box they are drawn). |
| `crease` | At least three pieces of print that were joined to the crease at the cut and stayed when only its spine was erased (`creaseJoinedPieceBoxes`) lie level with the box: the part of a letter that lay under the spine is lost, so the letters beside the crease may be shaved. The message names the edge of the box. |
| `overflow` | The box runs past an edge of the canvas by more than 0.01 in. |
| `flush` | A margin of the box on the canvas is at most 2 px (and not an overflow), or, at the head or foot, at most the edge clearance plus 2 px (the clearance is the fit's 0.05 in, or the book's margin there when smaller; the manifest records it as `marginalFitClearancePixels`). A margin that is no smaller than the book's frame's is not flush, so margins of 0 give no `flush` line. The message says "touches" the edge for a margin of at most 2 px and "stands at" it for the others (a box pushed in to fit is left 0.05 in clear of the head or foot), both joined with "and" when both occur. |
| `hang` | A mark at a line end (`hangingMarkBoxes`) is drawn past the canvas. |

A rejected cluster is of print size when it is 0.6c to 6c tall and at least 0.4c wide, or taller than 6c and at least 2.5c wide (a block). Reasons that never mark print (`speck`, `blankPage`, `creaseSliver`, `borderLine`, `edgeStack`, `unspecified`) are skipped. A rejected box seen at the same place (within 1 px on all four edges) on at least three other pages is a stamp and is skipped too. A page with a manual box gets no cluster kinds (`outside`, `trim`, `erased`, `gutter`, `crease`; nor `blank`), only `desk`, `overflow`, `flush` and `hang`. A manifest without rejection reasons gets no cluster kinds.

Each finding carries an adjustments entry when the page has an automatic box: the box widened to take in every `outside` and `trim` piece, or else the current box when another box reason or `erased`, `gutter`, `overflow` or `flush` fired. Check it against the page before use.

What the stamp rule skips is reported once, not per page: `inspect --pages` and the end of a run print `Recurring marks not drawn (taken for stamps): ...` with the number of marks, the pages and the largest mark (`recurringMarks`). It does not list a page in "Pages to check". If one of the marks is print (a running header at the same place on every page of a born-digital PDF), set `contentBox` on those pages.

The CLI writes an overlay (`page-NNNN-diag.png`) for every low-confidence page and every page listed in "Pages to check"; `--all-diagnostics` writes all.

## 9. Camera text-block scaling

**`TextBlockScaleNormalizer`** scales each camera page (not a flat copy, §3) so its full text block matches the book's median, before header detection and layout:

- Width and height are scaled separately, each between 0.8× and 1.25×.
- Short full-width pages keep the book's aspect; other pages keep the aspect from their photo.
- Content-box edits refer to the scaled page. `PageProcessingRecord.textBlockScale` records the factors.
- `Configuration.cameraTextBlockScaling = nil` turns it off.

With it, Simpson 1968 lays out all 16 pages at 0.50/0.50/0.25/0.25 in.

## 10. Blank pages and covers

- **Blank verdict** (finding C6): checked on every page whose ink density is below `blankPageInkDensityThreshold` (1 %), whether or not blank pages are pruned. On a page holding only specks, the ink of page-edge stacks is subtracted first.
  - `BlankEvidence` measures the cleaned page: **glyphs** are 8-connected components 0.025 to 0.25 in tall, 0.006 to 0.6 in wide, no wider than four times their height, at least 8 % inked and 40 px (at 600 DPI), not within 0.1 in of the slice's edge; a **row** chains glyphs from left to right (each within 1.5 heights of the row's end, overlapping it by half a height, at most three times taller or shorter), and counts only when the median width over height of its glyphs is at least 0.3 (a stack of leaf edges is not a row); a **picture** is a component at least 0.2 in on each side, no more than five times longer than wide, at least 5 % inked and with at least 0.04 in of ink across its longer side (not a slanted streak), away from the edge.
  - A **mark** is a component away from the edge, of at least 40 px (at 600 DPI), whose bounding box is at least 0.08 in long (the digits of an 8 pt folio) and that is not a streak. The extents of a component along the principal axes of its pixels are `sqrt(12 λ) + 1` px for the two eigenvalues `λ` of their covariance (the length and width of a bar); a **streak** is one straight stroke, slanted or not: at least 3 times longer than wide and at most 0.04 in wide (a scanner streak, leaf edges, a hair, a fibre, a rule). Anything shorter than 0.08 in is a **speck**. A figure in outline, a curve that closes, a digit other than a plain "1", a blot spreads in both directions and is a mark. A lone sans-serif "l", "I" or "1" cannot be told from a piece of a streak by its shape, and counts as a streak.
  - **Small figures** (review B F1): a folio of figures under 0.08 in (old-style figures, 8 pt digits) or of "1"s is neither a row nor a mark. A **figure of type size** is a component away from the edge, of at least 40 px (at 600 DPI), 0.045 to 0.25 in tall, at least 0.006 in wide, at most 1.2 times as wide as tall and at least 10 % inked. Two figures side by side make a **pair**: two streaks (a "11") must be of one height (within 15 %), level at top and bottom (within a tenth of the height), of one width (within 1.5 times) and 0.15 to 1.2 heights apart; any other two must be within 1.5 times in height, level at the top or at the bottom (within 0.15 of the height; old-style figures rise and descend) and at most 0.6 heights apart. A **small glyph** is a figure that is not a streak, 0.05 in tall or more and shorter than a mark, at least 0.3 times as wide as tall, at most 60 % inked, and whose largest square of solid ink is at most 0.3 of its height (strokes, not a blot). A lone "1" is still a streak.
  - **Printed rules** (review B P5): a streak at least 0.5 in long within 5 degrees of horizontal (a separator, the lines of a ruled page). Every streak on the 21 blank pages of fix-s6a (scanner streaks, leaf edges, hairs) stands within 15 degrees of vertical. A page of vertical rules alone is not caught.
  - A row of at least 5 glyphs (a line) or a picture: **not blank**, whatever OCR reads (SLE.2 scan 16: a line that Tesseract read and Vision did not). Otherwise the page is blank unless OCR reads a word (confidence at least 0.60, with a letter). With `--no-ocr` (or when OCR fails) the page is blank only when it holds nothing but specks and streaks: whatever makes a page possibly printed (below) keeps it as content.
  - Calibration (every page under 1.2 % ink of the 26 samples, 35 pages, cleaned slices of the s5 runs): every page with print has a row of at least 7 glyphs (SLE.2 s16 11, donagan.1977 s16 7, pilsner.2006 s5 "This page intentionally left blank" 30, vasquez.1631 s6, faint, 14); every blank page has at most 2 (dust, a scanner streak's specks, leaf edges). Pictures occur only on pages that also have a line. No blank page has a mark: the longest piece on a blank page that is not a streak is 0.072 in (a blot on a scanner streak, belmans.1979 s1L), and every streak on one is at least 3.7 times longer than wide and at most 0.030 in wide (singer.1994 s5, donagan.1977 s14, long.2015 s14L and s16L, flannery.2001 s16, vermeersch.1934 s1L). Small figures, on the 21 pages laid out blank or left out as blank in run fix-s6a: no pair and no small glyph. The nearest are pairs of leaf-edge fragments (long.2015 s3L and s14L: 1.3 times taller one than the other, or touching), dust 0.045 to 0.048 in tall (long.2015 s16L, vermeersch.1934 s1L) and blots 66 to 80 % inked (belmans.1979 s1L, vermeersch.1934 s1L); every low-ink page with print has dozens of pairs.
- **Possibly printed:** a blank page that holds more than specks and streaks: a row of 3 or 4 glyphs (a short word?), a mark (a lone number such as "12", a figure in outline), a pair of figures of type size (a folio in small figures, "11"), a small glyph or a horizontal rule (`ruleCount`, `longestRule`, `BlankEvidence.possiblyPrinted`, `markCount`, `largestMark`, `figurePairs`, `figurePair`, `smallGlyphCount`, `largestSmallGlyph`). Left out at an end, it is recorded with `possiblyPrinted` and its `blankEvidence` in `PrunedPageRecord`, its reason says so, and "Pages to check" lists it as `left out (sN)` (page 0 in the JSON finding), with the entry `"sN": { "keep": true }`. Kept, it is drawn as found (not laid out blank), listed, and its clusters are judged by the loss guard like any page's. No page of the samples is possibly printed. The reason of a blank page left out reads `blank page before the first page with print` (or `after the last`) with its ink in percent and `no line of print, and OCR read no word`, or `nothing but specks and streaks, OCR off` with `--no-ocr`, or `nothing but specks and streaks, OCR failed` when the OCR engine threw (`SliceOutcome.ocrFailed`, review B D3).
- **A kept blank page is laid out blank** (`blanked`): no text block, no skew, no black pixel, in both scopes. Before, only a page whose clusters were all under 0.1 in tall was blanked, and a streak or leaf edges were drawn (singer.1994 p5, donagan.1977 p14, long.2015 s16L). Only a page that holds nothing but specks and streaks is laid out blank. The page record keeps `blankEvidence`; "Pages to check" does not count its streaks as print, but counts its compact clusters of print size (see the `blank` kind). An edited content box keeps the page as content. A page with no content box is never a size outlier; it takes the book's canvas.
- **Camera spreads:** the camera paper mask is not applied when the paper outline of a landscape scan starts past 40 % of its width or ends before 60 % (it lost one page: keenan.1993 scan 1, whose advertisement page was masked as desk). The desk photos of the samples have the paper from at most 20 % to at least 78 %.
- **Pruning:** blank pages are dropped **only before the first and after the last page with content**, as from partial scans or stripped covers. Blank pages between content pages keep the recto/verso order. `--no-auto-prune` keeps them all.
- **Scope** (`--scope`, rulings R5 and R6): `substantive` (the default) keeps the book's pages, from the first front-matter page to the last page with text; `cover-to-cover` keeps every scan and is `--no-auto-prune --cover-handling keep`. A `--no-auto-prune` or `--cover-handling` given on the same command line wins over what the scope implies, in any order; so does one in the adjustments file's `book` section when the scope comes from that section too. A `--scope` on the command line wins over the `book` section: it sets cover mode and pruning as it would without the file, unless the command line names them (the command line wins over the file, as the README says). The manifest records `scope`, `coverHandling` and `autoPruneBlankPages`; a complete manifest given to `--apply-manifest` takes all three from it, unless the command line names them (a `--scope` on the command line sets the other two it does not name), so its pages are reproduced (review B5; a manifest written before they were recorded changes nothing).
- **Library cover sheets** (`CoverSheetDetector`): dropped by `auto` and `sheets` when the OCR text of the first two or the last scan contains a fixed phrase of JSTOR, Project MUSE, Google Books or the Internet Archive. Per-page watermarks ("Digitized by Google", Project MUSE's stamp) do not count. With `--no-ocr` no sheet is found.
- **Covers** (`SheetGround`, `BookEnds.covers`): only the first and the last scan of the PDF are tested (on a landscape scan, its outer half: the left half of the first scan, the right half of the last), and no scan when the run does not hold the PDF's first or last scan (`--page-range`).
  - Pass 1 measures every source scan before rectification: a grid of about 40 blocks across the shorter side, each block's level the 90th percentile of its gray (the paper on a page of text, since type never fills a block; the ground on a cover). The book's paper level is the median over all scans of the inner blocks' median.
  - **Not a paper page**: the inner blocks' median (inside a 12 % inset) is under 60 % of the book's paper, at least 60 % of the inner blocks and 50 % of the ring between 3 % and 12 % from the edges are darker than 60 % of it (a plate keeps a margin of paper).
  - **Odd-sized with a dark area**: odd-sized as `BookEnds.printedCoverScans` finds (8 % from the median, at least five scans) and at least 5 % of the inner blocks dark **on the sheet itself**. An odd-sized sheet of plain paper (a title page cropped otherwise, a page of text) is kept: a kept cover is the lesser error.
  - **A dark surround is not the sheet's dark area** (review A2; `SheetGround.Region.sheet(below:cut:)`): the measure keeps every block's level. A side of the frame is *open* when under half of the middle third of its outermost line of blocks is dark (the fold of a spread's half is not frame). A desk or a copier's black border borders the paper on every side, or on all but one where the paper runs off the frame; then the dark blocks joined to the frame (4-connected) are the surround, and only the dark blocks not joined to it count. A cover's printed bands leave at least two sides open (singer.1994 p1: left and right; p16: left and right). On the samples this removes the surround of pellegrino.1988 s1L (23 % dark, none on the sheet), torrell.2015 s1L and s6R and hofstadter.1970 s1 and s16; none of them is odd-sized, and the five covers are found as before. A cover photographed on a desk whose dark picture runs to the jacket's edge is joined to the surround and is kept, the lesser error.
  - **A page on a desk is not a cover, however dark** (review B1): a scan bordered as above with a fifth or more of its inner blocks light (`CoverLimits.borderedPageLight`) is not *not paper*: a small page photographed on a large desk, at the end of a book whose other photos fill the frame, passes the ground, dark and ring tests. The corpus's covers have at most 8.5 % light (pilsner.2006 p1); on every scan of the samples but simpson.1968 the rule refuses none. With fewer than three measured scans no cover is found: the median of two is the brighter one, and a dim first photo would be judged against the best exposure.
  - On the 26 samples the test finds exactly the five covers (anscombe.1963 p1 and p16, pilsner.2006 p1: not paper, ground at 22 to 46 % of the paper, 90 to 99 % dark; singer.1994 p1 and p16: odd-sized, 14 and 25 % dark). The nearest other end scan has its ground at 89 % and 29 % of its blocks dark (a camera photo's desk, a photocopy's black surround), none of it on the sheet, and none of those is odd-sized.
  - `auto` drops covers and sheets, `sheets` only sheets, `keep` nothing. A page with any edit in the adjustments file is never dropped.
  - **A cover that stays is drawn whole**, whatever keeps it: `keep`, `sheets` or `cover-to-cover`, or an edit for its scan in the adjustments file under `auto` (`"keep": true` or any page edit; the scan is processed again as a cover after the pages are numbered, with the slices that were numbered, review A4). Its scan is processed again (`ScanJob.cover`, part of the scan's cache key) without the paper-quad rectification, the desk mask and the camera steps, which take a dark or printed ground for desk and cut the cover to fragments (finding C5); a whole cover is not split. A cover that is half of a spread (the outer half of the first or last scan) leaves those steps to its scan: the scan is rectified, masked, cropped and split as it would be without the cover, so the page beside it is unchanged (review A3), and only the cover half is taken from the scan as it came, cut where the scan's split cuts it: when the scan was rectified, at the split line mapped back onto the scan as it came through the plan's inverse homography (a straight line stays straight; `coverCut`, review B F3). Before, a rectified scan's cover half was cut at the middle of the scan, and the strip of the cover between the middle and an off-centre fold was in no page. The cover page is thresholded and despeckled, but not deskewed (unless a `skew` edit says so), not dewarped, and not cleaned of dark borders; its content box is the whole bitmap (`SliceOutcome.drawnWhole`). It is an outlier (kind `manual`), laid out by the rules of outlier canvases (§12): the book's page when it fits, else a page fitted to it. It teaches no marginalia zone. A `contentBox` edit still wins. A quad, `disableRectification` or `disableDeskMask` for the scan of a whole cover has no effect, and the adjustments report lists it as ignored ("the scan is a cover drawn whole", review B6).
  - Endpapers, bookplates and stamp pages are left to the adjustments file.
- **Records:** `PrunedPageRecord.kind` is one of `leadingBlank`, `trailingBlank`, `coverSheet`, `cover` or `adjustment`.

## 11. Running headers

**`RunningHeaderDetector`** ([`RunningHeaderDetector.swift`](../Sources/ScanTailorCore/Layout/RunningHeaderDetector.swift)) gives every page a **top anchor**: the running header's baseline, or else the first body baseline.

- **Page profile.**
  - Lines come from a row ink profile inside the content box. A row counts as inked above 0.6 % of the width.
  - Bands taller than 1.7 typical lines are split at near-empty rows.
  - Thin, wide, solid bands are rules and are folded into the line above.
  - Accent-sized bands, under 0.6 of the typical height, join the nearest line.
  - Specks, smaller than half a core height and narrower than two cores (dust, a pen dash), are dropped.
  - Each line records its bounds, baseline, core height and ink.
- **Column analysis** ([`TextColumnAnalysis.swift`](../Sources/ScanTailorCore/Layout/TextColumnAnalysis.swift)): the same streak and isolated-group tests as §8.
- **Candidates.** A top line is a header candidate when:
  - the next baseline is at least 1.5 body pitches below it, or 1.05 pitches with a gap under it at least twice the normal one, or 1.2 pitches with an outer folio;
  - its core is 0.35–1.75× the body core (taller is `titleLike`).

  A "line" taller than a fifth of the page is not an anchor (`body:linesUnresolved`); slanted camera columns merge lines.
- **Clustering.** Per side (verso, recto, single), on offset in pitches and height ratio, with tolerances of 0.35 pitch and 0.20. A cluster confirms headers with at least 3 pages and at least 30 % of the side's text pages; sides with 6 text pages or fewer need only 2. Absolute position is deliberately not used, because camera captures shift it.
- **Second chance** (`header:lenient`, confidence 0.7× the base): candidates just outside the cluster, such as taller folio digits or a sunk first body line.
- **Folios.** In the header line, the outer-end segment at most 4.5 core heights wide; a header that narrow is folio-only. A footer folio is a narrow segment at least 1.5 pitches below the last line.
- **Override:** the page's `runningHeader` set to `automatic`, `present` or `absent`. `--no-running-headers` turns detection, and with it registration, off.

**Limitations:** headers the content box already rejected cannot be seen; two-column bodies give a noisy first baseline.

## 12. Dimension consensus and outlier canvases

**`DimensionConsensus`** ([`DimensionConsensus.swift`](../Sources/ScanTailorCore/Layout/DimensionConsensus.swift)) sorts pages into canonical pages and outliers. It uses sizes and boxes only, no pixels.

- **Outlier kinds.**
  - `oversize` or `undersize`: width or height off the median by more than max(1.5 × IQR, `--outlier-tolerance` × median). The default tolerance is 0.08, because ordinary cropping varies by up to 5 % and covers by 9 % or more.
  - `orientation`: a landscape page in a portrait book.
  - `contentOverflow`: a normal page size, but a text block more than 15 % above the book's 85th percentile.
  - `manual`.
- **Not applied** to books with fewer than 5 pages. Sizes are **ambiguous**, and only overflow and manual outliers count, when more than 25 % of pages differ or the IQR exceeds 25 % of the median (a large second size group).
- **`scaleMismatch`**: a line pitch more than 20 % off the book's. It is a flag only and is not corrected.
- **Manual list.** `--outlier-pages` (output pages or scan names) **replaces** detection. It works even with detection off or a short book, and `none` means no outliers. Per-page `outlier: true|false` is also honored.
- **Outlier canvases.** Outliers are left out of the canvas, the frame and the width prior, are never width-trimmed, and are laid out as Tier 3. With `--outlier-canvas isolated` (the default) each gets its own canvas and PDF page size:
  - An outlier whose content fits the book's page (its text block no wider and its box no taller than the frame, plus the outlier tolerance) is laid out on the book's page, centered left to right. Top to bottom it follows the vertical rules of §13 when its scan has the book's height (within the tolerance), and is centered otherwise.
  - Any other outlier gets a page fitted to its content: the box plus the margins, the box centered, but not under two thirds of the book's page in either axis (where it would be, that axis takes the book's size and the box is centered). The scan's size and offset play no part. `inspect --pages` reads "fitted to its content".
  - `pageSize` rescales the page, keeping the aspect within 5 %. A manual `pageSize`, origin or offset keeps the old canvas, the scan's size grown to hold the text block.

**Limitations:** thumbnail covers stay small; foldouts are not rotated; two-page viewers show odd-sized spreads around outliers.

## 13. Publication layout

**`MarginHarmonizer.harmonizeBook`** ([`MarginHarmonizer.swift`](../Sources/ScanTailorCore/Layout/MarginHarmonizer.swift)) applies the layout rules listed in the README.

- **Canvas.** The canvas is the canonical text block plus the margins: 0.25 in top and bottom and 0.5 in left and right by default (`--margins`). It is not the scanned paper size. In a book with learned marginalia zones (§8), each side margin is the larger of the configured margin and the farther of the two zones' far ends plus 0.25 in, the same on both sides, so side notes that hang into the margin stay on the page. An explicit `--page-size` keeps its canvas and margins.
- **Boxes set by hand.** When entries of the adjustments file set or nudge content boxes, pass 2 runs once more with the automatic boxes in their place (`AdjustmentReport.PageSizeChange.find`): zones, outliers and canvas are computed again from the detections of pass 1; nothing is detected or cleaned twice. When the canvas differs by 0.01 in or more in width or height, the report holds both sizes and the entries (`adjustments.pageSizeChange`), and the run and `inspect` say so. With up to 20 entries each is left out in turn, and only those that change the page are named, if they account for the whole difference; otherwise all are named. Boxes stored in an earlier manifest stay as they are in both computations. Nothing is computed with `--page-size`.
- **A box larger than the canvas.** A page that is not an outlier and whose box is wider or taller than the canvas gets a canvas of its own, so the box is never cut at the canvas edge. In each axis where the box does not fit, the canvas is the box plus the book's margins on that axis (top and bottom; the side's left and right), and the box sits at the leading margin. In an axis where it fits, size and placement are as for any page. The plan's `canvasSize` holds the larger size and `ownCanvasReason` is `boxLargerThanCanvas`; `proposedCanvasSize` stays empty, as the page is not an outlier.
  - The book's canvas, frame and sizes in the manifest and the summary do not change.
  - The PDF page keeps the body's scale: it takes the book's anti-billboard factor (§1) and is not capped on its own, so its type is the size of the body's.
  - Vertical registration (§14) clamps to the page's own canvas, so it cannot push the box off it.
  - With `--page-size` the shared canvas is kept, as the user asked for that size; the box is then cut and "Pages to check" reports it (`overflow`).
  - Before this, such a box was put at the top of the canvas and its foot was cut off: the last 0.6 to 1.3 in of footnotes on seven pages of one sample, and 12 pages of another.
- **Canonical frame.** The frame is the text block: left to right the columns of the body's lines (`textBlockBox`, without marginal print), top to bottom the content box. Its size is the largest in the densest size cluster (`largestInMainCluster`, a 2 % window), so boxes swollen by gutter or edge noise do not inflate it. IQR and median filtering run first. `--content-box-size` and `--page-size` fix the frame or canvas instead.
- **Inner and outer margins** widen the canvas, but pages are not shifted toward the spine.
- **Tiers.** The tier sets how a page is placed left to right and which rules place it top to bottom:

  | Tier | Pages | Placement |
  | :--- | :--- | :--- |
  | 1 `fullBody` | The text block (the page's placement columns, below) has the frame's width and height (within 8 %). | Centered; hangs from the frame top unless it is an opening (below). |
  | 2 `edgeAnchoredPartial` | The text block has the frame's width and is shorter, or the page has a running header near the head. | Centered; placed by the vertical rules below. |
  | 3 `standaloneFloating` | Anything else: title pages, dedications, dividers, narrow blocks, outliers. | Keeps its offset from the scan's text block, and stays centered when it was centered within max(0.3 in, 8 % of the width); placed by the vertical rules below. An offset that would put the box (with its hanging marks) off the canvas or within the clearance of that side puts it at the frame's edge on that side instead (a flap or a slip whose text stood near the scan's edge). A box too wide for the clearance keeps the offset, and the fit centres it. |

- **Left to right.** A page whose text block has the frame's width is centered by its text block, so side notes, marginal numbers and stamps hang into the side margins. A narrower block (a title page, a contents page with a number column) is placed with its whole box. Two cases change what counts as the text block. A page is placed by its box without marginal print when that box is within 8 % of the book's text width, nearer to it than the measured text block, and both its side edges are line ends: the outermost left and right ends each shared by at least two wide lines of line height within 0.03 in (a wide line here is at least 0.8 in and a quarter of the box wide, at most 0.35 in tall, and level with the block; there must be three such lines). An indented quotation that outnumbers the full-measure lines, which makes the commonest line end the indent, then does not set the centring. And a tier 3 page without marginal print whose text block has no column edges, with 3 to 9 wide lines (of any height) and an edge of the block that is the end of fewer than 3 of them (a title page of centred lines of unequal length), is placed by its whole box; with marginal print it keeps its text block. The plan records the columns used in these two cases as `placementColumns` (source page coordinates). Then the whole box is fitted on the canvas, 0.05 in clear of the edges (on an edge whose margin is smaller, the margin): marginal print that does not fit the margin moves the page by the least amount that does it, and the plan records the shift (`marginalFitShiftPixels`). "Pages to check" lists the page when it is 0.1 in or more.
- **Top to bottom** (rule V). A page that is not a full page keeps the drop it has on the scan, measured against the median head of the full pages on its side (`versoSourceFrame`, `rectoSourceFrame` in the model), so openings keep their sinkage and title and front-matter pages their height. The snap is the 80th percentile of the head's jitter over the full pages, at least 0.08 in and at most 12 % of the frame height (`placementSnapPixels`); the reach is max(0.25 in, 2 × snap). In order:
  1. A tier 1 or 2 page with a running header within reach of the head hangs from the frame top. A header farther down is the first line of a sunk page and does not count: the plan records `runningHeaderRefused`.
  2. A tier 1 page hangs from the frame top, unless it is an opening: dropped from the head by more than the reach and nearer the foot than the head.
  3. A block within the snap of the head, and nearer it than the foot, hangs from the frame top.
  4. A block within the snap of the foot stands on the median foot line of the full pages.
  5. Anything else keeps its drop from the head. Rules 4 and 5 keep the box 0.1 in clear of the top and foot of the canvas (or the margin there, when smaller).

  Every other placement keeps the box 0.05 in clear of the head and foot of the canvas (or the margin there, when smaller), as the fit does at the sides: a box pushed in stays that far from the edge, one too tall for that (but not for the canvas) is centered top to bottom, and one taller than the canvas starts at the top.

  Where the full pages' tops stray by more than 12 % of the frame height or by more than 0.20 in (the scans share no frame: camera books), where no page is full size, and on a page with a forced tier, the earlier rules apply: tier 1 on the frame top; tier 2 on the top with a header, else on the frame bottom or the top within 12 % of the frame height, else natural; tier 3 natural, or on the frame bottom when a narrower headerless opening ends within 1/4 in of the foot and drops at least twice as far from the head.
- **Overrides.** Applied after automatic placement: `tier` (forced), `offset`, and `contentBox.rect` or `nudge`.

**Known case:** Flannery 1993 p. 277 (an appendix opening with a drop folio) runs 0.25 in below the frame. Fix it with the adjustments file.

**Output resolution.** The page is laid out, recognized by OCR at 600 DPI (`--ocr-dpi 300` uses the reduced page instead) and then reduced to 300 DPI for the PDF. `--output-dpi 600` writes the 600 DPI page as it is.

- `BinaryDownsampler.downsample2xPreservingWeight` reduces by 2×2 blocks. Three or four black pixels give black, none or one give white, and a half-black block takes the colour of its top-left pixel.
- Counting every half-black block as black, as 1.0.1 did, moves each edge that falls on an odd pixel outwards and thickens text by a tenth. Deciding by one fixed pixel moves all those edges the same way, so a stroke keeps its width.
- Lines and gaps one pixel thick and at least 16 px long are kept: that rule alone would drop half of them.

## 14. Vertical registration

**`VerticalRegistration`** ([`VerticalRegistration.swift`](../Sources/ScanTailorCore/Layout/VerticalRegistration.swift)) moves pages vertically only, after harmonization and overrides, so text does not jump between pages.

- **Lines.**
  - The header line is the frame top plus the median distance from the content top to the header baseline.
  - The body line is the header line plus the median distance from header to first body baseline. In a book without headers it is measured from the frame top instead.
  - Medians come from the pages themselves, so the typical page does not move.
  - The medians are taken over every page with an anchor inside its box that no override forced, before any is placed: also over the pages that placement then leaves on the box top as `shiftTooLarge`, whose anchor stands far from the line (review B D2). Pages without a usable anchor, pages left on the box top before placement (`anchorOutsideBox`, an override) and forced pages do not count. Without rule V (no snap: every camera book) N3 never refuses a page, so the second pass below never runs there. Whether rule N3 (below) refuses a page is known only once it is placed on a line, so the pages are placed, and when N3 refused any, the lines are taken again without them and every page is placed once more on the new lines, N3 judging each page against them. The lines are not taken a third time. N3 refuses only headerless pages, so only a body line measured from the frame top can change. On vasquez.1614 (no running header detected) two pages whose first line is mis-measured, 308 and 461 px below the box top against 108 and 112 on the two good pages, set the body line 100 px low and moved the good pages 0.17 in down; without them the good pages move 2 px.
- **Registered pages:** Tier 1 and Tier 2 pages that hang from the top. Headerless pages in a book with headers align their first body baseline to the body line, except where rule V applies (§13) and the alignment (not one forced by an override) would put the page more than the snap away from the drop it has on its scan (the frame top plus the box's drop below its side's source frame) and would also move it by more than the snap from where §13 put it: the first line is then not trusted, and the page stays where §13 put it (flag `registration:disagreesWithScan`, not listed in "Pages to check"). A smaller correction is registered as usual.
- **Preserved pages:** Tier 3, Tier 1 and 2 pages that §13 placed on the foot line or at their drop from the head (openings with sinkage, front matter; flags `registration:bottomAnchored`, `registration:naturalPosition`), pages whose first line disagrees with their scan (`registration:disagreesWithScan`), `titleLike`, `sinkage`, blank pages, and outliers (`registration:dimensionalOutlier`). None of them feeds the header or body line.
- **Left on the box top**, with a flag:
  - `ambiguousTop`: no anchor, confidence below 0.5, or a header out of the cluster.
  - `atypicalLines`: a line pitch more than 30 % off the book's.
  - `headersUndetectedOnSide`: a body-anchored page on a side without headers while the other side has them.
  - `shiftTooLarge`: a shift over min(3 pitches, 12 % of the frame).
  - `registration:headerRefused`: §13 refused the page's running header because it stands far below the head, so the page is not a header page.

  Shifts are clamped to the canvas, 0.05 in clear of its head and foot (or the margin there, when smaller); a box too tall for that is centered.
- **Overrides:** `verticalRegistration: anchor` forces registration and skips the checks; `boxTop` turns it off for the page. A manual destination always wins. `--vertical-anchor box-top` turns registration off for the whole book.
- **Pages to check:** a page registered on a line and moved by more than the placement snap (§13; 0.1 in without rule V) is listed: "registration moved the page N in down" (or up). A line set wrongly moves the pages that follow it, and this names them. On the corpus run fix-s6a, before the lines were taken without the pages N3 refuses, it named vasquez.1614 p6 and p9 (0.17 in down) and liguori.1905 p25 (a header clamped 0.20 in up, listed already as clamped).
- **Telemetry:** the manifest's `verticalRegistration` records the header and body baseline spreads before and after. On Flannery the header spread went from 9 px to 0, and on Long from 15 px to 0.

**Limitation:** the distance from header to first body line varies by up to about 20 px even in clean scans, so body lines can stay slightly off.

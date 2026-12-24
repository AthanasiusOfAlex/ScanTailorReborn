# Architecture

How ScanTailorReborn is put together: the design rules, the package layers, the passes a book goes through, and the files a run reads and writes. Each stage is specified in [PIPELINE.md](PIPELINE.md). Building, testing and releasing are covered in [DEVELOPMENT.md](DEVELOPMENT.md).

## Design rules

1. **A tool for a loop, not an oracle.** No fixed set of heuristics can foresee every scan: thumbs, desks, odd bindings, plates. The CLI handles the common cases on its own. For the rest it makes the work cheap to inspect and correct: a layout-only run, contact sheets, `inspect --pages`, a "pages to check" list, and a small adjustments file. A person or an AI agent drives the loop (see the README, *Iterating on a hard book*). Each fix should be a cheap preview or a precise edit, not one more heuristic for an edge case.
2. **Manual edits beat automatic detection.** An adjustments-file entry or an exact list (`--outlier-pages`) replaces detection for what it names. Automatic detection only has to get most pages right.
3. **Telemetry for every decision.** Every automatic decision is recorded in the manifest with its confidence and flags, so a caller can see why a page looks as it does.
4. **Platform-free core.** Apple frameworks (PDFKit, CoreGraphics, Vision, Metal, Accelerate) never appear in `ScanTailorContracts`, `ScanTailorCore` or `ScanTailorPipeline`.
5. **Swift 6 throughout.** Every target builds in Swift 6 language mode with strict concurrency. Data types are `Sendable` values, the PDF writer is `~Copyable`, and new manifest fields decode with `decodeIfPresent`, so older manifests still load.

## Package layers

| Target | Responsibility |
| :--- | :--- |
| `ScanTailorContracts` | Geometry (`Point2D`, `Rect2I`, `AffineTransform2D`, `Homography2D`, `DewarpGrid`, …); rasters (`GrayscaleBuffer`, the word-packed `BinaryBitmap`, `IntegralBuffer`); OCR and confidence models; backend protocols (`PDFSourceReader`, `ComputeAccelerator`, `OCREngine`, `PDFDocumentWriter`). |
| `ScanTailorCore` | Algorithms: geometry (quad detection, rectification); binarization and cleaning; deskew; dewarp; layout (split, content box, headers, consensus, harmonizer, registration, covers, scale); morphology and connected components; the JBIG2 generic-region encoder. |
| `ScanTailorPipeline` | `BookPipelineCoordinator` (the passes); `ScanProcessing` (per-scan pass 1); the manifest records; the adjustments file and its resolver; `PipelineCache`; `BoundedParallel`; `DualOCREngine`. |
| `ScanTailorAppleBackend` | `ApplePDFSourceReader`; `ApplePDFDocumentWriter` (lossless JBIG2 + invisible text) and `PDFImageStreamRewriter`; `AppleVisionOCREngine`; `MetalComputeAccelerator`; the diagnostic overlay and layout contact-sheet renderers. |
| `ScanTailorPortableBackend` | `PortableComputeAccelerator`: pure-Swift SIMD fallback (`--portable-backend`). |
| `ScanTailorTesseractBackend`, `CTesseract` | `TesseractOCREngine` over the Tesseract C API, with an RAII `LeptonicaPix`. |
| `ScanTailorCLI` | `scantailor-reborn-cli`: option parsing, `process` and `inspect`, run summaries, the page table and page review. |

`CTesseract` links `tesseract` and `leptonica` with rpaths to `/opt/homebrew/lib` and `/usr/local/lib`, so the build works on either Homebrew prefix.

## Passes

Pages are processed and recognized at **600 DPI** and written at **300 DPI**. `--binarize-dpi 1200` thresholds at twice that, `--ocr-dpi 300` recognizes the reduced page, and `--output-dpi 600` writes the page unreduced.

0. **Scale probe** (only for PDFs whose declared pages are billboard-sized): up to three interior pages are measured to infer the true optical DPI ([PIPELINE §1](PIPELINE.md#1-physical-scale)).
1. **Pass 1, per scan** (parallel, cached), in [`ScanProcessing.swift`](../Sources/ScanTailorPipeline/ScanProcessing.swift). Each scan is rasterized; a 1-bit scan is instead drawn from its own pixels, with dithered shading turned back into gray ([PIPELINE §6](PIPELINE.md#1-bit-scans)). It then goes through:
   - perspective rectification;
   - desk masking;
   - for camera photos only: the paper outline and paper mask;
   - spread split.

   Then each page goes through:
   - deskew;
   - binarize, with contour smoothing;
   - clean;
   - dewarp, then binarize and clean again;
   - content box;
   - the blank verdict.
2. **Book-wide decisions**, all cheap and run on every run. In order:
   - cover sheets and end-only blank pruning;
   - consensus split;
   - camera text-block scaling;
   - running headers;
   - dimension consensus;
   - harmonization (canvas, tiers, placement);
   - the adjustments file's layout edits;
   - vertical registration.

   `--stop-after layout` stops here and writes the manifest and contact sheets.
3. **Pass 3, per page** (parallel). Each page is rendered on its canvas at 600 DPI and recognized there (the OCR is cached). It is then reduced to 300 DPI without changing the weight of its strokes ([PIPELINE §13](PIPELINE.md#13-publication-layout)), and the page and its text layer are appended to the PDF.

## Files

- **Manifest** (`BookProcessingManifest`, JSON; `--manifest`, `<stem>-layout-manifest.json` in `--diagnostics-dir`, or `<output>-manifest.json` beside the PDF of a run that has neither; only an explicit `--manifest`, or a complete manifest given to `--apply-manifest`, is read back). It holds everything the run decided:
  - per-scan geometry (`SourcePageGeometryRecord`);
  - per-page records (`PageProcessingRecord`: detection, tier, plan, anchor, registration, dimension class, border fallback, text-block scale);
  - book models (running headers, dimension consensus, vertical registration, font scale);
  - pruned pages with their kind;
  - the adjustments report;
  - the run report (timings and cache counts; it changes every run, so leave it out when comparing manifests).

  A complete manifest given to `--apply-manifest` is applied read-only. Its overrides belong to the scan and half they were stored for, so a change of the numbering does not move them; one whose scan is split differently is reported and not applied. Pages dropped by an earlier adjustments file are not stored and come back. Prefer an adjustments file.
- **Adjustments file** ([`PageAdjustments.swift`](../Sources/ScanTailorPipeline/PageAdjustments.swift), [`AdjustmentResolver.swift`](../Sources/ScanTailorPipeline/AdjustmentResolver.swift)): a small, strict JSON file written by hand. The README gives the format.
  - Every mistake is collected and reported before any scan is processed.
  - Page names: `45` is an output page. `s12` is a source scan, counted from the start of the PDF even with `--page-range`. `s12L` and `s12R` are halves. More specific names win.
  - Pixel-changing edits (skew, dewarp, border fallback, split, geometry) run in pass 1 and invalidate that scan's cache entry. Everything else is applied after the cache: content boxes, nudges, offsets, tiers, outliers, page sizes, keep and drop, and book options.
  - Content-box nudges are resolved into absolute boxes, so applying a file twice gives the same result.
- **Diagnostics** (`--diagnostics-dir`):
  - the manifest;
  - `page-NNNN-diag.png` overlays for low-confidence pages, or every page with `--all-diagnostics`;
  - `layout-sheet-NN.png` contact sheets at about 40 DPI (red is the canonical frame, green the placed text block, orange an outlier with its own canvas);
  - `<stem>-lines.json`, with each page's text lines, anchor and registration.

## Cache and parallelism

- **Pass-1 cache** ([`PipelineCache.swift`](../Sources/ScanTailorPipeline/PipelineCache.swift)): stores a `ScanHeader` per scan and a `SliceOutcome` per page. Keys are SHA-256 hashes of:
  - the code version (the executable's Mach-O `LC_UUID`, so a rebuild reuses nothing);
  - every pass-1 setting;
  - the source identity (a hash of the PDF, plus the scan index and render DPI);
  - the scan-level and pixel-changing page edits.

  Entries are LZFSE-compressed binary plists of about 275 KB per page. Each is written to a temporary file and renamed, and an unreadable entry counts as a miss. On a hit the scan is not even rasterized.
- **OCR cache:** keyed by the rendered bitmap, `OCREngine.cacheIdentity` (engine, settings, library and OS versions) and the languages. The cache lives in `~/Library/Caches/ScanTailorReborn`. It is never pruned, and deleting it is always safe.
- **Parallelism** ([`BoundedParallel.swift`](../Sources/ScanTailorPipeline/BoundedParallel.swift)):
  - Pass 1 and pass 3 run at most `--jobs` items at a time, and results come back in input order. Page numbering, sides, drops and pruning are assigned afterwards in scan order, so the output never depends on `--jobs`.
  - Every job runs in a child task, even with one job, because Metal and CoreGraphics release memory only when a task ends.
- **Measured** on Flannery 1993 (16 scans, release, 8P+2E cores):

  | Run | Time | Peak memory |
  | :--- | :--- | :--- |
  | Cold, 1 / 4 / 8 jobs | 27 s / 12.5 s / 11 s | 1.5 / 4.2 / 5.4 GB |
  | Warm, unchanged, full PDF | 0.65 s | — |
  | Warm, `--stop-after layout` | 0.4 s | — |

  Cold, warm and serial runs give identical manifests (leaving out `run`) and identical PDF content.
- **Cost:** a cold run is dominated by `BackgroundNormalizer` (about 0.9 s per page). Contour smoothing adds about 0.4 s per page, and thresholding at 1200 DPI 1 to 2 s and 0.4 GB more. A content-box or skew change on one page usually moves the book-wide frame, so most pages are rendered again and their OCR runs again. `PipelineOutput` keeps every cleaned 600 DPI bitmap in memory, about 4 MB per page.

## OCR and PDF output

- **Engines.** `apple` (Vision, the default), `tesseract`, or `dual`. Naming a classical language (`grc`, `lat`, `frk`, `deu_frak`) selects `dual`.
- **`DualOCREngine`** runs both engines and merges their words:
  - Words overlapping by more than 40 % vertically and 30 % horizontally count as the same word.
  - Words in polytonic Greek, or containing a Fraktur long s, override Latin readings.
  - Otherwise a confidence lead of more than 0.15 wins.
  - Words only one engine found are kept.
  - Classical language codes are removed before calling Vision, and the output is sorted into reading order.
- **`GapFillingOCREngine`** wraps `apple` by default (`--no-ocr-fill` turns it off). The filler reads with those of the OCR languages whose Tesseract data loads, and the run names the others; with none it is plain Vision. A page on which the filler fails is not kept in the cache, and the run ends with a warning that names it. The filled lines are marked (`isFilled`) and go to the PDF's hidden text only: the font scale, the blank check and the test for library sheets use Vision's lines. It is there because Vision leaves out printed lines, at times most of a column, and returns no lone folio:
  - `UncoveredPrint` finds the glyph-sized pieces of ink that no box covers (less than 40 % of their ink inside), chains them into rows and the rows into blocks, and keeps rows of at least 6 pieces and lone figures of 0.045 to 0.25 in with nothing read beside them. Pieces much smaller than the page's type (print showing through, stains) are left alone. So is a mark with twelve or more specks within 0.25 in: a stain or a streak.
  - Each region is cut out without the ink already read and given to Tesseract: a block with automatic segmentation, a row as one line, a figure as one character. What is read is kept from a confidence of 0.8, for a garbled line is worse than none; a lone figure not when it is read as one small letter that is no Roman numeral, or with an odd sign ("$2", "3°").
  - Vision's observations are never changed. The added ones are sorted in with them in Vision's order.
  - What is blank and what is a library sheet is still told from Vision's text alone, so the pages of the book do not depend on the second read.
- **PDF.** `ApplePDFDocumentWriter` writes 1-bit images with an invisible text layer. Quartz draws each page and compresses its image with Flate; each bitmap is also encoded as a lossless JBIG2 generic region (`JBIG2GenericRegionEncoder`: MQ arithmetic coding, template 0, no symbol coding, so the decoded page is the bitmap pixel for pixel), and when the document is finished `PDFImageStreamRewriter` puts these streams in place of the Quartz images, copying every other object byte for byte. The page images take about a third of the space they took with Flate; a whole file, with its text layer and font, comes to about 40 % of its former size. If the rewrite meets anything it does not expect, the Quartz file stays as the output and the run prints one warning line. It sets the text with a single 12 pt font scaled through the text matrix: one font per document, not one per size. That cut Flannery from 5.3 MB to 1.4 MB. Each page gets its own media box, which outlier canvases use.

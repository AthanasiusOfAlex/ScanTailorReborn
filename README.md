# ScanTailorReborn

**ScanTailorReborn** is a command-line tool, written in pure **Swift 6** for macOS, that turns raw book scans and smartphone photos into clean, compact, searchable black-and-white PDFs with uniform page layout.

It is an independent project inspired by Scan Tailor, not a fork of it. Its executable is called `scantailor-reborn-cli`.

---

## What it does

- **Cleans each page**: removes desk, finger, scanner-bed and page-edge shadows; corrects camera perspective; deskews (±0.05°); flattens uneven lighting; binarizes adaptively (Wolf-Jolion or Sauvola); smooths the jagged contours of low-resolution and 1-bit scans without thickening the text; opens the small shapes of the type that fill in on a soft scan; draws flat grey print (an ornament, a shaded box) as a screen of dots; turns the dithered shadows of 1-bit scans back into clean paper; dewarps curved pages near the spine.
- **Splits spreads**: finds the gutter in two-page spreads and cuts out the crease.
- **Lays the whole book out consistently**: pages share one size, are centered on their text, and keep their running headers on the same line (see [Layout rules](#layout-rules)).
- **Handles odd pages**: keeps the book's pages, from the first front-matter page to the last page with text: drops repository cover sheets (JSTOR, Project MUSE, Google Books, Internet Archive), covers and blank pages at the start and end (`--scope cover-to-cover` keeps every scan), and keeps plates and foldouts on their own page size.
- **Adds a searchable text layer**: Apple Vision, Tesseract, or both together (polytonic Greek, Latin and Fraktur supported).
- **Writes compact PDFs**: 1-bit, lossless JBIG2, at 300 DPI (or 600 with `--output-dpi 600`), with one shared font for the whole invisible text layer. Pages are thresholded, smoothed and recognized at 600 DPI and only then reduced.
- **Is built for iteration**: a fast layout-only run, per-page reports, contact sheets, and an adjustments file for the cases automatic detection cannot settle. Repeat runs reuse a cache.

---

## Installation

### Requirements
- macOS 14 (Sonoma) or later
- Swift 6.0 toolchain (Xcode 16 or later)
- Tesseract and Leptonica, for building and for the Tesseract OCR engine: `brew install tesseract`. For more languages: `brew install tesseract-lang`.

### Homebrew

```bash
brew tap AthanasiusOfAlex/scantailor-reborn
brew trust AthanasiusOfAlex/scantailor-reborn   # recent Homebrew refuses untrusted taps
brew install scantailor-reborn
```

This builds from source (about a minute, Xcode required) and installs `scantailor-reborn-cli`.

### Starting from a clean Mac

1. Install Xcode 16 or later from the App Store, open it once to accept the licence, then run `xcode-select --install` if the command-line tools are missing.
2. Install [Homebrew](https://brew.sh).
3. Run the three Homebrew commands above. Tesseract is installed for you. For more OCR languages, add `brew install tesseract-lang`.
4. Check it: `scantailor-reborn-cli --help`.
5. Optional: [install the agent skill](#using-it-with-an-ai-agent).

### Build from source

```bash
git clone https://github.com/AthanasiusOfAlex/ScanTailorReborn.git
cd ScanTailorReborn
swift build -c release
cp .build/release/scantailor-reborn-cli /usr/local/bin/    # optional
```

### Tests

```bash
scripts/test.sh fast      # whole suite in release, about a minute
```

The [development guide](docs/DEVELOPMENT.md) covers the debug suite and the opt-in tests that read real books.

---

## Quick start

```bash
scantailor-reborn-cli process book.pdf -o book-clean.pdf
```

With no options this splits spreads, cleans, lays out, runs Apple Vision OCR and writes a 300 DPI 1-bit PDF. A cache in `~/Library/Caches/ScanTailorReborn` makes repeat runs fast.

Scholarly book with Greek and Latin:

```bash
scantailor-reborn-cli process book.pdf -o book-clean.pdf --ocr-languages "grc+lat+eng"
```

(Naming Greek (`grc`, `el-polyton`), Latin (`lat`, `la`) or Fraktur (`deu_frak`, `frk`) picks `--ocr-engine dual` automatically.)

---

## Commands

```
scantailor-reborn-cli process <input.pdf> -o <output.pdf> [options]
scantailor-reborn-cli inspect <manifest.json> [--pages] [--json]
scantailor-reborn-cli --help
```

### `process`

`scantailor-reborn-cli --help` prints the authoritative list. All options:

**Output and reports**

| Option | Meaning |
| :--- | :--- |
| `-o`, `--output <path>` | Output PDF (1-bit, searchable; 300 DPI unless `--output-dpi`). Required unless `--stop-after` is used. |
| `--manifest <path.json>` | Write the JSON manifest of everything the run decided. A file that already exists at this path is read first, and its per-page overrides are applied, each to the scan and half it was stored for (`s14`, `s15L`), whatever number the page has now; one whose scan is split differently now, or was not processed, is reported as `IGNORED`. Do not pass the manifest of an earlier run together with an adjustments file that holds a `nudge`: the second run nudges the stored, already nudged box again. Without this option and without `--diagnostics-dir`, a run that writes a PDF saves the manifest beside it as `<output>-manifest.json` (`book-clean.pdf` gives `book-clean-manifest.json`). That default file is overwritten by each run and never read; it does not replace the file given to `--apply-manifest`. |
| `--no-manifest` | Do not save that default manifest. It has no effect on `--manifest` or `--diagnostics-dir`. |
| `--diagnostics-dir <dir>` | Folder for the manifest and PNG overlays of low-confidence pages and of pages listed in "Pages to check". |
| `--all-diagnostics` | Overlays for every page, not just those two kinds. |
| `--stop-after layout` | Plan the layout only: no rendering, OCR or PDF. Needs `--manifest` or `--diagnostics-dir`. Writes contact sheets. |
| `--layout-sheets` | Also write layout contact sheets on a full run. |
| `--timings` | Print elapsed time per pass and work time per stage. |

**Choosing pages**

| Option | Meaning |
| :--- | :--- |
| `--page-range <range>` | 1-based source scans to process, e.g. `1-10` or `5..20`. |
| `--exclude-pages <list>` | Scans to skip, e.g. `1,2,5`. |
| `--scope <scope>` | `substantive` (default): the book's pages, from the first front-matter page to the last page with text; covers and blank pages at the start and end are left out, blank pages inside are kept. `cover-to-cover`: every scan, covers and blank pages included; the same as `--no-auto-prune --cover-handling keep`, and either flag given on the same command line wins. |
| `--cover-handling <mode>` | `auto` (default; `strip` is another name for it): drop repository cover sheets and covers. A cover is the first or last scan of the PDF (on a spread, its outer half) when its sheet is not a paper page (a dark, coloured or cloth ground over the whole sheet, white type on a dark ground), or when it is odd-sized and carries a dark area (a picture, a band) on the sheet itself; an odd-sized page of plain paper is kept, also in a desk's or a copier's dark surround. `sheets`: drop only the repository cover sheets. `keep`: drop none. A cover that is kept is drawn whole, also one put back with `"keep": true`: no perspective correction, desk mask or content box, laid out as an outlier page. Of a cover that is half of a spread only that half is drawn whole; the page beside it is processed as usual. |
| `--keep-light-marks` | Keep a light mark that recurs at the foot of the scans (a watermark such as "Digitized by Google"). By default it is erased from every page that shows it. |
| `--no-auto-prune` | Keep blank pages at the start and end too. Blank pages *between* pages are always kept. |
| `--first-page-side <side>` | `recto` (default) or `verso`. |
| `--split-mode <mode>` | `automatic` (default), `single` or `spread`. |
| `--gutter-trim-width <px>` | Strip cut from the spine crease, in px at 600 DPI (default 24). |

**Page size and layout**

| Option | Meaning |
| :--- | :--- |
| `--margins <spec>` | Margins around the text block, e.g. `"top=0.25in,bottom=0.25in,left=0.5in,right=0.5in"`, or `"0.5in"` for all four. Units: `in`, `pt`, `mm`, `cm`, `px`. Default: 0.25 in top and bottom, 0.5 in left and right. |
| `--page-size <spec>` | Output trim size: a preset (`octavo`, `trade-paperback`, `royal-octavo`, `crown-octavo`, `a5`, `a4`, `b5`, `letter`) or `<w>x<h>` such as `6x9in` or `148x210mm`. The type is resized with it only where the source declares pages too large for a book. |
| `--content-box-size <w>x<h>` | Explicit text-block size, e.g. `4.5x7.5in`. |
| `--input-dpi <dpi>` | Scale of the source: its declared page size is multiplied by 72/`<dpi>`. For photos wrapped at 72 DPI this is their true DPI. 72 keeps the declared size, and a lower number makes page and type larger. |
| `--vertical-anchor <mode>` | `auto` (default): align full pages on their running header or first body line. `box-top`: align the tops of the text boxes (legacy). |
| `--no-running-headers` | Turn off running-header detection (and with it, vertical registration). |
| `--dimension-consensus <mode>` | `auto` (default): covers, plates and foldouts of another size stay out of the book's page size. `off`. |
| `--outlier-pages <list\|none>` | Exact outlier pages (1-based output pages and scans, e.g. `1,45,89-91,s120L`). Replaces automatic detection completely. |
| `--outlier-canvas <mode>` | `isolated` (default): an outlier that fits takes the book's page, another gets a page fitted to its content. `shared`: outliers are placed on the book's canvas. |
| `--outlier-tolerance <frac>` | Relative size difference that makes a page an outlier (default 0.08). |

**Image cleaning**

| Option | Meaning |
| :--- | :--- |
| `--binarize <method>` | `wolf` (default) or `sauvola`. |
| `--smoothing <mode>` | Contour smoothing: `both` (default), `savgol` (Savitzky-Golay smoothing of contours as the page is thresholded), `morph` (removal of one-pixel bumps and notches after it), `off`. Smoothing does not change the weight of the strokes. |
| `--open-counters <mode>` | Open the small shapes that fill in on a soft scan: the eyes of e and a, the insides of figures and ornaments. `auto` (default) does it for the whole book when 30 or more eyes are filled in per 1000 letters on the median page; `on` does it always, `off` never. `auto` opens only shapes that have ink all round; `on` also opens the gaps in and between letters, where a faint e can come out as c and a 4 as 1. The run summary and `inspect` say what was decided and the measure. It only takes ink away, in pieces of the size of text: large letters, rules and pictures stay as they are, no piece disappears, no letter comes apart, and a piece that would lose more than 40 % of its ink keeps its first form. A filled shape that is not clearly closed in the letter itself (the top of a 6, the two halves of an s) is opened to the paper or left filled, so that a 6 is not drawn as an 8. In small type that was filled in, a letter may still be wrong: check figures and note numbers against the scan. The strokes come out thinner and closer to the scan's. With `--page-range`, `auto` measures only those pages and says so; to match the rest of the book, give the book's manifest with `--apply-manifest`, which brings the decision with it. |
| `--tint <mode>` | Flat printed tints (a grey ornament, a shaded box): `halftone` (default) draws them as a screen of dots as dark as the tint, `solid` draws them black (not where print lies on them), `off` leaves them white. The ink of the print is the same with all three. The summary names the pages where tints were drawn and those where one was left white, also a grey area that the tool does not draw: a tint of several greys, a photograph, one too dark for the print on it, or what may be paper or a shadow. `halftone` also draws the covers that `--scope cover-to-cover` keeps as pictures in dots, with their type solid. |
| `--binarize-dpi <dpi>` | Resolution at which pages are smoothed and thresholded: `600` (default) or `1200`. `1200` places contours more finely on difficult pages, for 1 to 2 s and 0.4 GB more per page. For a single page, set `binarizeDPI` in the adjustments file. |
| `--output-dpi <dpi>` | Resolution of the images in the PDF: `300` (default) or `600` (keeps the full detail of the smoothed page; larger files). |
| `--no-descreen` | Keep dithered shading in 1-bit scans as it is. By default it is turned back into gray, so that gutter shadows disappear instead of becoming a dot pattern. |
| `--no-dewarp` | Skip curvature dewarping (flatbed scans). |
| `--no-perspective` | Skip document-quad detection and perspective correction (alias `--no-quad`). |
| `--no-desk-mask` | Skip desk/background masking before binarization. |
| `--no-border-fallback` | Skip the fallback for pages with marginal geometry. |

**OCR**

| Option | Meaning |
| :--- | :--- |
| `--no-ocr` | No text layer. |
| `--ocr-engine <engine>` | `apple` (default), `tesseract` or `dual`. |
| `--no-ocr-fill` | With `apple`: do not have Tesseract read the lines and page numbers that Vision leaves out (done by default with those of the OCR languages whose Tesseract data is installed; the run names the others). |
| `--ocr-languages <langs>` | `"grc+lat"`, `"en-US,de-DE"`, `"frk"`. Default `en-US`. Aliases `--languages`, `--ocr-lang`. |
| `--ocr-dpi <dpi>` | Resolution of the page given to OCR: `600` (default) or `300` (faster). |
| `--tessdata-dir <path>` | Folder of `.traineddata` files. |

**Performance**

| Option | Meaning |
| :--- | :--- |
| `-j`, `--jobs <n>` | Scans and pages handled at once (default 4). Results never depend on it; memory grows with it. |
| `--cache-dir <dir>` | Cache location (default `~/Library/Caches/ScanTailorReborn`). Safe to delete. |
| `--no-cache` | Compute everything, store nothing. |
| `--portable-backend` | Pure-Swift compute instead of Metal. |

**Adjustments**

| Option | Meaning |
| :--- | :--- |
| `--apply-manifest <file>` | Apply an [adjustments file](#adjustments-file). Flags on the command line win over its `book` section; a `--scope` on the command line also sets cover handling and pruning, unless the command line names them. A complete manifest from an earlier run is also accepted; its scope, cover handling and pruning are used unless the command line names them. |

### `inspect`

Prints a summary of a saved manifest.

```bash
scantailor-reborn-cli inspect d/book-layout-manifest.json            # summary
scantailor-reborn-cli inspect d/book-layout-manifest.json --pages    # one line per page: size, margins, tier, flags
scantailor-reborn-cli inspect d/book-layout-manifest.json --json     # machine-readable
```

---

## Layout rules

These are applied to the whole book after every page has been analyzed.

1. **The canvas hugs the text.** Its size is the largest clean text block in the book, plus **0.25 in top and bottom** and **0.5 in left and right** (or your `--margins`). It is not the size of the scanned paper. In a book with side notes, each side margin is at least as wide as the notes' zone plus 0.25 in, the same on both sides.
2. **Every full-width page is centered on its text block** left to right on that canvas, whichever side of the spread it came from. Side notes, marginal numbers and stamps hang into the margins; if they would come within 0.05 in of the page edge, the page moves by the least amount that keeps them on it, and "Pages to check" lists it when that is 0.1 in or more. Marks that do not look like type (specks, a fringe of the paper's edge) do not move the page; one that the page edge cuts is listed. A narrower block (title page, contents page) is placed with its whole box. An indented quotation does not narrow a page: where the box without marginal print is within 8 % of the book's text width and both its edges are line ends, the page is centered on that box. A title page of centred lines of unequal length, which has no column edges and no marginal print, is placed with its whole box. Inner and outer margins add to the canvas width but pages are not shifted toward the spine.
3. **Pages with a running header hang from the top.** Full pages are registered on their header (or first body line), so text does not jump when you page through. A header that stands far below the head is the first line of a sunk page and does not count. A page whose first line would put it more than the snap away from the drop it has on its scan, and would move it by more than the snap, stays where the layout put it.
4. **A page that is not a full page keeps its drop from the head.** Chapter and section openings keep their sinkage, and a page that ends at the foot stands on the foot line of the full pages, when it is within a snap of it (the 80th percentile of the full pages' own jitter, at least 0.08 in); any other page keeps the distance it has on the scan. In a camera book, where the scans share no frame, the older rule applies: such pages sit on the bottom or the top.
5. **Floating pages keep their offset.** Title pages, dedications and similar pages keep their place relative to the text block, from side to side and from head to foot; a page whose offset would put its text off the page or within 0.05 in of its side stands at the frame's edge instead. Wherever a page is pushed in to fit, it keeps 0.05 in from the head and foot of the page (less where your margin there is smaller).
6. **Outliers get their own page.** An outlier whose content fits the book's page is laid out on it; any other gets its content plus the margins, never under two thirds of the book's page in either direction. Covers, plates and foldouts do not distort the book's page size.
7. **Blank pages** are dropped only before the first and after the last page with content; a blank page that is kept (inside the book, or anywhere with `--scope cover-to-cover`) is drawn blank, without the dust, streaks or leaf edges on its scan. A low-ink page with a line of glyph-sized pieces of ink, or a picture, is never blank, whatever OCR reads. A blank page that holds more than specks and streaks (a short row of glyphs, a lone number, a figure in outline) is possibly printed: kept, it is drawn as found; left out, it is listed in "Pages to check". With `--no-ocr` only a page with nothing but specks and streaks is blank.
8. **Manual edits beat automatic detection.** Whatever the detector decides, an adjustments-file entry or an exact `--outlier-pages` list wins.

---

## Iterating on a hard book

The pipeline is designed for a loop in which a person or an agent looks at cheap previews and fixes only what is wrong.

```bash
# 1. Plan the layout only. No PDF, no OCR; fast.
scantailor-reborn-cli process book.pdf --stop-after layout --diagnostics-dir d/

# 2. Review it.
scantailor-reborn-cli inspect d/book-layout-manifest.json --pages
#    and open d/layout-sheet-01.png, ...
#    (red: canonical frame, green: text block, orange: outlier)

# 3. Write adjustments.json for the pages that need it, then repeat step 1
#    with --apply-manifest adjustments.json (repeats are fast: unchanged scans come from the cache).
scantailor-reborn-cli process book.pdf --stop-after layout --diagnostics-dir d/ --apply-manifest adjustments.json

# 4. Satisfied? Write the PDF (OCR is reused for unchanged pages).
scantailor-reborn-cli process book.pdf -o book-clean.pdf --apply-manifest adjustments.json

# 5. Check every page of the PDF against its scan at reading size (the whole page at 150 DPI
#    or more), flagged or not. That run saved its manifest beside the PDF:
scantailor-reborn-cli inspect book-clean-manifest.json --pages
```

Pages with low confidence and pages listed in "Pages to check" get PNG overlays (`page-NNNN-diag.png`) in the diagnostics folder: green is the main text box, cyan retained headers and side clusters, red the clusters that did not set the box, blue traced text lines, and orange the outlines of `erase` rectangles. A red cluster outside the box is not on the page. Inside the box a speck (a full stop, a quotation mark) and a cluster no larger than a glyph or two are drawn; a larger red cluster is not; the manifest gives the reason of each (`layoutPlan.rejectedClusters`).

A page's confidence is the lowest of three terms: the split, the skew and the detection of the text block (the share of the clustered ink that the box retains). It is low below 0.75. `inspect --pages` marks such a page `LOW-CONF(split)`, `LOW-CONF(skew)` or `LOW-CONF(detection)`, after the weakest term. A weak skew peak at an applied angle under 0.05 degrees does not count. The manifest stores the terms per page (`confidenceTerms`).

Each run prints a line that starts with `Scale:` and says what the size of the output rests on (declared by the source, judged from the type, given by an option, or a fallback), with the size of the body type and of the page.

The end-of-run summary, `inspect` and `inspect --pages` list every page left out under "Pages left out: N" (the heading says what the names are: s1 is scan 1 of the source PDF, s1L and s1R its halves), one line each: the scan and half (`s1`, `s16R`), the reason in plain words (for example `cover: a dark sheet, not a paper page (87 % of it dark; ...)` or `blank page before the first page with print (0.12 % ink; ...)` (a cover, a library cover sheet, a blank page at the start or end, possibly printed, dropped by the adjustments file), and how to keep it (`--scope cover-to-cover`, `--cover-handling keep` for a cover sheet, or `"sN": { "keep": true }` in the adjustments file).

The end-of-run summary and `inspect --pages` end with "Pages to check": pages whose box or placement looks wrong, or that may have lost print. Each line gives the reasons and, where it can, an adjustments entry to start from (its rect is rounded outward to 0.01 in, so it cuts nothing of the box it names). Look at the overlay before using it.

| Message starts with | What it means | What to do |
| :--- | :--- | :--- |
| `The book's page is now N x M in; without the hand-made boxes (s1L, s1R) it would be ...` (or `the erasures (...)`, `the hand-made boxes and erasures (...)`) | The first line under "Pages to check", in the end-of-run summary and in `inspect --pages`; the adjustments report ends with it too. The `contentBox` and `erase` entries named, or such edits stored in the manifest the run read, changed the page size of the whole book by 0.01 in or more, so every page is placed anew, and pages you did not touch can now fit worse. Not printed when `--page-size` fixes the page. | Look at every page again. To keep the page as it was, correct the boxes named, or fix the size with `--page-size`. |
| `box N in wide`, `box N in tall` (typical M) | The box is over 8 % larger than the book's typical one: a gutter shadow or scan-edge ink was taken in, or the page holds more (a table, a line or caption wider than the block, which the width trim keeps; side notes do not count, as the width is that of the text block). The width reads `text block N in wide` where it is the text block's. `box N in wide, its text block M in: a piece stands ... beyond the text block` means a piece of ink beside the text, level with it, stands farther out than side notes stand; `a mark that recurs on N pages is drawn beside the text (a download stamp?)` means the same mark stands at the same place beside the text on several pages: if it is not print, erase it with `contentBox.rect`. | Look at the overlay; set `contentBox.rect` if the box is wrong. |
| `box larger than the book's page` | The box did not fit the book's page, so the page got a page of its own: the box plus the book's margins, at the body's scale. Nothing is cut, but the page is larger than its neighbours. | Look at the overlay; if the box holds junk beside the print (a stamp, a blot), `erase` it or set `contentBox.rect`. |
| `box touches the top edge of the scan` | Scan-edge ink was probably taken in, or the print runs off the scan. | Same. |
| `registration:` followed by `ambiguousTop`, `lowConfidence`, `shiftTooLarge` or `sinkage` | The page could not be lined up with its neighbours. `sinkage` is normal on a chapter opening. `shiftTooLarge` is not listed when the "running header" it was measured from stands more than a quarter down the box and more than 1 in below its top: that is taken for a line of the text, and the page stands as a page without a header does. | Check the header and the first lines; set `contentBox` or `offset` if they are off. |
| `marginal print outside the side margin moved the text N in to the left\|right` | Marginal print (side notes, or a mark that looks like type) would have come within 0.05 in of the page edge, so the page was moved off centre by N in. Nothing is lost. | Usually nothing. If the print is a stray mark, `erase` it; if it is a side note, the page is as close to centre as the notes allow. |
| `registration moved the page N in down` (or `up`) `(more than the snap, M in); check its head against its neighbours'` | Registration lined the page up on the book's header or body line, and that moved it by more than the snap (the head's jitter over the full pages; 0.1 in where there is none). The page's anchor or the book's line may be wrong, so its head may stand off its neighbours'. | Page through the neighbours; if the head is off, set `verticalRegistration` or `offset` for the page. |
| `header could not be moved into line (clamped)` | The aligned position would run off the page, so the block stopped at the edge. | Check that the header is where the book puts it. |
| `the desk mask removed N %` | Print may have been masked with the desk. | Look at the overlay; try `disableDeskMask` for the scan, or set `contentBox.rect`. |
| `the page is drawn blank, but N print-sized pieces of ink were found` | The page has no text block, yet print-sized ink was found on it. Streaks do not count, nor does a piece lower than 0.045 in (a hair, a speck) at least 0.1 in from the page's edges. | Look at the scan; set `contentBox.rect` if it holds print. |
| `the page is drawn blank although N % of it is ink, taken for the edges of the leaves under it; look at the scan` | Only the edges of the leaves underneath were found, and nothing is drawn; print inside those edges (a folio in the corner) goes with them | The scan at the leaf edges. If there is print, set `contentBox` on the page |
| `no line of print was found on the page, but N glyph-sized pieces stand in a row` (or `N marks larger than a speck and not a streak`, `N pairs of figures of type size side by side, as in a page number`, `N small pieces shaped like a glyph`, `N horizontal rules`)`: possibly printed, so it is drawn as found` | A low-ink page without a line of print or an OCR word, but with more than specks and streaks: a short row of glyphs (a word?), a mark (a lone number, a figure in outline, a blot), two small figures side by side (a folio such as "20" or "11"), one small glyph, or a horizontal rule. It is drawn as found, not blank. | Look at the scan; if it is dust, `erase` it or leave it. |
| `left out (sN): left out as a blank page, but N glyph-sized pieces stand in a row` (or one of the others above) `on it: possibly printed` | A blank page at the start or end was left out, but a short row of glyphs, a mark, a small folio, a small glyph or a rule stands on it. | Look at the scan; `"sN": { "keep": true }` puts the page back. |
| `ink left out of the box and not drawn` | Print-sized clusters lie outside the box (a header, a folio, a caption, side notes, line ends). The message counts them by side: a piece beside the box, level with any part of it, is `left` or `right`, even when it runs on past the head or foot. Leaf edges beside the box (a stack of 20 or more thin streaks, farther out than the book's side notes) are not counted; a lone hairline of the paper's edge is, as a number may be joined to it. | Use the suggested entry with the widened box, after checking it. |
| `the hand-made box cuts through N pieces of ink at its bottom edge` (or `top`, `left`, `right`) | On a page whose `contentBox` was set or nudged by hand, the edge of the box runs through connected pieces of ink: a letter, a serif, the tail of a comma, or a shadow. The size is that of the largest whole piece; its place is measured from the box's own edge. The part outside the box is not drawn. A piece counts from 20 px of ink outside, at least 2 px past the edge (at 600 DPI). | Look at the overlay. If it is print, use the suggested entry: your box widened to hold the cut pieces (pieces taller than print, such as a shadow down the page, are left aside). |
| `ink left out of the hand-made box and not drawn` | On such a page, connected pieces of the size of print lie wholly outside the box. They are counted by side, letter by letter (a folio of three figures is three pieces). The piece named is `the largest no taller than a line` of text, as the largest of all is most often a shadow; where every piece is taller, the largest is named and the message says so (`none is as low as a line of text`). Its place is given in the frame of `contentBox.rect`. Shadows, leaf edges and desk that you left out on purpose are counted too: the tool cannot tell them from print here. | Look at the overlay all round the box, at the piece named first, then at every side named: a folio, a header or a side note may be among them. If all of it is junk, nothing is to be done. |
| `an erase rectangle cuts through N pieces of ink` | An edge of the page's `erase` rectangles runs through connected pieces of ink: half a comma, the end of a letter, or a shadow that goes on outside. The part inside is erased, the rest is drawn. A piece that runs from one rectangle into an adjoining one is not cut, and stray pixels (under 20 px, or one row, at 600 DPI) do not count. The piece named is the largest no taller than a line of text, else the largest; its size is that of the whole piece, its place is in the frame of `erase`. | Look at the overlay along the edges of the orange rectangles. If a piece is print, move the edge clear of it; if it is junk, enlarge the rectangle or leave it. |
| `the box was trimmed to the book's text width` | The box was cut to the book's text width. Only pieces that do not look like text are cut (a paper rim, a rule, line art), but print joined to such a piece goes with it (a folio, a line end). | Same. |
| `... erased inside the box` | A text-sized piece inside the box is not drawn. | Look at the overlay; the current box is suggested. |
| `N pieces of ink the height of a text line left out of the box in the gutter strip` | In the strip at the cut of a split scan, three or more pieces level with the box join no line and lie outside the box. | Look at the overlay; check the line ends or starts at the gutter. |
| `N pieces of print were joined to the crease at the gutter` | Letters touched the crease of the spine. Only the crease's middle was erased and the letters stay, but the part of a letter that lay under it is gone. | Look at the page at the named edge; check the first or last letters of the lines beside the crease. |
| `box overflows the canvas` | The box runs past an edge of the page; what lies past it is cut off. | Reduce `contentBox.rect` or enlarge the page. |
| `N marks beside the text, not type, run off the page at the left\|right (largest W x H in)` | Small marks that do not look like type (specks, a fringe of the paper's edge, pieces of a stamp) do not move the text; the page edge cuts these or leaves them off. | Look at the scan. If they are print, set the suggested `contentBox.rect`; the page is then placed by the whole box. |
| `N pieces beside the text left out with writing that runs down the side margin (largest W x H in)` | Writing whose letters lie on their side was left out as a download stamp, and these pieces went with it, but they do not recur at the same place on three pages. | Look at that margin in the scan. If a side note or a number is missing, set `contentBox.rect` on the page. |
| `N dark mark(s) (largest W x H in) at the place of the light mark left out` | Dark ink crosses the place of a watermark that was erased. It is drawn as far as the page reaches, but does not count for the layout. | Look at the foot of the scan. If it is print, set `contentBox.rect` to take it in. |
| `small shapes are filled in on this page: about N (...), M for every 1000 pieces of type` | The eyes of e and a, the insides of figures or an ornament came out black, and the book as a whole was not opened. | Look at body, notes and folio beside the scan. If many letters are filled in, run the book with `--open-counters on`. |
| `small shapes stayed filled in on this page, although the book was opened: about N (...)` | The book was opened, but on this page many small shapes were not clearly eyes and stayed blots. | Read figures, note numbers and small italics from the scan. `--open-counters on` opens more, at the risk of a wrong letter. |
| `N of M pieces of type came apart when the filled-in shapes were opened` | Letters that touched were parted, or letters with very thin strokes may be broken. | Look at three lines beside the scan. If letters are broken, run the book with `--open-counters off`. |
| `N words or bars are solid ink (largest W x H in, X in from the left and Y in from the top of the page)` | Small print, mostly side notes, is a black bar on the page as drawn. | Look at the place on the scan. If it can be read there, the words are lost in the output; try `--open-counters on` if it was off. |
| `the text block touches ... edge of the page`, `the text block stands at ... edge of the page` | The block may have been pushed in to fit. "Touches" means the margin is 2 px or less; "stands at" means it is within the 0.05 in that a page pushed in to fit keeps at head or foot. | Check the margin. |
| `... at a line end ... off the page` | A mark at a line end is drawn past the canvas. | Look at the overlay; widen the margin on that side. |

A page with a manual content box gets no cluster messages (ink left out of the box, trimmed, erased, gutter, crease), as the clusters were judged against the detector's box. It gets the two messages on the hand-made box instead (the ink it cuts, the ink it leaves out), and the desk, overflow, edge contact and line-end ones. A mark smaller than print wholly outside the box (a full stop, an accent) gives no message.

A rejected mark that stands at the same place (within 1 px) on at least four pages is taken for a stamp or a watermark and is not drawn. It does not put a page into "Pages to check"; one line says so: `Recurring marks not drawn (taken for stamps)`, with the number of marks, the pages and the largest mark. If one of them is print (a running header at the same place on every page of a born-digital PDF), set `contentBox` on those pages.

Writing that runs down the side margin (a download stamp turned 90 degrees) is left out whole. One line names the pages: `Left out: writing or marks that run down the side margin on pages ...`. A page is also listed under "Pages to check" unless the same pieces stand at the same place on at least three pages, as a stamp's do. If it is print, set `contentBox` on those pages.

A light mark at the foot of the scans that a scanning service put on after the scan, such as "Digitized by Google", is erased from the pages, and OCR does not read it. The tool takes a line for such a mark only when it is at least 0.5 in wide, stands in the lowest tenth of the page on a quarter of the scans (at least three), is pale in the scan and clearly paler than the print, is the same picture at the same place of every scan, and the text lies elsewhere under it from scan to scan. A printed line moves with its page and stays; so does everything at the head. One line says what was erased: `Left out: a light mark that recurs at the foot of 8 scans (a watermark?). To keep it, give --keep-light-marks.` Where the pages do not move either, where a run has too few scans to tell, where the mark is a little too dark to be sure, or where it stands at another place on scans of another size, it stays, and a line that starts with `Kept:` names the `erase` entry that takes it off. It also stays on a scan where other light ink runs into it (red ink, a pencil note, a pale footnote), because erasing it would cut that ink; a `Kept:` line names those scans. Scans in 1 bit have no grey to judge, so their marks stay. A pen stroke left at the place of the mark does not count for the layout, and its page is listed in "Pages to check".

### Adjustments file

Strict JSON. Keys starting with `_` and the keys `note`, `comment` and `notes` are ignored, so you can annotate freely; an entry that holds only a note is no edit and keeps no page in the book.

```json
{
  "version": 1,
  "book":  { "page-size": "octavo", "margins": "0.75in", "outlier-pages": "1,s45L" },
  "scans": { "s12": { "split": "single" },
             "s30": { "splitX": "52%", "disableRectification": true } },
  "pages": { "s45L": { "skew": -0.4,
                       "contentBox": { "nudge": { "top": "-2mm", "bottom": "+0.1in" } } },
             "77":   { "tier": "standaloneFloating", "keep": true },
             "s88":  { "contentBox": { "rect": ["1.0in", "1.2in", "4.1in", "6.6in"] },
                       "offset": { "y": "+1mm" } },
             "s14":  { "erase": [["2.6in", "8.6in", "4.95in", "9.45in"]] } }
}
```

- **Page names.** `"45"` is output page 45 of the run you are looking at. `"s12"` is scan 12 of the source PDF, counted from the start of the PDF even with `--page-range`. `"s12L"` and `"s12R"` are the left and right halves of a split scan. Prefer scan names: they survive changes in splitting or pruning. More specific names win (`s12L` over `s12`).
- **`book`**: any ordinary option, with the flag name as key (without `--`).
- **`scans`**: `split` (`single`, `spread`, `auto`), `splitX` (`"52%"` or a length), `disableRectification`, `disableDeskMask`, `disableDescreen` (keep a 1-bit scan's dithered shading, for example when it is a picture).
- **`pages`**: `skew` (degrees), `disableDewarp`, `contentBox.rect` `[left, top, right, bottom]`, `contentBox.nudge` `{top, left, bottom, right}` (positive moves an edge right or down), `erase` (rectangles whose ink is not print, below), `offset` `{x, y}`, `tier` (`fullBody`, `edgeAnchoredPartial`, `standaloneFloating`), `outlier` (true or false), `pageSize` (an outlier's own size, same aspect), `keep`, `drop`, `runningHeader` (`automatic`, `present`, `absent`), `verticalRegistration` (`automatic`, `anchor`, `boxTop`), `borderFallback` (`automatic`, `forced`, `disabled`), `binarizeDPI` (`600` or `1200`: threshold this page at 1200 DPI).
- **Frame of `contentBox.rect` and `erase`.** Lengths are measured from the top-left corner of the cleaned page: the scan, or the half of it that the page name stands for, after rectification, splitting, deskew and dewarp and before margins are added, which is exactly the picture `page-NNNN-diag.png` in the diagnostics folder (one pixel of that file is `1px`, 600 to the inch). It is neither the source scan nor the output page, and not the contact sheet, which shows output pages.
- **`erase`** removes a library stamp, a date stamp, handwriting or an ink blot, also inside the text block: `"erase": [["2.6in", "8.6in", "4.95in", "9.45in"], ...]`, one or more rectangles `[left, top, right, bottom]`.
  - Ink inside the rectangles is not print. It is not drawn, OCR does not read it, and it does not count for the content box, the text block, the header, the blank check, the page size or "Pages to check". Everything inside a rectangle goes, print too, so keep it clear of the type: "Pages to check" says when an edge cuts through ink, not when print lies wholly inside. On a camera page the scale of the text stays the one measured with the erased ink, so a stamp that made the text block taller can leave the type a little small.
  - On a split scan name the half (`s12L` or `s12R`). Under `s12` an `erase` is applied to neither half and reported as `IGNORED`, because each half has its own frame; every other key under `s12`, also `contentBox.rect`, goes to both halves.
  - It works with or without `contentBox` on the same page. A rectangle that reaches past the page is clipped. The report gives the number of rectangles, and lists one that held no ink.
  - The page always gets an overlay, which outlines the rectangles in orange. A page with an `erase` entry stays in the book; add `"drop": true` to remove it.
  - The scans still come from the cache when a rectangle changes. The skew and the dewarp stay those measured with the stamp on the page; set `skew` or `disableDewarp` if the stamp disturbed them.
- **Lengths** need a unit: `in`, `mm`, `cm`, `pt`, `px` (pixels of the 600 DPI processing raster).
- Mistakes are reported all at once, with suggestions, before any scan is processed. The run prints which entries were applied and which were ignored (and why), and the options of the `book` section, with the flag that won where the command line overrode one (`scope: substantive (overridden by --scope cover-to-cover on the command line)`). The manifest records the same. Each entry is counted once, as applied or ignored; a single part of an entry that had no effect (a rectangle without ink, `page 2 erase: no ink in rectangle 1`; an `erase` replaced by a more specific entry, `45 erase: replaced by the entry for s14`), and an edit stored in a manifest that found no page, add an `IGNORED` line of their own, so the counts can exceed the number of entries.

---

## Examples

Cover and page selection:

```bash
scantailor-reborn-cli process article.pdf -o clean.pdf --exclude-pages 1 --page-range 2-16
```

Flatbed scans, no dewarping or perspective correction:

```bash
scantailor-reborn-cli process flatbed.pdf -o clean.pdf --no-dewarp --no-perspective
```

Fraktur with a deep binding crease:

```bash
scantailor-reborn-cli process goethe.pdf -o clean.pdf --ocr-languages "deu_frak+deu" --gutter-trim-width 32
```

Fixed output size and wider margins:

```bash
scantailor-reborn-cli process raw.pdf -o print.pdf --page-size 6x9in --margins "top=0.3in,bottom=0.3in,left=0.6in,right=0.6in"
```

Smartphone photos wrapped in a PDF at 72 DPI, with a known source resolution:

```bash
scantailor-reborn-cli process photos.pdf -o clean.pdf --input-dpi 300
```

---

## Using it with an AI agent

The repository includes an agent skill that teaches an agent to drive the loop above: plan, inspect, write an adjustments file, repeat. The skill is only instructions. It also says which model should lead the work and which models should look at pages, and it keeps a handoff and a resume prompt in a work folder beside the book, so that a long book can be finished in a later session. It needs `scantailor-reborn-cli` on your `PATH` (see [Installation](#installation)), and tells the agent how to install it if it is missing. The skill's version matches the tool's: install the skill from the same release you build the tool from, because the skill documents that release's options.

**Claude Code** (any folder, nothing to clone):

```
/plugin marketplace add AthanasiusOfAlex/ScanTailorReborn
/plugin install scantailor-reborn@scantailor-reborn
```

The plugin does not update itself. To update it, run both commands:

```
/plugin marketplace update scantailor-reborn
/plugin update scantailor-reborn@scantailor-reborn
```

If `/plugin marketplace list` no longer shows the marketplace, add it and install the plugin again with the two commands above.

**Claude Code or Antigravity, working inside a clone of this repository**: nothing to install. Claude Code reads `.claude/skills/scantailor-reborn` and Antigravity reads `.agents/skills/scantailor-reborn` when you open the clone.

**Any other setup**: copy [`plugins/scantailor-reborn/skills/scantailor-reborn/`](plugins/scantailor-reborn/skills/scantailor-reborn/) into your agent's skills folder. For a personal Claude Code skill that is `~/.claude/skills/`.

---

## Architecture

```
Sources/
├── CTesseract/                 # C bridge to libtesseract and liblept
├── ScanTailorContracts/        # Geometry, raster, OCR types and protocols (no platform imports)
├── ScanTailorCore/             # Algorithms: deskew, split, binarize, dewarp, layout (no platform imports)
├── ScanTailorPortableBackend/  # Pure-Swift CPU compute
├── ScanTailorAppleBackend/     # Metal, Apple Vision OCR, PDFKit/CoreGraphics I/O
├── ScanTailorTesseractBackend/ # Tesseract C-FFI wrapper
├── ScanTailorPipeline/         # Pass coordinator, dual OCR engine, manifest
└── ScanTailorCLI/              # The scantailor-reborn-cli executable
```

---

## Documentation

- [Architecture](docs/ARCHITECTURE.md): design rules, package layers, the passes, the manifest, cache and parallelism.
- [Pipeline stages](docs/PIPELINE.md): how each stage works, with its defaults, the reasons behind them and its known limits.
- [Development](docs/DEVELOPMENT.md): building, tests, the real-book corpus, the agent skill, releasing.
- [Changelog](CHANGELOG.md)

## License

[MIT License](LICENCE.md). Copyright (c) 2026 **AthanasiusOfAlex**.

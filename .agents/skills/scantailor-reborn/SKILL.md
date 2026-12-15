---
name: scantailor-reborn
description: Turn scanned or photographed books (PDF) into clean, uniform, searchable black-and-white PDFs with the scantailor-reborn-cli tool, and fix pages that automatic layout gets wrong through an adjustments file. Use when the user wants to clean up, deskew, split, re-margin, resize or OCR a scanned book or article PDF, or wants to inspect or correct the layout of such a run.
---

# ScanTailorReborn (`scantailor-reborn-cli`)

Turns a raw book scan PDF into a 1-bit, searchable PDF with uniform pages (300 DPI by default; pages are thresholded, smoothed and read by OCR at 600 DPI first). You drive it as a loop: plan cheaply, look, correct only what is wrong, then render once.

## 0. Check the tool first

Run `command -v scantailor-reborn-cli`. If it prints nothing, **stop** and tell the user it is not installed. Do not guess at other tools. Offer:

```
brew tap AthanasiusOfAlex/scantailor-reborn && brew install scantailor-reborn
```

or, from source (macOS 14+, Swift 6, `brew install tesseract`):
`git clone https://github.com/AthanasiusOfAlex/ScanTailorReborn.git && cd ScanTailorReborn && swift build -c release`, then put `.build/release/scantailor-reborn-cli` on the `PATH`.

`scantailor-reborn-cli --help` is the authoritative option list; trust it over this file if they differ.

## 1. Ask what you cannot see

Before the first run, find out (ask only what is not already clear):
- Languages of the text (`--ocr-languages`, e.g. `grc+lat+eng`, `frk`). Greek or Fraktur selects the dual OCR engine automatically.
- Flatbed scans (add `--no-dewarp --no-perspective`) or camera photos (leave the defaults).
- Whether the output size is known (`--page-size 6x9in` or `--content-box-size`). Otherwise it is estimated from the type size.
- Whether the first scanned page is a recto (default) or verso (`--first-page-side verso`).

## 2. Plan the layout only (fast: no PDF, no OCR)

```
scantailor-reborn-cli process book.pdf --stop-after layout --diagnostics-dir d/ [options]
scantailor-reborn-cli inspect d/book-layout-manifest.json --pages
```

The manifest is named `<input-stem>-layout-manifest.json`. `inspect --pages` prints one line per output page (scan, side, tier, page size, text size, margins, skew, confidence, notes). `inspect --json` is the same data for programs. Contact sheets are `d/layout-sheet-NN.png` (red: canonical frame, green: text block, orange: outlier); `d/page-NNNN-diag.png` overlays exist for low-confidence pages and for pages listed in "Pages to check" (`--all-diagnostics`: every page). Look at the images, not only the numbers.

Pages worth checking: those marked `LOW-CONF(term)` (`term` names the weakest of split, skew, detection) or flagged in "Pages to check", pages whose margins differ from their neighbours', and any page marked as an outlier. Side notes, marginal numbers and references, and the label and page-number columns of a contents page are kept when they look like type and stand level with a line, in a column of such marks, or in the book's marginalia zone (`marginaliaModel` in the manifest); on contents pages, indexes and pages with marginal numbers, still check that they lie inside the green box; if one is cut off, widen the page's `contentBox.rect` to take it in.

"Pages to check" messages, and what to do:
- `box N in wide/tall`, `box touches the top edge`: gutter shadow or scan-edge ink may be in the box, or the page holds print wider than the block (a long line, a caption, marginal numbers: the width trim keeps text). Look at the overlay; set `contentBox.rect` if the box holds junk.
- `box larger than the book's page`: the box did not fit, so the page got a larger page of its own; nothing is cut. Check that the box holds only print; set `contentBox.rect` if it takes in junk.
- `marginal print outside the side margin moved the text N in to the left|right`: side notes, marginal numbers or a kept speck would have come within 0.05 in of the page edge, so the page was moved off centre by N in (listed from 0.1 in). Nothing is lost. Usually do nothing; if the print is a stray mark, erase it with `contentBox.rect`, and if the box is wrong, set it by hand (a box set by hand is never shifted).
- `registration: ...`, `header could not be moved into line (clamped)`: the page is not lined up with its neighbours (`sinkage` is normal on a chapter opening). Check the header and first lines.
- `the page is drawn blank, but ... ink was found`, `ink left out of the box`, `box was trimmed to the book's text width`, `erased inside the box`, `left out of the box in the gutter strip`, `joined to the crease at the gutter`, `desk mask removed N %`: print may be lost. Look at the overlay. The suggested entry with the widened box takes the left-out ink in; check it before using it. A line `Recurring marks not drawn (taken for stamps)` is not a page: if one of those marks is print (a running header at the same place on every page of a born-digital PDF), set `contentBox` on those pages.
- `box overflows the canvas`, `text block touches the ... edge`, `mark at a line end falls off the page`: the box or a mark meets the page edge. Check the margin; reduce the box or enlarge the page.

If the manifest says `physicalScaleAmbiguous: true` (page would come out far larger than a book), **ask the user** for the page size instead of choosing one: octavo, trade paperback, A5, A4, or custom `<w>x<h>`; then pass `--page-size`.

## 3. Correct with an adjustments file

Write `adjustments.json`, then rerun step 2 with `--apply-manifest adjustments.json`. Repeats are fast because unchanged scans come from the cache. The run reports which entries were applied and which were ignored; check that report. Mistakes are all reported before any work starts.

```json
{
  "version": 1,
  "book":  { "page-size": "octavo", "margins": "0.75in", "outlier-pages": "1,s45L" },
  "scans": { "s12": { "split": "single" }, "s30": { "splitX": "52%", "disableRectification": true } },
  "pages": { "s45L": { "skew": -0.4, "contentBox": { "nudge": { "top": "-2mm", "bottom": "+0.1in" } } },
             "77":   { "tier": "standaloneFloating", "keep": true },
             "s88":  { "contentBox": { "rect": ["1.0in", "1.2in", "4.1in", "6.6in"] }, "offset": { "y": "+1mm" } } }
}
```

- **Names**: `"45"` = output page 45 of the run you are looking at; `"s12"` = scan 12 of the source PDF (counted from the start of the PDF, even with `--page-range`); `"s12L"`/`"s12R"` = halves of a split scan. **Prefer scan names**: they survive changes in splitting and pruning. More specific names win.
- **`book`**: any ordinary option, flag name without `--`. Flags on the command line win.
- **`scans`**: `split` (`single`|`spread`|`auto`), `splitX` (`"52%"` or a length), `disableRectification`, `disableDeskMask`, `disableDescreen`.
- **`pages`**: `skew` (degrees), `disableDewarp`, `contentBox.rect` `[left, top, right, bottom]`, `contentBox.nudge` (positive moves an edge right/down), `offset` `{x,y}`, `tier` (`fullBody`|`edgeAnchoredPartial`|`standaloneFloating`), `outlier`, `pageSize`, `keep`, `drop`, `runningHeader` (`automatic`|`present`|`absent`), `verticalRegistration` (`automatic`|`anchor`|`boxTop`), `borderFallback` (`automatic`|`forced`|`disabled`), `binarizeDPI` (`600`|`1200`).
- Lengths need a unit: `in`, `mm`, `cm`, `pt`, `px` (px of the 600 DPI raster). Keys starting with `_` and `note` are ignored: use them to explain each edit.

Manual entries always beat automatic detection. An exact `--outlier-pages` list replaces automatic outlier detection completely.

## 4. Know the layout rules before "fixing" things

- Canvas = largest clean text block + 0.25 in top/bottom + 0.5 in left/right; in a book with side notes each side margin is at least the notes' zone + 0.25 in, the same on both sides. A page whose text block has the full width is centered on the text block, and side notes, marginal numbers and stamps hang into the margins (a page with notes on one side is not off centre). A narrower block (title page, contents page) is placed with its whole box.
- Pages with a running header near the head hang from the top. Any other page that is not a full page keeps the drop it has on the scan: chapter openings keep their sinkage, title and front-matter pages their height; a block that starts at the head hangs from the top, one that ends at the foot stands on the foot line of the full pages. A header far below the head is the first line of a sunk page and does not count. A page that looks "wrong" may be following these rules; change its `tier` only when it really is classified wrongly.
- Covers, plates and foldouts get their own page (outliers): the book's page when their content fits it, otherwise their content plus the margins, never under two thirds of the book's page in either direction. A manual `pageSize`, origin or offset keeps the scan-size page. Blank pages are dropped only before the first and after the last page with content.
- JSTOR, Project MUSE, Google Books and Internet Archive cover sheets are dropped by default (`--cover-handling auto|strip|keep`).

## 5. Image quality: smoothing, resolution, dither

The defaults suit most books: contours are smoothed (`--smoothing both`), pages are thresholded and read by OCR at 600 DPI, and the PDF is written at 300 DPI. Smoothing never changes the weight of the strokes. Change a setting only when a look at the pages calls for it:

- **Ragged or broken letters on a few hard pages** (small type, a poor photocopy): set `"binarizeDPI": 1200` on those pages in `pages`. It costs 1 to 2 s more per page. `--binarize-dpi 1200` does it for the whole book.
- **Fine detail lost in the 300 DPI PDF** (small footnotes, music, Greek accents): `--output-dpi 600`. Files grow nearly threefold.
- **Smoothing has damaged something** (fine engraving, deliberately rough type): `--smoothing morph` or `--smoothing off`; `savgol` alone keeps the stronger of the two steps.
- **1-bit scans with shaded gutters or edges** are descreened automatically: `inspect --pages` marks their pages `descreened`, and the summary counts the scans. If a dithered picture came out washed away, set `"disableDescreen": true` on that scan in `scans` (`--no-descreen` for the whole book).
- **OCR is too slow** on a long book: `--ocr-dpi 300`.

Check the effect by rendering a few pages (`--page-range`) and looking at them at high zoom before running the whole book.

## 6. Render

When the layout looks right, run without `--stop-after`:

```
scantailor-reborn-cli process book.pdf -o book-clean.pdf --apply-manifest adjustments.json [options]
```

OCR for unchanged pages is reused. Add `--timings` to see where time goes; `-j N` sets parallelism (default 4; memory grows with it). `--no-cache` ignores the cache; `--cache-dir` moves it.

## Habits

- Never overwrite the user's original PDF; write to a new path.
- Keep every run's `adjustments.json` and tell the user where it is, so the result can be reproduced.
- Report in the user's terms: which pages you changed and why, and which pages remain doubtful.
- Don't invent flags. If you need something the CLI lacks, say so.

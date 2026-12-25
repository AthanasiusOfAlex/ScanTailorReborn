---
name: scantailor-reborn
description: Turn scanned or photographed books (PDF) into clean, uniform, searchable black-and-white PDFs with the scantailor-reborn-cli tool, check the result page by page against the scans, and fix pages that automatic layout gets wrong through an adjustments file. Use when the user wants to clean up, deskew, split, re-margin, resize or OCR a scanned book or article PDF, or wants to inspect or correct the layout of such a run, or to go on with a clean-up begun in an earlier session.
---

# ScanTailorReborn (`scantailor-reborn-cli`)

Turns a raw book scan PDF into a 1-bit, searchable PDF with uniform pages (300 DPI by default; pages are thresholded, smoothed and read by OCR at 600 DPI first). You drive it as a loop: plan the layout cheaply, look, correct only what is wrong, render, then check every page of the PDF against its scan.

The session that talks to the user is the **arbiter**: it decides, and it may hand the looking to helpers (section 7). A book can take more than one session, so the state is kept in files from the first run (section 8). Read both sections before the first run.

## Four rules that keep the text whole

Lost print is the worst fault; a little junk left on a page is the lesser one. Eight agents were tested with this tool (v1.1.0): none noticed print lost on an unflagged page, and three of the five that moved a box or a split cut off text that the automatic run had kept, and did not notice that either.

1. **Look at reading size, beside the scan.** Judge text only on an image in which you can read the body type: the whole page at 150 DPI or more, edges and small type at 200 to 300 DPI, with the same page of the source scan open next to it. A contact sheet (40 DPI) shows where a block stands and nothing else. Five of the eight agents reported from sheets of 33 to 64 DPI that nothing was clipped; on every one of those books print was missing. A clean page with four lines missing looks clean: only the scan shows it. Commands and what to compare: section 6.
2. **The rendered PDF is what you check, every page of it.** The layout run draws no final page: what the render does to a page shows only in the PDF. A test render of some pages (`--page-range`) can differ from the render of the whole book, because page size, header line and margins are taken from all the pages of the run. With `--apply-manifest` and the manifest of the whole book's run, a page drawn again has the book's content (marks left out, text block, scale, blank pages, covers, the opening of small shapes); only the page size and the position on the page can differ.
3. **Unflagged pages lose text too.** In the test 78 of the 233 pages with lost print had no warning. The tool warns of more now, but a clean list is not a clean book. The flags say which pages to look at first; they do not say which pages you may skip.
4. **Every manual edit acts beyond what it names.** `contentBox.rect` drops everything outside it, folio and running header included. A box of another size can change the page size of the whole book, and with it the place of every page. `splitX` takes from the facing page what it gives to this one. A nudge centres the page anew. So after any change of a box or a split, look at every page again: first those whose line in `inspect --pages` changed (section 3), and after the render all of them.

## 0. Check the tool first

Run `command -v scantailor-reborn-cli`. If it prints nothing, **stop** and tell the user it is not installed. Do not guess at other tools. Offer:

```
brew tap AthanasiusOfAlex/scantailor-reborn && brew trust AthanasiusOfAlex/scantailor-reborn && brew install scantailor-reborn
```

or, from source (macOS 14+, Swift 6, `brew install tesseract`):
`git clone https://github.com/AthanasiusOfAlex/ScanTailorReborn.git && cd ScanTailorReborn && swift build -c release`, then put `.build/release/scantailor-reborn-cli` on the `PATH`.

`scantailor-reborn-cli --help` is the authoritative option list; trust it over this file if they differ. To look at pages you also need `pdftoppm` (poppler), or another program that turns PDF pages into images, and one that crops them (`magick`, `sips`).

## 1. Ask what you cannot see

Look at a few scans first, then ask what is not already clear. When nobody can be asked, take the default given here, go on, and mark the guess in the handoff (section 8) and in the final report.

- **Languages of the text**: `--ocr-languages`, e.g. `grc+lat+eng`, `frk`. Without it the text is read as English. If nobody can say, name the languages you see on the pages. Ancient Greek (`grc`), Latin or Fraktur selects the dual OCR engine automatically.
- **Flatbed scans or camera photos**: for flatbed scans add `--no-dewarp --no-perspective`; for photos, or when in doubt, leave the defaults.
- **Output size**: the size of the printed page, if the user knows it (see "The scale line"). Default: the size the source declares; where that is too large for a book (photos wrapped as a PDF), it is judged from the type, with the body type at 10 pt.
- **First scanned page**: a recto (default) or a verso (`--first-page-side verso`). Odd printed page numbers are rectos.
- **Covers and blank ends**: by default (`--scope substantive`) the PDF holds the book's pages, from the first front-matter page to the last page with text. Covers, library cover sheets (JSTOR, Project MUSE, Google Books, Internet Archive) and blank pages at the ends are left out and listed. `--scope cover-to-cover` keeps every scan. `--cover-handling sheets` drops only the library sheets, `keep` drops none. A cover that is kept is drawn whole.
- **Blank pages inside the book** are kept, so that rectos stay rectos. Take one out (`"drop": true`) only if the user wants it.
- **Library stamps, handwriting, ink blots**: ask whether they should go. If nobody can be asked, leave them (a note in the margin may be what the owner wants), treat all of them alike, and say so in the report. To take them out use `erase` (section 3), not a smaller box. A stamp that the automatic box cuts through, or that makes its page taller than the others, is no loss of print: leave it as drawn, or complete it with a hand-made box, and say which in the report.

**Do not change an option you do not understand to cure a layout fault.** `--ocr-engine` is an example: OCR also has a say in what is blank. A low-ink page without a line of glyphs or a picture is blank unless the engine reads a word on it, and library cover sheets are known by their text. Another engine, or `--no-ocr`, can put other pages into the book, and every page number after them shifts.

## 2. Plan the layout only (fast: no PDF, no text layer)

```
scantailor-reborn-cli process book.pdf --stop-after layout --diagnostics-dir d/ [options]
scantailor-reborn-cli inspect d/book-layout-manifest.json --pages
```

The manifest is named `<input-stem>-layout-manifest.json`. `inspect --pages` prints one line per output page (scan, side, tier, page size, text size, margins, skew, confidence, notes), then "Pages left out" and "Pages to check" with the reasons. The run itself ends with the page numbers of "Pages to check" only: the reasons are here. Without `--pages` you get the summary of the book, the adjustments report and "Pages left out", but not "Pages to check". `inspect --json` is the page table for programs. The names: `s5` is scan 5 of the source PDF, `s5L` and `s5R` its left and right halves.

**Read all that the run prints.** Do not filter it with `grep`: in the test that hid a warning about three pages. Read the adjustments report, the lines on the whole book (scale, page size), "Pages left out" and "Pages to check".

The images: contact sheets `d/layout-sheet-NN.png` (red: canonical frame, green: text block, orange: outlier) for the placement; `d/page-NNNN-diag.png`, the overlay of a page at 600 DPI, for low-confidence pages and pages to check (`--all-diagnostics`: every page). On an overlay green is the box, cyan the ink that made it, red the ink that did not, blue the traced lines, orange the outline of your `erase` rectangles. Red outside the box is not drawn. Red inside the box is drawn if it is a speck, a lone glyph or ink of the gutter strip, and as a rule erased if it is larger; inside a hand-made box all of it is drawn.

At this stage look at: every page in "Pages to check"; pages marked as outliers or whose size or margins differ from their neighbours'; contents pages, indexes and pages with side notes or marginal numbers (is every column inside the green box?). The full check comes after the render (section 6).

**`LOW-CONF(term)`** says that a measurement was not sharp: `split`, `skew` or `detection`, mostly the skew. It says nothing about what is on the page. In a book of camera photos, early print or two columns most pages can carry it. Then it no longer sorts the pages: do not put it down to "camera photos" and go on, and do not look only at "Pages to check". Every page is looked at all the same.

If the manifest says `physicalScaleAmbiguous: true` (page would come out far larger than a book), **ask the user** for the page size instead of choosing one: `octavo`, `trade-paperback`, `A5`, `A4`, or custom `<w>x<h>`; then pass `--page-size`.

**The scale line.** Every run prints one line that starts with `Scale:` (`inspect` repeats it; the manifest has `scaleBasis`). It says what the size of the output rests on: `as the source declares`, `judged from the type`, `as given`, or `a fallback`. Read it before you go on. When it says `judged from the type` or `a fallback`, or adds that the body type is small or large for a book, look for the true size: the height in a library catalogue record of the edition (often in cm), or a printed copy. The page in the line is the text block plus margins, not the printed sheet, so compare like with like: the height of the text block (`inspect --pages`, column text) with that of a printed copy, or the source's page with the catalogue height when the scan is cropped to the paper. Then correct it if it is off by more than a few per cent:

- `--input-dpi N` changes page and type together, on any source: the page size that the source PDF declares is multiplied by 72/N. The line gives the number in use (`the same as --input-dpi 336`); for a book that should be k times as large, divide that number by k. Where the line says `as the source declares`, the number in use is 72: `--input-dpi 60` makes the book 1.2 times as large. **Do not give the resolution of the scan there:** `--input-dpi 300` would shrink such a book to a quarter.
- `--page-size WxH` sets the page of the output. Only where the declared size is too large for a book does it also scale the type, by fitting the whole scan to that page, so it is right when the scans are cropped to the paper. On other sources the type keeps its size.

If you find no size, keep the scale and tell the user what it rests on. A small body type can be true: the tool never changes a declared scale for it.

### "Pages to check": what each message means

N, M and X stand for numbers, a slash for a choice of words. Look at the overlay and at the scan before you act.

| Message | What it means | Look at, and do |
|---|---|---|
| **Print may be lost** | | |
| `ink left out of the box and not drawn: N pieces above / below / left / right` | Print-sized ink lies outside the box, on the side named | Header, folio, side notes, line ends on that side. Print: widen the box. Not print, so nothing to do: the edges of the leaves below (tall areas of fine vertical lines at the outer side), the shadow of the scan's edge (a solid black corner, a thin strip along the foot), a streak |
| `the box was trimmed to the book's text width: N text-sized pieces cut off at the …` | A rim, a rule or line art was cut away at that side, and print joined to it went along | Folio and line ends at that side. Widen the box if one is gone |
| `N text-sized pieces erased inside the box (… X in from its left edge, Y in from its top)` | A larger piece inside the box was not taken for print | Go to that place. If it is print, set the box by hand: everything in a hand-made box is drawn |
| `N pieces of ink the height of a text line left out of the box in the gutter strip, at its left / right edge` | Ink beside the cut of a split scan joins no line | First or last letters of every line on that side. Every word whole: the pieces are the gutter's shadow, nothing. Letters missing: widen the box there; if the cut itself runs through letters, `splitX` |
| `N pieces of print were joined to the crease at the gutter, at the left / right edge` | The spine's crease was erased, and the part of a letter under it with it | The letters beside the crease, at 300 DPI. Shaved but readable: leave them. Unreadable: a hand-made box draws them, and the crease with them |
| `the desk mask removed N % of the scan` | Much of the scan was taken for the desk round the paper and blanked | Compare the whole page with the scan. If print is gone: `disableDeskMask` for the scan |
| `the page is drawn blank, but N print-sized pieces of ink were found on it` | The page has no box, so nothing on it is drawn | The scan. If it holds print, `contentBox.rect` draws it. A hair or a shadow: nothing |
| `the page is drawn blank although N % of it is ink, taken for the edges of the leaves under it; look at the scan` | The tool found only the edges of the leaves underneath and drew nothing. Print inside those edges (a folio in the corner) goes with them | The scan, at the leaf edges. Only edges: nothing. If there is print: the suggested `contentBox.rect` holds all the ink of the page; cut it down to the print |
| `no line of print was found on the page, but …: possibly printed, so it is drawn as found` | A nearly empty page holds more than specks: `N glyph-sized pieces stand in a row` (a word?), `N marks larger than a speck and not a streak`, `N pairs of figures of type size side by side, as in a page number`, `N small pieces shaped like a glyph`, `N horizontal rules` | The scan. Print: leave it. Dirt: `erase` it |
| `left out (sN): left out as a blank page, but … on it: possibly printed; look at the scan` | The same on a page at an end of the book, which is not in the PDF | The scan. If it is print or you doubt: `"sN": { "keep": true }` |
| `box overflows the canvas at the … (N in)` | The box is larger than the page; what lies past the edge is cut off | That edge in the PDF. Take junk out of the box, or give the book a larger page |
| `N marks beside the text, not type, run off the page at the left / right (largest W x H in)` | Specks, paper-edge fringe or pieces of a stamp: they no longer move the text, so the page edge cuts them | That place in the scan. Junk: leave it. Print (a lone asterisk, a one-letter note): use the suggested box |
| `N pieces beside the text left out with writing that runs down the side margin (largest W x H in): taken for parts of a turned stamp, but they do not stand at the same place on 3 pages` | Writing whose letters lie on their side was left out as a download stamp, and these pieces went with it | That margin in the scan. A stamp: nothing. A side note or a number: set `contentBox` on the page |
| `N dark mark(s) (largest W x H in) at the place of the light mark left out: they do not count for the layout` | Dark ink crosses the place of a watermark that was erased; it is drawn as far as the page reaches | The foot of the scan. A stain or a stroke of the pen: nothing. Print (a signature, a folio): set `contentBox` to take it in |
| `the text block touches the … edge of the page`, `… stands at the … edge` | The block was pushed in to fit: at the edge, or within 0.05 in of head or foot | First or last line at that edge. Often a box too tall by junk |
| `N marks at a line end fall off the page` | A hyphen or stop that hangs past the box is drawn past the page | The line ends. Widen the margin on that side (`margins`) |
| `small shapes are filled in on this page: about N (...), M for every 1000 pieces of type` (or `on a page with little type, where a stamp or a title may be the cause`) | The eyes of e and a, the insides of figures or an ornament came out black, and the book as a whole was not opened | Body, notes and folio at 300 DPI beside the scan. Many letters filled in: run the book with `--open-counters on`, which redraws the whole book, and compare. Only a stamp, a title in outlined letters or an ornament: leave it, or accept the change of weight |
| `small shapes stayed filled in on this page, although the book was opened: about N (...)` | The book was opened, but on this page far more small shapes than on its other pages were not clearly eyes and were left as blots (the summary line gives the book's total) | The figures, note numbers and small italics of the page at 300 DPI beside the scan. Tell the user which cannot be read. `--open-counters on` opens more (the gaps in and between letters too) but can turn a faint e into c or a 4 into 1: try it on a few pages and compare every figure with the scan before using it for the book |
| `N of M pieces of type came apart when the filled-in shapes were opened` | Letters that touched were parted, or, on a page with very thin strokes, letters may be broken | Three lines of the page at 300 DPI beside the scan. Letters broken: run the book with `--open-counters off` and compare |
| `N words or bars are solid ink (largest W x H in, X in from the left and Y in from the top of the page): they cannot be read here, or not in full` | Small print, mostly side notes, is still a black bar on the page as drawn, or part of a word is; a short thick rule can look the same | The place named, on the scan. Readable there: tell the user which words are lost, and try `--open-counters on` if it was off. A black bar on the scan too: nothing can be done |
| **The box may hold junk, or rightly holds more than others** | | |
| `box N in wide / tall (typical M)`, `text block N in wide (typical M)` | Over 8 % larger than on most pages: a gutter shadow or scan edge, or a table, a caption, a long line | Print: leave it. Junk: `erase` it, or set the box |
| `box N in wide, its text block M in: a piece stands X in beyond the text block at the left / right` | Ink level with the text, farther out than side notes stand | The same |
| `… a mark that recurs on N pages is drawn beside the text (a download stamp?)` | One mark at the same place on several pages | If it is a stamp, `erase` it on each of them |
| `the hand-made box cuts through N pieces of ink at its top / bottom / left / right edge (W x H in, X in from its left edge): the part outside is not drawn; widen the box if it is print` | The edge of your own box runs through a letter, a serif, the tail of a comma, or a shadow | The place named, on the overlay and at 300 DPI. Print: take the suggested entry (your box widened to hold the cut pieces) or set the edge farther out. A shadow: nothing |
| `ink left out of the hand-made box and not drawn: N print-sized pieces above, M left (the largest no taller than a line: W x H in, X in from the left and Y in from the top of the page)` | Pieces of the size of print lie wholly outside your box, counted letter by letter. What you left out on purpose (shadow, leaf edges, desk) is counted too | The piece named first, then every side named, on the overlay: a folio, a header or a side note may be among them. All junk: nothing |
| `an erase rectangle cuts through N pieces of ink (W x H in, X in from the left and Y in from the top of the page): the part inside is erased; move the edge if it is print` | An edge of your `erase` rectangle runs through a letter, a comma, or a shadow: part of that piece is gone | The place named, at 300 DPI. Print: move the edge off it. A shadow or a speck (`it is taller than a line of text` marks the first): nothing |
| `box touches the top edge of the scan` | Scan-edge ink in the box, or print that runs off the scan | The first line and what stands above it |
| `box larger than the book's page (…): the page got a page of its own` | Nothing is cut, but the page is larger than its neighbours | Print: leave it. Junk: take it out |
| **The page may stand in the wrong place** | | |
| `registration: ambiguousTop` | The first line looks like a header but not like this book's headers, so the page was not lined up | Is the real header, with its folio, missing above it? In the test this flag stood on a page that had lost both folio and line end. If all is there and the head is level with its neighbours', leave it (common on a first page, notes or an index, whose head differs) |
| `registration: sinkage` | The text starts much lower than on other pages | Normal on a chapter opening. On any other page the head is missing: compare with the scan |
| `registration: lowConfidence`, `shiftTooLarge` | The first line was measured badly, or lining it up would have moved the page too far; it was left where it was | Page through the neighbours. If the head stands right, nothing (seen on early print without a fault) |
| `header could not be moved into line (clamped)` | The page's edge stopped the move | Is the header whole, and in line with its neighbours'? |
| `registration moved the page N in down / up (more than the snap, M in)` | It was moved farther than heads stray in this book: its first line or the book's line may be wrong | Page through the neighbours. If the head is off: `verticalRegistration: "boxTop"`, or `offset` |
| `marginal print outside the side margin moved the text N in to the left / right` | Side notes, or a mark that looks like type, would have come within 0.05 in of the page's edge | Nothing is lost. A speck: `erase` it. Side notes: leave it |
| `The book's page is now A x B in; without the hand-made boxes (sN, …) it would be C x D in.` | Your boxes changed the page size of the whole book. The line ends the adjustments report and stands first under "Pages to check" (`Pages to check: every page` when no page is listed) | Every page (rule 4). Is the new size what you want? If not, correct the boxes named, or fix the size with `page-size` in `book` |

Below the list `Recurring marks not drawn (taken for stamps): …` can stand: marks at the same place on four or more pages, which no page lists. If one of them is print (a running header on a born-digital PDF), set `contentBox` on those pages.

`Left out: writing or marks that run down the side margin on pages … (a download stamp?)` can stand there too. Look at one of the pages named: a stamp needs nothing; if it is print (a note set sideways, a number beside it), set `contentBox` on those pages. A page where the pieces do not recur at the same place on three pages is also listed under "Pages to check" (loss kind `run`): look at each of those.

`Left out: a light mark that recurs at the foot of N scans (a watermark?). To keep it, give --keep-light-marks.`: a pale mark that a scanning service put on after the scan ("Digitized by Google") was erased from the scans that show it. It is neither drawn nor in the hidden text, and it does not count for the page size. Look at the foot of one of those scans. If the mark is print, run again with `--keep-light-marks` (or `"keep-light-marks": true` in `book`); `contentBox` does not bring it back. A hyphen or a full stop of the print that touches the mark can go with it: when print stands at the foot (a catchword, a signature mark, the last line of a note), compare the foot of a few of those pages with the scan. A page drawn again with `--apply-manifest` of a manifest from version 1.2.0 or older keeps the mark, as the other pages of that book show it.

A line that starts with `Kept:` names a pale mark at the foot that was not erased, and why. A run can print more than one.

- `a light line recurs at the foot of N scans …` or `a light line at the foot of scans …`: the tool could not tell a watermark from a printed line (a copyright line, a "Downloaded from" line), because the pages stand still under it or the run has too few scans. Look at one of the scans. If it is print, there is nothing to do. If it is a mark, copy the `erase` entry that the line names and give one to each scan. With `--page-range`, run the whole book first: it may leave the mark out by itself.
- `the light mark at the foot of scan N. Other ink runs into it there …`: the mark was left on these scans so as not to cut what touches it. Look at them. If it is only a stain, an `erase` rectangle takes both off; if it is print, leave it.
- `a grey mark recurs at one place of N scans …` and `… It was left out of other scans, but on these it stands at another place …`: almost surely a watermark. Look at one scan, then copy the `erase` entry and give one to each scan.

- **The suggested entry is a place to start, not the fix.** `(current box; correct it after looking at the page)` repeats the box as it is. The right correction can as well be to widen it, and a wide box that holds side notes or a table is right as it stands. `(the box widened to take in the ink left out; check it against the page)` takes in every piece left out, junk too: check each edge against the page and set it into white, clear of the print.
- **False alarms are common** (leaf edges, a corner shadow, a hair). They need no entry. Settle each by a look at the scan, not because the last three were false. In a book of photos every page can be listed for rims and desk: that clears no page, and a loss at the paper's edge may not be named at all (rule 3).
- **`skipped:textInDesk`** in the manifest (`sourcePageGeometry[].deskMask.flags`) is no loss: the tool found type in what it had taken for the desk and blanked nothing. Dark desk can be left at the edges of that page.

### "Pages left out"

One line for each page that is not in the PDF: its name, the reason, and how to keep it. Look at the scan of every one of them.

- `Cover sheet added by JSTOR` (or another library): known by its text. `--cover-handling keep` keeps it.
- `cover: a dark sheet, not a paper page (…)`, `cover: a first or last scan of another size, with a dark area (…)`, `cover: the outer half of a first or last scan …`: see whether it is a cover indeed, and whether the user wants it.
- `blank page before the first page with print (…)`, `… after the last page with print (…)`: no line of print was found. If the reason ends with `possibly printed: …`, a word, a folio or a rule may stand on it. If it ends with `that ink was taken for the edges of the leaves under the page: look at the scan …`, 1 % or more of the page is ink. Look for a folio inside the leaf edges. `contentBox` draws it; `keep` alone can leave the page blank.
- `dropped by the adjustments file ("drop": true)`: your own entry.
- To keep one page: `"s16R": { "keep": true }` under `pages` (any entry there that sets something, except `drop`, puts it back as well; a bare `note` does not). To keep them all: `--scope cover-to-cover`.

## 3. Correct with an adjustments file

Write `adjustments.json`, then rerun step 2 with `--apply-manifest adjustments.json`. Repeats are fast where unchanged scans come from the cache; a change in `book` (`page-size`, for one) or of a flag can make the tool do every scan again. Mistakes in the file stop the run before any work starts: those in `scans` and `pages` all at once, those in `book` one at a time.

```json
{
  "version": 1,
  "book":  { "page-size": "octavo", "margins": "0.75in", "no-dewarp": true, "outlier-pages": "1,s45L" },
  "scans": { "s12": { "split": "single" }, "s30": { "splitX": "52%", "disableRectification": true } },
  "pages": { "s45L": { "skew": -0.4, "contentBox": { "nudge": { "top": "-2mm", "bottom": "+0.1in" } } },
             "77":   { "tier": "standaloneFloating", "keep": true },
             "s3":   { "erase": [["1.0in", "2.0in", "2.2in", "2.9in"]], "note": "library stamp under the title" },
             "s88":  { "contentBox": { "rect": ["1.0in", "1.2in", "4.1in", "6.6in"] }, "offset": { "y": "+1mm" } } }
}
```

**Names**: `"45"` = output page 45 of the run you are looking at; `"s12"` = scan 12 of the source PDF (counted from the start of the PDF, even with `--page-range`); `"s12L"`/`"s12R"` = halves of a split scan. **Prefer scan names**: they survive changes in splitting and pruning. On a split scan `"s12"` means both halves, each in its own frame: for a box name the half. More specific names win. Lengths need a unit: `in`, `mm`, `cm`, `pt`, `px` (px of the 600 DPI raster). Keys starting with `_` and `note` are ignored: use them to explain each edit.

- **`book`**: any ordinary option, flag name without `--` (`true` for a flag that takes no value), except input, output, `--apply-manifest` and `--stop-after`. The command line wins.
- **`scans`**: `split` (`single`: one page, not cut; `spread`: two pages; `auto`); `splitX`, where a spread is cut, as `"52%"` of the scan's width or a length from its left edge, after perspective correction (a straight vertical cut); `disableRectification` (no perspective correction); `disableDeskMask` (no desk mask; on a photo what lies outside the paper's outline is still blanked); `disableDescreen` (keep the dithered shading of a 1-bit scan, for a picture).
- **`pages`, what is drawn**:
  - `contentBox.rect` `[left, top, right, bottom]`: the part of the page that is drawn, in place of the detected box.
  - `contentBox.nudge` `{top, left, bottom, right}`: moves only the edges you name, from where they were detected (positive: right or down).
  - `erase` `[[left, top, right, bottom], …]`: the ink inside these rectangles is not print. It is not drawn, does not count for the box or the page size, and OCR does not read it. For stamps, handwriting and blots, where a smaller box would cut text. Everything inside goes, print too: keep every edge 0.05 in or more from the type, and read the rectangle off the overlay at full size (in the retest an edge took half of the comma at a line's end). It acts inside a hand-made box as well, and a page with all its ink erased is laid out blank. On a split scan name the half (`s12L`): under `s12` it is applied to neither half and reported. The report says `erase (N rectangles)`, or `IGNORED … no ink in rectangle 2`; a page with `erase` always has an overlay. A piece of ink that an edge cuts is listed under "Pages to check"; print that lies wholly inside a rectangle is not: nothing warns you of it.
  - `keep`, `drop`: never leave this page out; leave it out.
- **`pages`, the picture**: `skew` (degrees, in place of the angle in the `skew` column); `disableDewarp` (do not flatten the curvature); `binarizeDPI` (`600`|`1200`, section 5); `borderFallback` (the second cleaning of dark borders where the edges are uncertain: `automatic`|`forced`|`disabled`).
- **`pages`, the place**: `offset` `{x, y}` (moves the finished block on its page, after all automatic placement; positive: right or down); `tier` (`fullBody`: a full page of text; `edgeAnchoredPartial`: full width but short, a chapter's beginning or end; `standaloneFloating`: a title page or epigraph, which keeps its place); `outlier` (`true`: laid out as a cover or plate; `false`: held to the book's page); `pageSize` (PDF size of an outlier with a page of its own, in the same proportions).
- **`pages`, the head**: `runningHeader` (`present`: the top line is a running header; `absent`: the page has none; `automatic`); `verticalRegistration` (`anchor`: line the page up although the tool declined; `boxTop`: do not line it up; `automatic`).

**The frame of `contentBox.rect` and `erase`** is the cleaned page, the picture that the overlay shows: one output page after perspective correction, split, deskewing and flattening (camera pages also scaled to the size of the book's type), at 600 px to the inch. The origin is its top left corner, x runs right, y down. Each half of a split scan has its own frame: x of `s12R` starts at the cut, not at the left edge of the scan. So a position measured on the scan or on the PDF page is not a position in this frame. A change of `splitX`, `skew`, `disableDewarp` or `disableRectification` moves the frame, and so does a change of the book's page size (`page-size`) on photographed pages, which are scaled anew: read every box and every `erase` anew from the new overlays before you render.

To read a position:
- **Off the overlay**: pixels divided by 600 are inches. The picture is far larger than your viewer shows, so cut a part out and add its offset: `magick d/page-0009-diag.png -crop 1800x1200+0+3600 +repage part.png`.
- **The box as it is**: the suggested entry of `inspect --pages`, or for output page 9: `jq '.pages[8].layoutPlan.sourceContentBox' d/book-layout-manifest.json` (`x`, `y`, `width`, `height` in px).
- **Off the PDF page**: a point x in from the left edge and y in from the top lies at box left + x − L and box top + y − T, with the margins L and T of the page's line in `inspect --pages`.

**Take the smallest edit that does it.** Junk inside or beside the text: `erase`. An edge that cuts print, or takes in junk: `nudge` that edge. The whole box wrong: `rect`. The cut runs through letters: `splitX`, a percent or two at a time, and look at both halves.

**When the cleaning itself took the print.** If line ends or a corner of the text are missing on the overlay of a photographed page and the box already reaches past them, the paper's outline was drawn through the text: the ink went before the box, and neither a box nor `disableDeskMask` brings it back. Spend no runs on other options. The last resort is to crop a copy of the photos to the open book (never the original; leave a rim of paper round the print), process the copy, and say so in the report. If the desk mask then takes print on the copy, turn it off (`"no-desk-mask": true` in `book`). Every page is then new: look at all of them again.

**What a hand-made box (`rect` or `nudge`) changes besides its edges:**
- Everything inside it is drawn, also ink that the tool had erased there; only your own `erase` takes ink out.
- Its edge cuts whatever it crosses. Set every edge 0.05 in or more outside the outermost ink: the descenders of the last line, the ascenders and accents of the first and the hyphens at line ends are print. In the retest a box set on the last line's baseline cut the foot of a "p".
- The page is centred on the whole box, side notes included, no longer on the text block. Bring the text back into line with `offset` if it stands off its neighbours'.
- The page gets no more messages about ink trimmed or erased, nor about the gutter. It gets two of its own (table of section 2): one when an edge of your box cuts through ink, one when print-sized ink lies wholly outside it. A full stop or an accent left outside is too small for either: nothing warns you of it.
- The book's page is measured from the largest text block. In the test two boxes made the page 0.5 in shorter, and two other pages lost their last four lines.

**After each run with a changed file:**
1. Read the adjustments report. Its first line counts the entries of `scans` and `pages` that were applied and those that were ignored (`Adjustments (adjustments.json): 4 applied, 0 ignored; 2 book options`): compare the first number with the entries you wrote. Each entry is `applied` or `IGNORED` with the reason; a single field that had no effect (`IGNORED  page 2 erase: no ink in rectangle 1`) adds one to the ignored, under the number of the output page. A `book` line lists the file's options and names the flag that won where the command line overrode one. An entry that holds only a note changes nothing and is not listed.
2. If it ends with `The book's page is now …`, every page counts as not looked at. An `erase` can change the book's page as a box can (`without the erasures (…)`).
3. `diff` the tables of `inspect --pages` before and after (section 8). Look again at every page whose line changed and at every page you edited, also when its line is the same; after a `splitX`, at both halves.
4. After the render, check every page (section 6).

`--manifest <path>` reads a file that is already there and applies the edits stored in it, so an entry you have taken out of `adjustments.json` stays in force: never pass it the file of an earlier run. Use `--diagnostics-dir`, or a new path for each run. The manifest that a render writes by default (section 6) is never read back. Manual entries always beat automatic detection. An exact `--outlier-pages` list replaces automatic outlier detection completely.

## 4. The layout rules: where a page stands

**These rules explain why a page stands where it stands. They never explain why print is missing.** A missing line, header or folio is a fault on every page. In the test three full pages that had lost 12 to 17 lines each were passed as "partial pages": whether a page is short in the book, only the scan says.

- Canvas = largest clean text block + 0.25 in top/bottom + 0.5 in left/right; in a book with side notes each side margin is at least the notes' zone + 0.25 in, the same on both sides. A page whose text block has the full width is centred on the text block, and side notes, marginal numbers and stamps hang into the margins (a page with notes on one side is not off centre). A narrower block (title page, contents page) is placed with its whole box; an indented quotation does not narrow a page. A box pushed in to fit keeps 0.05 to 0.1 in from the head and foot (less where your margin there is smaller).
- Pages with a running header near the head hang from the top. Any other page that is not a full page keeps the drop it has on the scan: chapter openings keep their sinkage, title and front-matter pages their height; a block that starts at the head hangs from the top, one that ends at the foot stands on the foot line of the full pages. Change a page's `tier` only when it really is classified wrongly.
- Covers, plates and foldouts are outliers: they get the book's page when their content fits it, otherwise their content plus the margins, never under two thirds of the book's page in either direction. A manual `pageSize` or `offset` gives an outlier a page of the scan's size.
- A blank page that is kept is drawn blank, without the dust on its scan. `--scope cover-to-cover` is the same as `--no-auto-prune --cover-handling keep`; on the command line it wins over the file's `book` section, and a complete manifest given to `--apply-manifest` brings its own scope and cover handling.

## 5. Image quality: smoothing, resolution, dither

The defaults suit most books: contours are smoothed (`--smoothing both`), pages are thresholded and read by OCR at 600 DPI, and the PDF is written at 300 DPI. Smoothing never changes the weight of the strokes. Change a setting only when a look at the pages calls for it:

- **Ragged or broken letters on a few hard pages** (small type, a poor photocopy): set `"binarizeDPI": 1200` on those pages in `pages`. It costs 1 to 2 s more per page. `--binarize-dpi 1200` does it for the whole book.
- **Fine detail lost in the 300 DPI PDF** (small footnotes, music, Greek accents): `--output-dpi 600`. Files grow by half or more.
- **Smoothing has damaged something** (fine engraving, deliberately rough type): `--smoothing morph` or `--smoothing off`; `savgol` alone keeps the stronger of the two steps.
- **Small shapes filled in** (the eyes of e and a, the insides of figures, ornaments; small italic side notes as black bars): a soft scan. The run opens them by itself in a book where many are filled in; the summary and `inspect` have a line "Small openings in the type: ...". `--open-counters on` does it in a book below the limit (30 filled eyes per 1000 letters on the median page), `off` turns it off. By itself the run opens only shapes with ink all round; `on` also opens the gaps in and between letters, and there a faint e can come out as c and a 4 as 1, so use `on` only after comparing with the scan. The summary's "About N of M filled-in shapes stayed filled, on P pages" counts what the run left as blots in an opened book. Whenever a figure, a note number or a folio is a blot on a page (listed or not), render that page with `--open-counters on` and read it beside the scan; if it is right and no other figure on the trial pages reads wrongly, use `on` for the book and say so to the user. What is not clearly an eye stays filled, so an opened book still has blots in its smallest type, and a letter there may be wrong: **check figures and note numbers in small type against the scan, never read them from the output alone**. It breaks no letter, but it makes the strokes thinner over the whole book: after switching it by hand, compare three pages of text at 300 DPI with the scan. An ornament or a folio that is filled in is not always in the measure: when you see one, try `on`. `--apply-manifest` takes the book's decision with it, so pages drawn again match the rest; `--open-counters` on the command line goes before it. A trial with `--page-range` and no manifest judges from its own pages, and the summary says so.
- **Flat grey print** (an ornament, a shaded box) is drawn as a fine screen of dots, and so are covers kept with `--scope cover-to-cover`. The type on both stays solid (faint, smudged letters on a worn black cover may stay in dots). The summary says so: `Printed tints drawn in dots on 2 pages: [4, 9]. --tint off leaves them white.` and `Covers drawn as pictures in dots on 2 pages: [1, 16]. --tint off thresholds them.` If the user wants the tints black, give `--tint solid` (a tint with print on it then stays white); `--tint off` leaves tints white and thresholds covers. A small dark grey shape (a square behind a folio) can come out solid black on some pages and in dots on others, and no line lists it: when you check the pages, compare such ornaments from page to page and tell the user; `--tint solid` draws them all black. The summary then names the pages where a tint was left white: `Printed tints left white (--tint off) on 2 pages: [4, 9]. To draw them, give --tint halftone.` Print on a tint is never taken away: what is black with `--tint off` is black with the others. `Grey areas left white (a tint of several greys, a picture, paper or a shadow, or too dark for the print on them) on 1 page: [1]. The print on them is kept. Compare these pages with the scans.` means that the tool saw a grey area and did not draw it, whatever `--tint` says. Look at those pages beside the scan. A stain or a dark old ornament needs nothing; if a shaded box, a chart or a photograph is missing, tell the user. No option draws it. Three kinds of grey area can stay white without this line: one that touches the edge of the scan, one under 0.25 in, and a box on a page photographed in uneven light.
- **1-bit scans with shaded gutters or edges** are descreened automatically: `inspect --pages` marks their pages `descreened`, and `inspect` without `--pages` counts the scans. If a dithered picture came out washed away, set `"disableDescreen": true` on that scan in `scans` (`--no-descreen` for the whole book).
- **OCR is too slow** on a long book: `--ocr-dpi 300`.

Check the effect by rendering a few pages (`--page-range`) and looking at them at 300 DPI before running the whole book. A partial render is good for this only; it proves nothing about the layout (rule 2).

## 6. Render, then check every page of the PDF

```
scantailor-reborn-cli process book.pdf -o book-clean.pdf --apply-manifest adjustments.json [options]
scantailor-reborn-cli inspect book-clean-manifest.json --pages
```

The render writes its manifest beside the PDF as `<output-stem>-manifest.json` (`--manifest` or `--diagnostics-dir` name another place, `--no-manifest` turns it off). Each render overwrites it and none reads it. Read its "Pages to check" and `diff` its table with that of the last layout run: the final run can list pages that no earlier run did. In the test it named two pages that had just lost four lines each, and nobody read it.

OCR for unchanged pages is reused. Add `--timings` to see where time goes; `-j N` sets parallelism (default 4; memory grows with it). `--no-cache` ignores the cache; `--cache-dir` moves it.

**Turn the PDF and the scans into images:**

```
mkdir -p view
pdftoppm -r 150 -png book-clean.pdf view/out       # view/out-009.png is output page 9 (as many digits as the page count needs)
pdftoppm -r 150 -png book.pdf view/scan            # view/scan-005.png is scan 5
magick view/scan-005.png -gravity West -crop 55%x100%+0+0 +repage view/s5L.png       # left half; East: right half
pdftoppm -r 300 -f 9 -l 9 -x 0 -y 0 -W 1800 -H 1300 -png book-clean.pdf view/top     # upper half of page 9, close
```

The line of a page in `inspect --pages` names its scan: `9 s5L` means that page 9 of the PDF is the left half of scan 5. Where `pdfinfo -f 5 -l 5 book.pdf` gives a scan the size of a poster (photos), use `-scale-to 2200` in place of `-r 150`. An image reader scales large pictures down, often to 1500 to 2000 px on the long side: open the two images one after the other, not joined into one, and cut a page in two for 300 DPI.

**Compare each page with its scan, flagged or not:**
1. **First and last line.** Read the first and the last words of the page and find them on the scan. Does anything stand above or below them there?
2. **Running header and folio**, whole, with the tops of the letters.
3. **Both ends of the lines**, all the way down, at the gutter above all: does every line begin and end with a whole word or a hyphen? A cut of one or two letters shows nowhere else.
4. **What stands apart**: footnotes to their last line, side notes, marginal numbers, captions; on contents and index pages the column of labels and the column of page numbers.
5. **Small marks that stand alone**: full stops and hyphens at line ends, quotation marks, the dots of i, accents. They need 200 to 300 DPI: take a strip of every page at that size, and the whole page where one is missing.
6. **What does not belong**: a black line or wedge from the scan's edge, specks, a stamp. Do not call it "in the source" before you have seen it there as print.

Write down for each page the run, the resolution and the verdict (section 8).

**Mend and check again.** A fault goes back to section 3: entry, layout run, `diff`, render, check. Keep the old PDF aside (`book-clean-NN.pdf`) before you render again. A page whose picture is the same to the pixel in both PDFs keeps its verdict; every other page is looked at again:

```
mkdir -p a b && pdftoppm -r 300 -gray book-clean-03.pdf a/p && pdftoppm -r 300 -gray book-clean.pdf b/p   # not -mono: it dithers at random
for f in a/*; do cmp -s "$f" "b/${f#a/}" || echo "changed: $f"; done      # only if both have the same number of pages
```

**The text layer** comes last and takes two commands: `pdftotext -f 9 -l 9 -layout book-clean.pdf -` for two pages, and a search for the last word of a few lines. The hidden text lies on the printed lines; a page with columns is written one column after the other, with side notes and upright stamps at the end of the page's text. With the default engine, Apple Vision leaves out some printed lines and most lone page numbers; Tesseract reads those places a second time, and what it reads with confidence is added (`--no-ocr-fill` turns that off). What can still be wrong: about one added line in ten is misread, and so can a small figure or old type be, so never take a page number from the hidden text: look at the page; print that neither engine is sure of stays out, without a message (broken old type, a table of symbols, very small type, a script the OCR language does not cover: for Greek, Latin or Fraktur name the language with `--ocr-languages`); if the run says that no Tesseract data loads for a language, install that file, and if it ends with a warning that an OCR engine failed on a page, run it again: that page is read anew; a table can be read column by column; a line that the engine read across a narrow gutter, or together with its side note, stays one line. None of this touches the page images. Say in the report what you found, in two lines; another run is worth it only for the language.

The job is done when every page of the last render has a verdict, not when the list is empty.

## 7. Who does the work: the arbiter and its helpers

The arbiter asks the user, decides every entry of the adjustments file, accepts or refuses what a helper reports, and keeps the state. Looking at pages is the dear part of the work (many images), and it can be handed out. Deciding cannot.

**The arbiter's model** is the session's model. Only the user can change it (`/model` and `/effort` in Claude Code).
- With the top model and room to spend: **Fable 5.2 at high effort**.
- Where Opus is the best model to be had, or the allowance is small (a Pro plan): **Opus 5.6 at medium effort**.

More effort buys little here: what protects a page is a look at it at reading size beside the scan, and a second look after every edit, not longer thought. If you run on less than this (Sonnet, Haiku, a small model of another maker), say so once, in one line, and go on with the economy column.

Take the **full** column if you are Fable 5.2 and the user has not asked you to save; otherwise take **economy**. Name the column in your first report, so that the user can correct it.

| Task | Full | Economy |
|---|---|---|
| Steps 0 and 1; reading the run's summary, "Pages to check" and the adjustments report; every entry of the adjustments file and every option; the handoff; what the user is told | The arbiter | The arbiter |
| Runs of the tool, `inspect`, turning pages into images, comparing two runs (`diff`) | Shell commands, no model | The same |
| Looking at pages: contact sheets, overlays, rendered test pages (steps 2, 3 and 5), and the check of every page of the rendered PDF against its scan (step 6); about 25 pages to a helper | Opus 5.6 · medium | Sonnet 5.6 · medium; the arbiter then opens every page reported wrong or doubtful, and one in five of the others |
| A second opinion: a claim that print is lost, or a page whose edit has failed twice | Opus 5.6 · high | Opus 5.6 · high, one page to a helper |
| Helpers at work at the same time | At most 6 | At most 3 |

- **Name the model and the effort for every helper you start** (in Claude Code: `model` and `effort` of the Agent tool). A helper started without them takes your own model, the dearest choice. If a model is refused, take the next one down and say so in your report.
- **Haiku 5.5, or a model of its size, judges no page and writes no entry.** In this tool's tests such operators changed options they had not understood.
- **A helper only looks.** It does not run `process`, and it does not edit `adjustments.json`. Its brief names the files (sheets, overlays, the rendered PDF, the source PDF, and which scan belongs to which page), the resolution (section 6: the whole page at 150 DPI or more beside its scan, edges and small type at 200 to 300), what to look for (the list of section 6; on an overlay also print outside the green box and junk inside it; a page out of line with its neighbours) and the file to write. It writes a table to `review/NN-<pages>.md` (page, scan, resolution, scan seen or not, `ok` / `wrong` / `doubt`, what, where on the page) and answers in at most 150 words and that path.
- **A second opinion gets the claim and the two images** (the scan and the page), not your conclusion.
- **A short job has no helpers.** Under about 40 pages, or with fewer than 10 pages to look at again after an edit, look yourself: the brief would cost more than the look. Where you cannot start helpers at all, look yourself in batches of 25 pages and save the state after each batch.
- **Keep your own context small.** Read helpers' tables from their files. Do not print `inspect --json` or a manifest into the conversation.
- **Count before you start.** A helper that looks at about 25 pages uses roughly 70 to 200 thousand tokens (measured in this tool's tests: Sonnet towards the low end, Opus towards the high). With the scan beside every page, reckon with the high end. Before the first wave, count the helpers the book needs, and tell the user if the book will take more than one session.

## 8. Save the state: handoff and resume

A long book, a small allowance or a user who stops can end a session at any point, and you cannot see an allowance run out. So the state is kept in files from the first run and is never more than one step behind. A fresh session with no memory of this one must be able to go on from the files alone.

**One work folder for each book**: `<input-stem>-work/` beside the input, unless the user names another place (never a temporary folder). Run the tool from it. It holds:

- `adjustments.json`, with a `note` in every entry that says why;
- `d/`, the diagnostics of the latest layout run;
- `runs/NN-process.txt`, `runs/NN-inspect.txt` and `runs/NN-adjustments.json` for run `NN`: all that `process` printed (`> runs/NN-process.txt 2>&1`; read the whole file, do not filter it), the table of `inspect --pages`, and the adjustments file as that run read it;
- `review/`, the tables of pages looked at, the helpers' and your own; `view/`, page images, which may be deleted at any time;
- `HANDOFF.md` and `RESUME.md`.

`diff runs/03-inspect.txt runs/04-inspect.txt` names the pages that an edit moved. Every page whose line changed is looked at again; a change of the book's page size changes every line, and then every page is looked at again.

**`HANDOFF.md` is the state.** Keep these parts, short:

1. **Book**: absolute paths of the input, the work folder and the output; the number of scans; the installed version of the tool (`brew list --versions scantailor-reborn`; the tool has no version flag).
2. **What the user said**: languages, flatbed or camera, page size, first side, covers and stamps. What you guessed, marked as a guess.
3. **Commands**: the exact layout command and the exact render command, with every option.
4. **Steps**: for each of steps 0 to 6, done, in progress or not started; the number of the latest run.
5. **Pages**, as ranges: looked at and right (in which run), wrong and mended (by which entry), doubtful, not yet looked at. With the resolution, and whether the scan was beside it. A page counts as looked at only for the run in which it was seen, or for a later render in which its picture is the same to the pixel (section 6).
6. **Decisions** and their reasons; edits that were tried and failed, so that nobody tries them again.
7. **Next**: the next step, and the questions that wait for the user.
8. **Models**: the column of section 7 in use; your own model and effort.

**`RESUME.md` is the prompt for the next session.** It stands alone and stays short, because the moving parts are in the handoff:

```
Go on with the clean-up of <absolute path of book.pdf>, using the scantailor-reborn skill.
The work folder is <absolute path>. Read HANDOFF.md there first: it is the state. Then follow section 8 of the
skill ("In a fresh session").
Where things stand: <three to six lines>.
What to do next: <numbered steps, the first one first>.
Constraints: the original PDF is never overwritten. <What the user asked for or forbade, in their words.>
You are the arbiter (<model and effort that section 7 names for this user>, <full|economy> column). At the end,
finished or not, update HANDOFF.md and rewrite this file.
```

**When to write.** Create both files after step 1, before the first run. Update `HANDOFF.md` after every run whose result you keep, after every wave of helpers, after every batch of pages you looked at yourself, and before the render of the whole book (write there that it was started, and when). Rewrite `RESUME.md` when a session ends, and whenever its "what to do next" is no longer true.

**Save at once, before any other work**, when the user says to stop or that the allowance is short; when you can read the allowance and it is past 85 %; when your context has been summarised; or when the next wave of helpers would not fit. After that start no helper. Tell the user what is done, what is left, and the path of `RESUME.md`: a fresh session starts with "Read `<path>/RESUME.md` and go on".

**In a fresh session.** Read `HANDOFF.md`, not the old conversation. Check that the input, the work folder and `adjustments.json` are where it says. Run the layout command of part 3 again as a new run (unchanged scans come from the cache) and `diff` its table with the last one saved. No difference: the list of pages stands. Lines differ (another version of the tool, a changed file): those pages go back to "not yet looked at"; say so. If the handoff says that a render was started, check that the output PDF exists and that the run's saved output ends with its summary; if not, render again. Then go on at "Next".

**At the end.** Not finished: both files are up to date, and the user has the path. Finished (every page of the last render has a verdict): close `HANDOFF.md` with the final commands and the pages that stay doubtful, and replace the text of `RESUME.md` by one line that says the work is finished and where the output is.

## Habits

- Never overwrite the user's original PDF; write to a new path.
- Keep every run's `adjustments.json` (section 8) and tell the user where the work folder is, so the result can be reproduced.
- Report in the user's terms: which pages you changed and why, and which were left out. Say which pages were looked at, at what resolution, and with or without the scan beside them; which pages remain doubtful; and what you guessed. Claim no more than was looked at: "no text is clipped" may be said only of pages compared with their scans.
- Don't invent flags. If you need something the CLI lacks, say so.

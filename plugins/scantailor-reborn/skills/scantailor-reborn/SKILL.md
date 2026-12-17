---
name: scantailor-reborn
description: Turn scanned or photographed books (PDF) into clean, uniform, searchable black-and-white PDFs with the scantailor-reborn-cli tool, and fix pages that automatic layout gets wrong through an adjustments file. Use when the user wants to clean up, deskew, split, re-margin, resize or OCR a scanned book or article PDF, or wants to inspect or correct the layout of such a run, or to go on with a clean-up begun in an earlier session.
---

# ScanTailorReborn (`scantailor-reborn-cli`)

Turns a raw book scan PDF into a 1-bit, searchable PDF with uniform pages (300 DPI by default; pages are thresholded, smoothed and read by OCR at 600 DPI first). You drive it as a loop: plan cheaply, look, correct only what is wrong, then render once.

The session that talks to the user is the **arbiter**: it decides, and it may hand the looking to helpers (section 7). A book can take more than one session, so the state is kept in files from the first run (section 8). Read both sections before the first run.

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

Write the answers into the handoff (section 8), and mark there whatever you had to guess because nobody could be asked.

## 2. Plan the layout only (fast: no PDF, no OCR)

```
scantailor-reborn-cli process book.pdf --stop-after layout --diagnostics-dir d/ [options]
scantailor-reborn-cli inspect d/book-layout-manifest.json --pages
```

The manifest is named `<input-stem>-layout-manifest.json`. `inspect --pages` prints one line per output page (scan, side, tier, page size, text size, margins, skew, confidence, notes). `inspect --json` is the same data for programs. Contact sheets are `d/layout-sheet-NN.png` (red: canonical frame, green: text block, orange: outlier); `d/page-NNNN-diag.png` overlays exist for low-confidence pages and for pages listed in "Pages to check" (`--all-diagnostics`: every page). Look at the images, not only the numbers.

Pages worth checking: those marked `LOW-CONF(term)` (`term` names the weakest of split, skew, detection) or flagged in "Pages to check", pages whose margins differ from their neighbours', and any page marked as an outlier. Side notes, marginal numbers and references, and the label and page-number columns of a contents page are kept when they look like type and stand level with a line, in a column of such marks, or in the book's marginalia zone (`marginaliaModel` in the manifest); on contents pages, indexes and pages with marginal numbers, still check that they lie inside the green box; if one is cut off, widen the page's `contentBox.rect` to take it in.

"Pages left out: N" (end of the run, `inspect`, `inspect --pages`) lists every page not in the PDF, one line each: `sN` (with `L`/`R` for a half), the reason, and how to keep it (`--scope cover-to-cover`, or `"sN": { "keep": true }`). Read it: a cover, a blank end page or a possibly printed page the user may want.

"Pages to check" messages, and what to do:
- `box N in wide/tall` (or `text block N in wide`), `box touches the top edge`: gutter shadow or scan-edge ink may be in the box, or the page holds print wider than the block (a long line, a caption, marginal numbers: the width trim keeps text). Look at the overlay; set `contentBox.rect` if the box holds junk. `box N in wide, its text block M in: a piece stands X in beyond the text block` means a piece of ink level with the text stands farther out than side notes do; `a mark that recurs on N pages is drawn beside the text (a download stamp?)` means the same mark stands at the same place beside the text on several pages. Look at the overlay; if it is not print, erase it with `contentBox.rect`.
- `box larger than the book's page`: the box did not fit, so the page got a larger page of its own; nothing is cut. Check that the box holds only print; set `contentBox.rect` if it takes in junk.
- `marginal print outside the side margin moved the text N in to the left|right`: side notes, marginal numbers or a kept speck would have come within 0.05 in of the page edge, so the page was moved off centre by N in (listed from 0.1 in). Nothing is lost. Usually do nothing; if the print is a stray mark, erase it with `contentBox.rect`, and if the box is wrong, set it by hand (a box set by hand is never shifted).
- `registration: ...`, `header could not be moved into line (clamped)`: the page is not lined up with its neighbours (`sinkage` is normal on a chapter opening). Check the header and first lines. `registration moved the page N in down (more than the snap, M in)`: lining the page up moved it farther than its neighbours' heads stray; its anchor or the book's line may be wrong. Page through the neighbours.
- `the page is drawn blank, but ... ink was found`, `ink left out of the box`, `box was trimmed to the book's text width`, `erased inside the box`, `left out of the box in the gutter strip`, `joined to the crease at the gutter`, `desk mask removed N %`: print may be lost. Look at the overlay. The suggested entry with the widened box takes the left-out ink in; check it before using it. A line `Recurring marks not drawn (taken for stamps)` is not a page: if one of those marks is print (a running header at the same place on every page of a born-digital PDF), set `contentBox` on those pages.
- `no line of print was found on the page, but N glyph-sized pieces stand in a row`, `N marks larger than a speck and not a streak`, `N pairs of figures of type size side by side, as in a page number` `N small pieces shaped like a glyph` or `N horizontal rules`: `possibly printed` (a page drawn as found) and `left out (sN): ... possibly printed` (a blank page left out at an end): a short row of glyphs may be a word, a mark a lone number or a figure in outline, a pair of small figures or a small glyph a page number, a rule a separator or a ruled page. Look at the scan; `"sN": { "keep": true }` puts a left-out page back.
- `box overflows the canvas`, `text block touches the ... edge`, `text block stands at the ... edge`, `mark at a line end falls off the page`: the box or a mark meets the page edge ("stands at": within 0.05 in of the head or foot, where a box pushed in to fit is left). Check the margin; reduce the box or enlarge the page.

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

- Canvas = largest clean text block + 0.25 in top/bottom + 0.5 in left/right; in a book with side notes each side margin is at least the notes' zone + 0.25 in, the same on both sides. A page whose text block has the full width is centered on the text block, and side notes, marginal numbers and stamps hang into the margins (a page with notes on one side is not off centre). A narrower block (title page, contents page) is placed with its whole box; an indented quotation does not narrow a page (the box without marginal print is used when it is within 8 % of the book's text width and its edges are line ends), and a title page of centred lines without marginal print is placed by its whole box. A box pushed in to fit keeps 0.05 in from the head and foot (less where your margin there is smaller).
- Pages with a running header near the head hang from the top. Any other page that is not a full page keeps the drop it has on the scan: chapter openings keep their sinkage, title and front-matter pages their height; a block that starts at the head hangs from the top, one that ends at the foot stands on the foot line of the full pages. A header far below the head is the first line of a sunk page and does not count. A page that looks "wrong" may be following these rules; change its `tier` only when it really is classified wrongly.
- Covers, plates and foldouts get their own page (outliers): the book's page when their content fits it, otherwise their content plus the margins, never under two thirds of the book's page in either direction. A manual `pageSize`, origin or offset keeps the scan-size page. Blank pages are dropped only before the first and after the last page with content; a kept blank page is drawn blank. A low-ink page with a line of glyphs or a picture is never blank, whatever OCR reads; one with only a short row of glyphs or a mark (a lone number, a figure in outline) is possibly printed: drawn as found, or listed if left out. With `--no-ocr` only specks and streaks make a page blank.
- By default the PDF holds the book's pages (`--scope substantive`): from the first front-matter page to the last page with text. JSTOR, Project MUSE, Google Books and Internet Archive cover sheets, covers (a first or last scan that is not a paper page, or is odd-sized with a dark area) and blank pages at the ends are left out and listed under "Pages left out" (`cover`, `coverSheet`, `leadingBlank`, `trailingBlank`). `--scope cover-to-cover` keeps every scan (the same as `--no-auto-prune --cover-handling keep`; a `--scope` on the command line wins over the adjustments file's `book` section, and a complete manifest given to `--apply-manifest` brings its own scope and cover handling); `--cover-handling sheets` drops only the library sheets. A cover that is kept, also by `"keep": true`, is drawn whole (its box is the whole scan) and laid out as an outlier page; of a cover that is half of a spread only that half.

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

## 7. Who does the work: the arbiter and its helpers

The arbiter asks the user, decides every entry of the adjustments file, accepts or refuses what a helper reports, and keeps the state. Looking at pages is the dear part of the work (many images), and it can be handed out. Deciding cannot.

**The arbiter's model** is the session's model. Only the user can change it (`/model` and `/effort` in Claude Code).
- With the top model and room to spend: **Fable 5.2 at high effort**.
- Where Opus is the best model to be had, or the allowance is small (a Pro plan): **Opus 5.5 at medium effort**.

More effort buys little here: what protects a page is a look at it at reading size beside the scan, and a second look after every edit, not longer thought. If you run on less than this (Sonnet, Haiku, a small model of another maker), say so once, in one line, and go on with the economy column.

Take the **full** column if you are Fable 5.2 and the user has not asked you to save; otherwise take **economy**. Name the column in your first report, so that the user can correct it.

| Task | Full | Economy |
|---|---|---|
| Steps 0 and 1; reading the run's summary, "Pages to check" and the adjustments report; every entry of the adjustments file and every option; the handoff; what the user is told | The arbiter | The arbiter |
| Runs of the tool, `inspect`, turning pages into images, comparing two runs (`diff`) | Shell commands, no model | The same |
| Looking at pages: contact sheets, overlays, rendered test pages (steps 2, 3 and 5); about 25 pages to a helper | Opus 5.5 · medium | Sonnet 5.5 · medium; the arbiter then opens every page reported wrong or doubtful, and one in five of the others |
| A second opinion: a claim that print is lost, or a page whose edit has failed twice | Opus 5.5 · high | Opus 5.5 · high, one page to a helper |
| Helpers at work at the same time | At most 6 | At most 3 |

- **Name the model and the effort for every helper you start** (in Claude Code: `model` and `effort` of the Agent tool). A helper started without them takes your own model, the dearest choice. If a model is refused, take the next one down and say so in your report.
- **Haiku 5.5, or a model of its size, judges no page and writes no entry.** In this tool's tests such operators changed options they had not understood.
- **A helper only looks.** It does not run `process`, and it does not edit `adjustments.json`. Its brief names the files (sheets, overlays, the source PDF and the scan numbers), what to look for (print cut at an edge of the box or of the page, print outside the green box, junk inside it, a page out of line with its neighbours) and the file to write. It writes a table to `review/NN-<pages>.md` (page, scan, `ok` / `wrong` / `doubt`, what, where on the page) and answers in at most 150 words and that path.
- **A second opinion gets the claim and the two images** (the scan and the page), not your conclusion.
- **A short job has no helpers.** Under about 40 pages, or with fewer than 10 pages to look at, look yourself: the brief would cost more than the look. Where you cannot start helpers at all, look yourself in batches of 25 pages and save the state after each batch.
- **Keep your own context small.** Read helpers' tables from their files. Do not print `inspect --json` or a manifest into the conversation.
- **Count before you start.** A helper that looks at about 25 pages uses roughly 70 to 200 thousand tokens (measured in this tool's tests: Sonnet towards the low end, Opus towards the high). Before the first wave, count the helpers the book needs, and tell the user if the book will take more than one session.

## 8. Save the state: handoff and resume

A long book, a small allowance or a user who stops can end a session at any point, and you cannot see an allowance run out. So the state is kept in files from the first run and is never more than one step behind. A fresh session with no memory of this one must be able to go on from the files alone.

**One work folder for each book**: `<input-stem>-work/` beside the input, unless the user names another place (never a temporary folder). Run the tool from it. It holds:

- `adjustments.json`, with a `note` in every entry that says why;
- `d/`, the diagnostics of the latest layout run;
- `runs/NN-process.txt`, `runs/NN-inspect.txt` and `runs/NN-adjustments.json` for run `NN`: all that `process` printed (`> runs/NN-process.txt 2>&1`; read the whole file, do not filter it), the table of `inspect --pages`, and the adjustments file as that run read it;
- `review/`, the helpers' tables;
- `HANDOFF.md` and `RESUME.md`.

`diff runs/03-inspect.txt runs/04-inspect.txt` names the pages that an edit moved. Every page whose line changed is looked at again; a change of the book's page size changes every line, and then every page is looked at again.

**`HANDOFF.md` is the state.** Keep these parts, short:

1. **Book**: absolute paths of the input, the work folder and the output; the number of scans; the installed version of the tool (`brew list --versions scantailor-reborn`; the tool has no version flag).
2. **What the user said**: languages, flatbed or camera, page size, first side, covers and stamps. What you guessed, marked as a guess.
3. **Commands**: the exact layout command and the exact render command, with every option.
4. **Steps**: for each of steps 0 to 6, done, in progress or not started; the number of the latest run.
5. **Pages**, as ranges: looked at and right (in which run), wrong and mended (by which entry), doubtful, not yet looked at. A page counts as looked at only for the run in which it was seen.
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

**At the end.** Not finished: both files are up to date, and the user has the path. Finished: close `HANDOFF.md` with the final commands and the pages that stay doubtful, and replace the text of `RESUME.md` by one line that says the work is finished and where the output is.

## Habits

- Never overwrite the user's original PDF; write to a new path.
- Keep every run's `adjustments.json` (section 8) and tell the user where the work folder is, so the result can be reproduced.
- Report in the user's terms: which pages you changed and why, and which pages remain doubtful.
- Don't invent flags. If you need something the CLI lacks, say so.

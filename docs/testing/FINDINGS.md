# Stress test of ScanTailorReborn v1.1.0: findings

**Date:** 2026-12-13. **Build:** v1.1.0, commit `f674894`. **Scope:** the CLI and the agent loop through the
`scantailor-reborn` skill; not the GUI. **Nothing was changed** in the pipeline, the tests or the skill text: this is a
report.

The campaign ran in five sessions on a local library of 26 samples (349 scans, 458 output pages) cut from real books:
`~/Claude/Projects/ScanTailorReborn-samples/`, called `<lib>` below. Run id `v110`; everything cited is under
`<lib>/runs/v110/` unless a path says otherwise. How the work was done is in [HANDOFF.md](HANDOFF.md); this file
holds the results.

## Summary

1. **233 of 458 output pages (51%) lose printed content, in 23 of 26 samples. 78 of those pages carry no warning at
   all** (neither low confidence nor in "Pages to check"). Two printed pages are left out as blank. No loss was found
   in flannery.1993, timmermann.2015 and cajetan-ii-ii-64-7. (HANDOFF.md says 79 silent pages; one page was
   mislabelled, see 1.1.)
2. **Three families of cause.** B, small marks erased or filled in inside the text: 112 pages, 62 silent. A, marginal
   elements left outside the content box: 56 pages, 18 silent. C, gutter, desk mask, page size and camera pages:
   80 pages, 3 silent. (A page can sit in two families, so these add up to more than 233 and 78.)
3. **Most of it happens in one place.** The content-box detector
   (`Sources/ScanTailorCore/Layout/ContentBoxDetector.swift`) sorts the ink of the cleaned page into retained and
   rejected clusters, and the renderer (`Sources/ScanTailorCore/Layout/MarginHarmonizer.swift:645-654`) copies only
   the rectangles of the retained ones. A full stop that stands alone, a folio near the top of the scan, a label
   column behind a gap, the last letters before the fold: each is a rejected cluster. The cleaned page still holds
   the ink, and the manifest records every rejected box.
4. **The flags do not look at any of this.** "Low confidence" is in practice a measure of how sharp the skew peak
   was; "Pages to check" looks at the size of the box and at the registration. A page without a flag loses content in
   36% of cases, a flagged page in 64%, and the messages never say that text is missing. Three checks on values the
   manifest already holds would catch 51 of the 78 silent pages (1.7).
5. **An agent that follows the skill does not find the silent losses:** 0 of 55 in eight runs, and its repairs cost
   new losses on five pages (section 3).
6. **Beside the losses:** the text layer is stretched sideways on 21 of 26 outputs, so copied text loses line ends
   (2.1); junk is kept or drawn in black (2.3); peak memory reaches 15.7 GB (2.7).

**What to fix first**, in the order the results suggest (the decision is yours):

| # | Change | What it would cure | Evidence that it is the stage |
|---|---|---|---|
| 1 | Draw all ink inside the content box, not only the retained cluster rectangles; or stop rejecting clusters under 36 px that lie inside the box on a text line | B1: 73 pages, 53 silent; the marginal items that lie inside the box (SLE.2 p10) | A box entered by hand is drawn whole and the marks come back (1.4, B1) |
| 2 | A warning from the rejected clusters (the three checks of 1.7), and a diagnostic image for every page in "Pages to check" | 51 of 78 silent pages get a flag | Counted on the manifests of this run by the stage agent (`report/stage-D.md`) |
| 3 | The split-edge exclusion strip (4% of the half's width) | C1: 29 pages | The box edge equals the strip edge to the pixel on the loss pages; a hand-set box that reaches the fold brings every line end back (1.4, C1) |
| 4 | The 3.5% edge strip that rejects a header ending exactly on its boundary | A1: 17 pages, 7 silent | flannery.2001 p5: header ends at y = 175, strip edge 175; a nudge of the top edge brings the headers back |
| 5 | The column-gap filter and its rescue rule for number and label columns | A2, A3: 38 pages, 11 silent | long.2015 p4: five of six labels are wider than the rescue's 0.75 in limit |
| 6 | The desk mask's "full" mode on flat scans; the perspective step on a photocopy with a black surround and on a printed cover | C2: 6 pages; C3: pellegrino.1988, 27 pages; C5: pilsner.2006 p1 | `--no-desk-mask` brings the vasquez pages back; `--no-perspective` gives pellegrino.1988 its full pages and the cover its type (1.4, C2, C3, C5) |
| 7 | The skill text, problems 1 to 4 (section 3.2), and the plugin's 1.0.1 copy | The agent loop | Session 4 |
| 8 | The text layer's horizontal fit | 21 of 26 outputs | 2.1 |

## 1. Clipping: printed content lost

### 1.1 The numbers

A loss is printed content of the book that is on the source scan and not on the output page, confirmed by eye on the
output page by the arbiter; every loss found in session 3 was also confirmed by a refuter that got only the claim and
the two images. The list is `confirmed-losses.json` (125 entries); Appendix A prints it by cause. The triage is
`report/TRIAGE.md` (script `<lib>/tools/report-triage.py`), the tables `report/TABLES.md` (`report-tables.py`).

**Correction to HANDOFF.md:** it gives 79 silent pages. Entry 41 (counted from 0) of `confirmed-losses.json` labels belmans.1979 p27
"silent", but that page is in "Pages to check". Counted from the tool's own flags (`review/<book>/flags.json`) the
figure is **78**, and belmans.1979 has 8 silent pages, not 9. The JSON file is left as it is.

| State of the page | Pages | With a confirmed loss | Share |
|---|---|---|---|
| No flag | 215 | 78 | 36% |
| Low confidence only | 165 | 104 | 63% |
| In "Pages to check" | 78 | 51 | 65% |
| Any flag | 243 | 155 | 64% |
| **All pages** | **458** | **233** | **51%** |

Of the 233 pages with a loss, 51 are in "Pages to check" (22%), 104 are low confidence only (45%) and 78 carry no
flag (33%).

| Sample | Output pages | Low confidence | In "Pages to check" | No flag | Pages with a loss | of them silent | Silent loss pages |
|---|---|---|---|---|---|---|---|
| EN | 16 | 2 | 3 | 12 | 2 | 2 | 2, 11 |
| SLE.2 | 15 | 6 | 1 | 9 | 5 | 4 | 1, 6, 10, 11 |
| anscombe.1963 | 16 | 11 | 3 | 5 | 9 | 4 | 3, 4, 6, 7 |
| belmans.1979 | 31 | 4 | 8 | 19 | 16 | 8 | 5, 6, 9, 13, 14, 16, 24, 30 |
| boyle.1978 | 13 | 1 | 2 | 11 | 1 | 1 | 6 |
| cajetan-ii-ii-64-7 | 2 | 2 | 0 | 0 | 0 | 0 | – |
| donagan.1977 | 16 | 5 | 1 | 10 | 2 | 1 | 1 |
| flannery.1993 | 15 | 8 | 1 | 7 | 0 | 0 | – |
| flannery.2001 | 15 | 0 | 3 | 12 | 10 | 8 | 1, 5, 7-10, 13, 15 |
| gury.1866 | 16 | 12 | 6 | 4 | 2 | 0 | – |
| hofstadter.1970 | 16 | 9 | 2 | 7 | 6 | 3 | 6, 14, 15 |
| keenan.1993 | 15 | 15 | 5 | 0 | 7 | 0 | – |
| liguori.1905 | 31 | 21 | 7 | 9 | 18 | 1 | 4 |
| long.2015 | 32 | 7 | 5 | 22 | 20 | 13 | 1, 4, 6, 8-13, 15, 17, 21, 30 |
| lugo.1893 | 8 | 7 | 0 | 1 | 5 | 1 | 8 |
| miranda.2014.01 | 28 | 0 | 1 | 27 | 19 | 18 | 2, 3, 6, 8, 10-12, 14, 16-21, 23, 24, 26, 27 |
| pellegrino.1988 | 30 | 15 | 19 | 3 | 28 | 1 | 4 |
| pilsner.2006 | 16 | 4 | 0 | 12 | 6 | 2 | 4, 6 |
| simpson.1968 | 16 | 16 | 1 | 0 | 16 | 0 | – |
| singer.1994 | 16 | 5 | 1 | 10 | 8 | 5 | 8, 10, 12, 13, 15 |
| timmermann.2015 | 13 | 0 | 1 | 12 | 0 | 0 | – |
| torrell.2015 | 12 | 12 | 4 | 0 | 12 | 0 | – |
| vasquez.1614 | 16 | 16 | 0 | 0 | 10 | 0 | – |
| vasquez.1631 | 16 | 16 | 2 | 0 | 12 | 0 | – |
| vermeersch.1932 | 19 | 13 | 1 | 5 | 18 | 5 | 5, 9, 15, 17, 18 |
| vermeersch.1934 | 19 | 0 | 1 | 18 | 1 | 1 | 11 |
| **All 26** | **458** | **207** | **78** | **215** | **233** | **78** | |

A page can be low confidence and in "Pages to check" at once, so those two columns overlap.

### 1.2 The causes, ranked by silent pages and then by pages

A page is counted once in each cause it has, so the columns add up to more than 233. "Proved" means that the code
path and the run's own data both show it (and, where a switch exists, a run in this session); "likely" that the code
path fits and nothing contradicts it. The stage was found by four code readings (`report/stage-A.md` to
`stage-D.md`); every file and line printed here was opened by the arbiter.

| Rank | Cause | Pages | Silent | Samples | Stage | Certainty |
|---|---|---|---|---|---|---|
| 1 | B1. Small marks erased inside the block | 73 | 53 | 13 | Content box: speck rule, `ContentBoxDetector.swift:487-491`; render of retained rectangles only | Proved |
| 2 | A1. Folio, running header or caption outside the box | 17 | 7 | 6 | Content box: 3.5% edge strip, `ContentBoxDetector.swift:47`, `:346`, `:489` | Proved |
| 3 | A3. Side notes, marginal references, signature marks | 25 | 6 | 4 | Content box: column-gap filter, `ContentBoxDetector.swift:562`; speck rule; gutter strip | Proved |
| 4 | A2. Number or label column, a word of a title, line starts | 13 | 5 | 8 | Content box: column-gap filter `:562` and margin-outlier rule `:458-460`; the rescue rule fails at `:690`, `:696` | Proved |
| 5 | B3. Marks and dots of i erased under dither | 11 | 4 | 1 | Descreening: text mask, `BilevelDescreener.swift:182-189` | Proved |
| 6 | B4. A printed grey ornament lost | 8 | 3 | 1 | Binarization: threshold, `AdaptiveBinarizer.swift:543-556` | Likely |
| 7 | C3. Wrong page size or box for the book; box cut at the canvas edge | 36 | 2 | 3 | Camera classification of a photocopy, `SourcePageGeometry.swift:221-224`; frame `MarginHarmonizer.swift:399-404`; canvas clamp `:737`; the small boxes come out of the perspective step (`--no-perspective` gives the full pages) | Proved for pellegrino.1988; likely for belmans.1979, singer.1994 |
| 8 | B2. Small shapes filled in | 21 | 2 | 3 | Binarization of a soft or low-resolution source (PIPELINE §6); the sub-step is not known | Likely |
| 9 | C1. Straight cut at the gutter of a spread half | 29 | 1 | 4 | Content box: split-edge exclusion strip, `ContentBoxDetector.swift:48`, `:184-187`, `:217-221` | Proved (belmans.1979 p25, p29: another rule, likely) |
| 10 | C4. Camera pages: head, foot or a corner outside the box; rules broken | 27 | 0 | 3 | Content box: strict margins on camera pages, `ContentBoxDetector.swift:514-518` | Likely |
| 11 | C2. The desk mask empties the page | 6 | 0 | 2 | Desk mask: "full" mode, `PaperRegionMasker.swift:246-247` | Proved |
| 12 | C5. Printed cover reduced to fragments | 3 | 0 | 2 | The perspective step (`--no-perspective` keeps the type of the pilsner.2006 cover); the sub-step is not known | Proved by the switch on one of two samples |
| 13 | A4. Lost after the box (miranda.2014.01 p4) | 1 | 0 | 1 | Pass-2 width trim, `ContentBoxDetector.swift:769`; root `:312` | Proved |
| 14 | C6. A printed page pruned as blank | 2 left out | – | 2 | Blank check, `ScanProcessing.swift:441`, `:456`; threshold `BookPipelineCoordinator.swift:580` | Proved |

### 1.3 How the content box loses ink (the mechanism behind A, B1, C1 and C4)

All in `ContentBoxDetector.detect` (PIPELINE §8), on the cleaned 600 DPI page:

1. **Closing.** The page is closed with a brick of 64 × 14 px (`:45`, `:296-298`). Ink less than 64 px (0.107 in) to
   the side of a line and level with it is fused into the line's cluster and is kept with it. Two pieces that sit
   diagonally to each other are never fused.
2. **Edge strips.** 3.5% of the scan on every side (`outerEdgeMarginFraction`, `:47`) and, on a split half, 4% of the
   half's width at the gutter (`splitEdgeExclusionFraction`, `:48`). A cluster in the outer strip that does not reach
   the interior is rejected; the gutter strip is blanked before clustering (`:217-221`).
3. **Specks.** A cluster whose longer side is under 36 px, 0.06 in (`minSpeckSpan`, `:344`), is rejected by the guard
   at `:487-491`, wherever it lies.
4. **Side tests.** A small cluster more than 8% of the page width from the core is rejected (`:428`, `:458-460`). A
   group of columns behind an empty gap is cut off when it holds little of the page's ink (`:562`); the one rescue,
   for a column of page or section numbers, needs at least 3 clusters, each at most 0.75 in wide (`:690`, `:696`).
   There is no such test for rows, which is why material above and below the block survives much farther out than
   material beside it (1.5).
5. **Pass 2.** A page whose box is more than 10% wider than the book's usual width is trimmed to the best window, and
   clusters not wholly inside it are rejected (`MarginHarmonizer.swift:95`, `:360`; `ContentBoxDetector.swift:769`).
6. **Render.** `renderPage` copies the cleaned page only inside the rectangles of retained clusters
   (`MarginHarmonizer.swift:645-654`). Ink of a rejected cluster is not drawn even when it lies inside the final box.
   A box set by hand is one retained rectangle (`BookPipelineCoordinator.swift:1928-1932`), so everything inside it
   is drawn: this is why a hand-set box brings a lost mark back.

The rejected boxes go into the manifest (`layoutPlan.rejectedClusterBoxes`) and onto the diagnostic overlay, and
nowhere else.

### 1.4 Each cause

In every command `<book>.sample.pdf` stands for `<lib>/<book>/00-pdf-orig/<book>.sample.pdf`. The plain command
`scantailor-reborn-cli process <book>.sample.pdf -o out.pdf --manifest manifest.json --no-cache` was run fresh in
this session for ten samples (`report/repro/<name>/`, script `report/repro.sh`); all ten manifests equal the
baseline's of session 2 (`tools/manifest-diff.py`), so the losses reproduce exactly. Figures:
`report/figures/fig-<name>.png` (script `<lib>/tools/report-figures.py`, spec `report/figures.json`).

#### B1. Small marks erased inside the block (73 pages, 53 silent, 13 samples)

- **Lost.** Quotation marks standing between spaces or at line ends (long.2015 on 13 pages, belmans.1979,
  singer.1994, anscombe.1963, flannery.2001, boyle.1978); the full stop after a raised footnote figure at the end of
  a line (miranda.2014.01, a control: 25 of 25 such stops on 19 of 28 pages; the same stop in mid-line is kept);
  commas after footnote figures (liguori.1905); ditto marks and dot leaders of a contents list (belmans.1979 p1);
  elision apostrophes (EN p2, p11); dots of i (liguori.1905 p2: fourteen; singer.1994 p15; gury.1866 p14). Figure B1.
- **Stage.** Steps 1, 3 and 6 of 1.3. On miranda.2014.01 p2 the stop after "principio²⁸" is a cluster of 12 × 11 px;
  it lies 67 px from the last letter on its own rows (more than the 64 px brick) and diagonally below the figure, so
  nothing fuses with it; it is under 36 px and is rejected; the retained rectangle of its line ends 7 px before it.
  All 25 lost stops are rejected clusters of 10-12 px lying 4-10 px past a line end (`report/stage-B.md`).
- **Warned?** No on 53 pages. The rejected cluster is in the manifest; no flag reads it.
- **Reproduce.** `scantailor-reborn-cli process miranda.2014.01.sample.pdf -o out.pdf`, page 2, the end of the line
  "…principio²⁸".
- **Proof.** An adjustments file that sets the box of scan 1, right half, to the box the tool detected itself (`report/repro/autobox-miranda-s1R.json`, run `report/repro/miranda-autobox/`) brings the stop back and changes nothing else in the crop (run and seen, `fig-P-B1.png`). A hand-set box is rendered as one rectangle (`BookPipelineCoordinator.swift:1928-1932`); so the stop is in the cleaned page and inside the box, and it is lost only because the page is rendered from the retained cluster rectangles.
- **Assertion.** Every black pixel of the cleaned page inside the content box is black on the rendered page.
  On miranda.2014.01 p2 there is ink at the stop after "28".

#### A1. Folio, running header or caption outside the box (17 pages, 7 silent, 6 samples)

- **Lost.** flannery.2001: running header and folio on p5, 7, 9 (the rule under them is kept), the whole header
  "288 Appendix D" with its rule on p15, the folio on p8, 10, 14, the caption "DIAGRAM 1" on p11; hofstadter.1970 p15
  folio; pilsner.2006 p15, p16 folios; keenan.1993 and torrell.2015 headers and folios; pellegrino.1988 p30.
  Figure A1.
- **Stage.** Step 2 of 1.3. flannery.2001 p5: the scan is 5013 px tall, the strip is 175 px (0.29 in); header and
  folio end at y = 175 and the test for "reaches the interior" is strict, so both are rejected although they stand
  8 px above the rule. The rule lies in the interior and is kept; the header detector then takes the rule for the
  header, so the registration raises no flag either. A book scanned tight at the head loses its headers.
- **Warned?** No on 7 pages. p14 is listed with "registration: ambiguousTop", p11 with "box 4.62 in wide".
- **Reproduce.** `scantailor-reborn-cli process flannery.2001.sample.pdf -o out.pdf`, pages 5 and 15.
- **Proof.** A nudge of the top edge (scan 5 by 0.2 in, scan 15 by 0.45 in; `report/repro/nudge-flannery2001-top.json`, run `report/repro/flannery2001-nudge-top/`) brings back "Acts Amid Precepts—I" with the folio 7 on p5 and "Appendix D" with its rule on p15 (run and seen, `fig-P-A1.png`). The ink is on the cleaned page; only the box leaves it out.
- **Assertion.** On flannery.2001 scan 5 the clusters of the header and of the folio are among the retained boxes and
  their ink is on the output page.

#### A3. Side notes, marginal references and numbers, signature marks (25 pages, 6 silent, 4 samples)

- **Lost.** SLE.2: seven Bekker references and two line numbers on p6, 10, 11 (silent), a signature mark on p3;
  liguori.1905: side notes on 15 of 31 pages; lugo.1893: marginal paragraph numbers and lines of side summaries on 5
  of 8 pages; belmans.1979 p9 a signature mark. Figure A3. (EN and cajetan-ii-ii-64-7 keep all their marginal
  matter: there it stands close enough to fuse, or forms a column that the rescue rule accepts.)
- **Stage.** Step 4 of 1.3, with steps 1 and 3. SLE.2 p10: the references stand 90 px or more from the text, so they
  are clusters of their own; the gap filter cuts them off; the rescue needs 3 clusters and there are 2 on each side.
  Two of the references lie inside the final box and are still not drawn (step 6). The line number "75" is 34 × 27 px
  and falls to the speck rule.
- **Warned?** No on 6 pages. On liguori.1905 the warning points the wrong way (1.6).
- **Reproduce.** `scantailor-reborn-cli process SLE.2.sample.pdf -o out.pdf`, page 10; or the probes
  `<lib>/_probes/margins-grey`, `margins-bilevel` (1.5).
- **Proof.** Named and not run: `"s10": { "contentBox": { "nudge": { "left": "-0.45in" } } }` on SLE.2.
- **Assertion.** SLE.2 scan 10 keeps "1139 a 15", "1139 a 17", "1139 a 21", "1139 a 22" and "75". On the probe: a
  side note at 0.12 in and seven line numbers at 0.3 in from a 4.0 in block are on the output page, or the page is
  listed in "Pages to check".

#### A2. Number or label column, a word of a title, line starts (13 pages, 5 silent, 8 samples)

- **Lost.** long.2015 p4: the whole label column of the contents page (silent); pilsner.2006 p3 and flannery.2001 p1,
  donagan.1977 p3: contents page numbers; pilsner.2006 p4 "Works", donagan.1977 p1 "The", vermeersch.1932 p1
  "MORALI,": a word of a title; pellegrino.1988: list and note numbers at the left of the block; gury.1866 p9 and
  SLE.2 p1: three lines of the note at the foot. Figure A2.
- **Stage.** Step 4 of 1.3. long.2015 p4: the six labels stand 0.23 in left of the titles; the gap filter cuts them
  off; five of the six are wider than the rescue's 0.75 in limit (`:690`), and the rescue needs three (`:696`).
  pilsner.2006 p4: "Works" stands 71 px from "Thomistic", more than the 64 px brick. pilsner.2006 p3: the numbers
  stand 1725 px from the titles and fall to the margin-outlier rule (`:458-460`). SLE.2 p1 and gury.1866 p9 are the
  pass-2 trim (step 5).
- **Warned?** No on 5 pages.
- **Reproduce.** `scantailor-reborn-cli process long.2015.sample.pdf -o out.pdf`, page 4.
- **Proof.** A nudge of the left edge of scan 2, right half, by 1.15 in (`report/repro/nudge-long-s2R-left.json`, run `report/repro/long-nudge-left/`) brings back the whole label column, CHAPTER 1 to CONCLUSION, with four specks in the head margin (run and seen, `fig-P-A2.png`).
- **Assertion.** On long.2015 scan 2, right half, all six label clusters are retained and "CHAPTER 1" is on the
  output page.

#### B3. Marks and dots of i erased under dither (11 pages, 4 silent; vermeersch.1932)

- **Lost.** The dot of the i at the gutter-side start of lines ("immaturi", "amico"), full stops, apostrophes, an
  accent, guillemets reduced to a dot, 40% of a footnote rule. Figure B3.
- **Stage.** The descreener (PIPELINE §6, 1-bit scans): inside the dither zone ink counts as text only as a component
  of at least 10 px (`BilevelDescreener.swift:182-189`); the dot of an i at 200 DPI has 4-9 px.
- **Warned?** No on p5, 9, 15, 17.
- **Reproduce and proof.** `scantailor-reborn-cli process vermeersch.1932.sample.pdf -o out.pdf`, page 17; with
  `--no-descreen` the dots are there (run and seen: `report/figures/fig-R-B3.png`). That option is no remedy: it
  leaves the dither on the page and changes the page size of the book.
- **Assertion.** On vermeersch.1932 p17 the dot of "immaturi" is present.

#### B4. A printed grey ornament lost (8 pages, 3 silent; long.2015)

- **Lost.** The ornament of three grey squares over chapter and section titles. Figure B4.
- **Stage.** The threshold (`AdaptiveBinarizer.swift:543-556`): the squares are a flat tint of grey 210 on paper 255
  and stay white. With `--binarize sauvola` they are lost as well (run and seen: `fig-R-B4.png`), so no option
  switches it.
- **Reproduce.** `scantailor-reborn-cli process long.2015.sample.pdf -o out.pdf`, page 1.
- **Assertion.** On long.2015 p4 there is ink in the ornament's area above "Contents".

#### C3. Wrong page size or box for the book; box cut at the canvas edge (36 pages, 2 silent, 3 samples)

- **Lost.** pellegrino.1988, 27 of 30 pages: the common page is 5.69 × 5.06 in for a 5.5 × 8.5 in book; 12 pages are
  cut at the foot of the page, 7 full pages keep half, the title and contents pages keep a few lines, p4 (silent)
  loses the header and four page numbers. belmans.1979 p17-29, right-hand pages: the last 0.6-1.3 in with the
  footnotes. singer.1994 p2, p15: jacket flaps. Figure C3.
- **Stage (pellegrino.1988, proved).** The black copier surround makes every scan count as a camera photo
  (`SourcePageGeometry.swift:221-224`). On camera pages the body is only the heaviest fused block, so a page broken
  by a heading keeps one half. Text-block scaling then takes the median of these boxes as the book's block
  (`TextBlockScaleNormalizer.swift:69-74`), the frame takes the most frequent height (`MarginHarmonizer.swift:399-404`),
  and a taller box is placed at the top and cut at the foot (`:737`). Recomputed from the manifest's boxes this gives
  exactly the run's canvas.
- **Stage (belmans.1979, likely).** The box joins the paper-edge line and runs from head to foot; the width trim
  refuses because no window holds 80% of the ink (`ContentBoxDetector.swift:783`); the box is placed at the top and
  the foot falls off the page.
- **Warned?** 34 of the 36 pages carry a flag. 20 are in "Pages to check" with "box N in tall (typical M)", "box N
  in wide" or "box overflows the canvas"; 7 are there with a registration message only (sinkage, ambiguousTop,
  clamped); 7 are low confidence only. Only "overflows the canvas" means that something is cut, and no message names
  text. No message says that the page size of the book is wrong.
- **Reproduce.** `scantailor-reborn-cli process pellegrino.1988.sample.pdf -o out.pdf`, then `pdfinfo out.pdf`
  (409.68 × 364.56 pt) and page 8.
- **Proof.** `--page-size 5.5x8.5in` gives the foot of the pages back and leaves the boxes as they are: p8 still
  lacks its head (run and seen, Figure C3). `--no-perspective` gives pages of 5.69 × 8.50 in, and p8 holds the whole printed page from the folio 12 to the last line (run `report/repro/pellegrino-no-perspective/`, seen, `fig-P-C3.png`). In the default run the boxes of p1, p3 and p4 are 0.5 to 0.8 in tall (`inspect.txt`); without the perspective step they are 7.9 to 9.4 in (p5: 0.21 and 1.28 in). So the small boxes that set the page size come out of the perspective step; which part of it was not traced. "Pages to check" has 19 lines in both runs. For belmans.1979, `--outlier-pages 17,19,21,23,25,27,29` gives the foot of p17 back, at a smaller scale and with the paper-edge line on the page (run `report/repro/belmans-outliers/`, seen, same figure).
- **Assertion.** pellegrino.1988: every page holds all its text lines, and the page is at least as tall as the
  tallest full-text box plus margins.

#### B2. Small shapes filled in (21 pages, 2 silent, 3 samples)

- **Lost.** hofstadter.1970: an ornament becomes a blob (p4, p6), footnote figure 3 reads 8 (p14), folio "xxii"
  (p16); vasquez.1614: folios ("159" reads "152"), a marginal number, words under show-through; vasquez.1631: small
  italic side notes become solid black bars on seven pages. Figure B2.
- **Stage.** Binarization of a soft or low-resolution grey source (hofstadter.1970 about 533 DPI JPEG, vasquez.1614
  about 339 DPI, vasquez.1631 about 222 DPI): counters of 1-3 source pixels close. `--smoothing off` changes nothing
  on hofstadter.1970 p6 and p14 (run and seen: `fig-R-B2.png`), so the contour smoothing is not the cause. Named and
  not run: `--binarize-dpi 1200`.
- **Warned?** hofstadter.1970 p6 and p14 no; the vasquez pages are low confidence like every page of those samples.
- **Reproduce.** `scantailor-reborn-cli process hofstadter.1970.sample.pdf -o out.pdf`, pages 6 and 14.
- **Assertion.** On hofstadter.1970 p14 the footnote figure 3 keeps its two openings.

#### C1. Straight cut at the gutter of a spread half (29 pages, 1 silent, 4 samples)

- **Lost.** The ends of the lines on left pages and the starts on right pages: simpson.1968 on all 16 pages (1-25
  characters a line, guide words), torrell.2015 p1, 3, 5, 7, 11, vermeersch.1932 p4, 8, 12, 14, 16, 18 (1-3 letters,
  hyphens; p18 silent), belmans.1979 p25, p29 (whole words). Figure C1.
- **Stage.** Step 2 of 1.3: the strip of 4% of the half's width at the cut is blanked before clustering, so the box
  ends exactly at the strip, and the render copies nothing beyond it. The strip is a fraction, not a length: 0.25 in
  on the gutter probe, 0.20-0.30 in on vermeersch.1932 and torrell.2015, 0.42-0.49 in on the wide camera halves of
  simpson.1968. The box's gutter edge equals the strip edge to within 1 px on all 16 pages of simpson.1968, on the
  five torrell.2015 pages and the six vermeersch.1932 pages of the loss list (`report/stage-C.md`). The gutter trim
  (`--gutter-trim-width`, 24 px) is minor beside it: with `--gutter-trim-width 0` the box of vermeersch.1932 p18
  grows by 11 px and some shaved letters come back (`fig-R-C1.png`); on torrell.2015 p5 about one character
  (`fig-R-C1t.png`). belmans.1979 p25, p29: the first words of lines are rejected as margin outliers (`:458-460`).
- **Warned?** Not as such. simpson.1968, torrell.2015 and most of vermeersch.1932 are low confidence for their skew;
  p18 is silent.
- **Reproduce.** `scantailor-reborn-cli process vermeersch.1932.sample.pdf -o out.pdf`, page 18 ("propter" reads
  "propte"). For the distance ladder: `<lib>/_probes/gutter-spread`.
- **Proof.** A hand-set box on scan 10, left half, that reaches to the fold (`report/repro/box-vermeersch1932-s10L.json`, run `report/repro/vermeersch1932-box/`) brings back every line end of p18 with its hyphen: "propter", "tam-", "dispu-", "in-", "adiunctis,", "pe-" (run and seen, `fig-P-C1.png`). The ink is on the cleaned page beyond the strip; the detector does not look there.
- **Assertion.** A synthetic spread whose line ends stand 0.1 in from the fold: every glyph within 0.3 in of the fold
  is on the output page, or the page is listed in "Pages to check".

#### C4. Camera pages: head, foot or a corner outside the box; rules broken (27 pages, none silent, 3 samples)

- **Lost.** torrell.2015: the date column, the first or last 6-12 lines of p5-12; keenan.1993 p1: title, author and
  two paragraphs, p6 a blanked corner; simpson.1968: the rules under the guide words and between the columns.
- **Stage (likely).** On camera pages anything outside the heaviest block must be a one-line header or folio close to
  it (`ContentBoxDetector.swift:514-518`); a head or foot paragraph is a block of its own and is rejected. The rules
  are dropped as line art. No switch isolates it.
- **Warned?** Only by the low confidence that every page of these samples carries.
- **Reproduce.** `scantailor-reborn-cli process torrell.2015.sample.pdf -o out.pdf`, page 5 (the first six lines).
- **Assertion.** torrell.2015 p5 holds the first and the last body line of the photographed page.

#### C2. The desk mask empties the page (6 pages, none silent, 2 samples)

- **Lost.** The whole body of vasquez.1631 p2, 5, 6, 16 and most of vasquez.1614 p14, p15. Figure C2.
- **Stage.** `PaperRegionMasker.mask` runs on every scan that was not rectified. On these scans the dense type is
  darker and more textured than the margins, the text block is classed as "not paper", reaches the frame through the
  gutter edge or the Google footer and is flooded as desk; above 25% of desk the mask goes into "full" mode
  (`PaperRegionMasker.swift:246-247`). The manifest shows `mode: full` on exactly the six loss scans.
- **Warned?** Low confidence, like every page of both samples. vasquez.1614 p14, which keeps almost nothing, has the
  same value (0.50) as the good p9.
- **Reproduce and proof.** `scantailor-reborn-cli process vasquez.1631.sample.pdf -o out.pdf`, page 2; with
  `--no-desk-mask` the page is there (run and seen).
- **Assertion.** vasquez.1614 scan 14: the mask is not in "full" mode and the output page holds the whole text block.

#### C5. Printed cover reduced to fragments (3 pages, none silent, 2 samples)

- pilsner.2006 p1 (white type on dark grey), singer.1994 p1 and p16. Likely the camera classification with its paper
  mask and strict margins. With `--no-perspective` the cover of pilsner.2006 keeps all its type, with a halo around the letters: publisher, three title lines, author, series (run `report/repro/pilsner-no-perspective/`, seen, `fig-P-C5.png`); the default run keeps the third title line and fragments. So on this cover the perspective step is the stage. singer.1994 was not run. Reproduce: `scantailor-reborn-cli process pilsner.2006.sample.pdf -o out.pdf`,
  page 1. Whether covers are wanted at all is ruling R6 (section 5).

#### A4. Lost after the box: miranda.2014.01 p4 (1 page, in "Pages to check")

- **Lost.** Folio "37" and the end of the first line. Figure A4.
- **Stage.** The scan has a dark L-shaped rim of the paper corner at the top right. Each glyph is given to the first
  coarse cluster whose bounding box it touches (`ContentBoxDetector.swift:312`), and the rim's bounding box covers the
  folio and the line end. Pass 1 keeps the rim cluster, so the box is 3071 px wide; pass 2 trims it to the book's
  width and rejects every cluster not wholly inside (`:769`), the folio and the line end with it. In a single-scan
  run there is no book width to trim to, which is why the page is whole there.
- **Warned?** "registration: ambiguousTop", which says nothing of lost text. The manifest has
  `wasOutlierTrimmed: true` for the page.
- **Reproduce and proof.** `scantailor-reborn-cli process miranda.2014.01.sample.pdf -o out.pdf`, page 4. With
  `--apply-manifest` and `"s2R": { "contentBox": { "nudge": { "right": "+0.2in" } } }`
  (`report/repro/nudge-miranda-s2R.json`) folio and line end are back, a scan-edge line comes with them, and "Pages
  to check" is empty (run and seen).
- **Assertion.** A glyph that is not connected to the rim does not end up in the rim's cluster; miranda.2014.01 p4
  holds "37".

#### C6. A printed page pruned as blank (2 pages left out)

- **Lost.** SLE.2 scan 16, a two-line printer's colophon; keenan.1993 scan 1, left half, a full-page advertisement
  (not part of the article). Figure C6.
- **Stage.** A page with less than 1% ink (`BookPipelineCoordinator.swift:580`) is blank unless OCR returns a word
  with a letter at confidence 0.60 or more (`ScanProcessing.swift:441`, `:456`). The colophon covers 0.09% of the
  page and Apple OCR returns no such word. So for any page with a few lines of small type the OCR engine decides
  whether it exists.
- **Warned?** Only under "Pages left out" of the manifest.
- **Reproduce and proof.** `scantailor-reborn-cli process SLE.2.sample.pdf -o out.pdf`: 15 pages; with
  `--ocr-engine tesseract`: 16 pages, the colophon kept (run and seen). `--no-auto-prune` gives 16 pages as well, and page 16 carries the colophon (run `report/repro/sle2-no-auto-prune/`; page count and text layer read, the page not opened).
- **Assertion.** SLE.2 scan 16 is kept, or reported as possibly printed, whatever the OCR engine.

### 1.5 The distances at which margin content is dropped (probes)

Synthetic pages with planted marginal items, truth by bitmap (`<lib>/_probes/`, runs in `<lib>/runs/dev-audit/`,
proof of the audit in `runs/dev-audit/PROOF.md`). Grey and 1-bit scans give the same verdict on all 149 items.
Distances are from the edge of the text block.

| Kind | Kept up to | Lost from | Rule of 1.3 that explains it |
|---|---|---|---|
| Side note, outer margin | 0.04 in | 0.08-0.12 in | Not fused beyond the 64 px brick (0.107 in), then cut off by the gap filter |
| Side note, inner margin | 0.06 in | 0.15 in | The same |
| Hanging punctuation | 0.05 in | 0.1 in (on every line) | Not fused; under 36 px: speck rule |
| Marginal line number | 0.2 in | 0.3 in | The pass-2 width trim |
| Overlong line | 0.25 in | 0.45-0.5 in | The pass-2 width trim |
| Signature mark | 0.4 in | 0.6 in | Cut at the foot of the canvas |
| Head folio (no header) | 0.6 in | 0.8 in | The 3.5% edge strip (0.33 in from the top of the paper on the probe) |
| Drop folio (no header) | 0.6 in | 0.85 in damaged, 1.1 in lost | The edge strip; cut at the foot of the canvas |
| Footnote line hanging below the block | 0.3 in | 0.5 in (cut through) | Cut at the foot of the canvas |
| Catchword, footnote after a gap | all kept (to 0.4 and 0.8 in) | – | The header and footer rule accepts rows up to 14% of the page height away |
| Line ends at the fold of a spread | whole at 0.35 in | cut at 0.02-0.2 in (24 of 24 lines) | The 4% split-edge strip: its edge is 0.267 in from the fold on the probe |

- Material at the side is dropped much closer to the block than material above or below it.
- One item among kept neighbours can be dropped (one line number of seven at 0.08 in).
- **55 of the 60 losses on each margins probe, all 123 gutter losses and all 25 edge-shadow losses are silent.**

### 1.6 The flags

**Low confidence** is `min(split, max(0.5, skew), detection)` with a threshold of 0.75
(`BookPipelineCoordinator.swift:2137-2139`, `:594`). The skew term is the ratio of the peak to the median of the
projection energy (`SkewEstimator.swift:177-180`); by the stage agent's count it sets the value on 184 of the 207
low-confidence pages. So "low confidence" says mostly that the skew measurement was not sharp: camera pages, early
print with show-through and two-column pages sit at the floor of 0.50 whatever happened to their content. The
detection term is the share of retained ink, also floored at 0.5 (`ContentBoxDetector.swift:590-596`); ink blanked
in the gutter strip is in neither count. This is why every page of vasquez.1631, vasquez.1614, keenan.1993,
torrell.2015 and simpson.1968 is flagged, and why the worst losses hide in those lists.

**"Pages to check"** is built from the manifest after the run (`Sources/ScanTailorCLI/PageReview.swift:29-96`). It
looks only at the size of the box against the median page, at the top edge of the scan, at overflow to the right and
the bottom, and at registration flags. What its messages mean (none is explained in the skill text):

| Message | Condition | What it means |
|---|---|---|
| `box N in wide (typical M)`, `box N in tall (typical M)` | More than 8% over the median box of the book (`:43-44`, `:58-63`) | The text area is larger than on most pages. A gutter shadow or scan edge may have been taken in, or the page really holds more (side notes, a table) |
| `box touches the top edge of the scan` | Box starts within 0.05 in of the top (`:66-67`) | Scan-edge ink was probably taken in, or the print runs off the scan |
| `box overflows the canvas` | Right or bottom margin negative (`:70-73`); top and left are not tested | **What lies past the right or bottom edge is cut off in the PDF** |
| `(current box; tighten it to the text)` | Printed with any of the four above (`:76-78`) | The current box as an adjustments entry. The right fix can as well be to widen it |
| `registration: ambiguousTop` | The first line stands apart like a header and does not match the book's headers (`VerticalRegistration.swift:279-281`, `RunningHeaderDetector.swift:580-587`) | The page was not lined up with its neighbours. Nothing is known to be lost; on miranda.2014.01 p4 something was |
| `registration: sinkage` | The text starts much lower than on other pages | Normal on a chapter opening; torrell.2015 p8 lost its header and nine lines under this message |
| `header could not be moved into line (clamped)` | The aligned position would run off the page (`:87-88`) | The block was stopped at the page edge and its header is off the book's line |

Without `--all-diagnostics` a diagnostic image is written only for low-confidence pages
(`Sources/ScanTailorCLI/ScanTailorCLI.swift:786`), so a page that is only in "Pages to check" has no image to look
at, although the list says "look at their diagnostic images".

**Why the silent pages are silent.** Neither computation reads the rejected clusters, the ink outside the box or the
pass-2 trim. A raw count of rejected clusters would be useless (it would fire on 278 of 447 pages, by the stage
agent's count); the checks of 1.7 are narrower.

**Messages that point the wrong way.** "Typical" is the median over all ordinary pages, and the test fires only on
larger boxes. liguori.1905: on all six pages listed with "box 5.9 in wide (typical 5.35) … tighten it to the text"
the wide box is the correct one, because it holds the side notes; on p31 following the advice would create a loss.
pellegrino.1988 with `--page-size 5.5x8.5in`: the correct full-height boxes are listed as "box 7.75 in tall (typical
4.56)". long.2015: the same advice pushed an operator to the box that cut a folio (section 3).

**Warnings that carry no information.** vasquez.1614: all 16 pages low confidence, "Pages to check" empty, 10 pages
with losses. "ambiguousTop" also stands on pages with no visible problem (EN p3, 14, 16; gury.1866 p4, 6).

### 1.7 What a guard in the tool would need to catch

All three checks need only fields of the manifest, so they could be new reasons in `reviewFindings`
(`PageReview.swift`), or feed the confidence at `BookPipelineCoordinator.swift:2137`. Conditions and counts are the
stage agent's, computed on the 26 manifests of this run (`report/stage-D.md`, where `c` is the body's core height);
the arbiter did not recount them.

| Guard | Condition | Catches | Fires without a confirmed loss |
|---|---|---|---|
| A. Text left outside the box | A rejected cluster within 0.5 in of the box, 0.8-3.5 c tall and at least 2.5 c wide | 12 of 18 silent pages of family A | 0 of 28 pages of the two clean controls; 8 of the 214 pages without a confirmed loss that have a box (the controls among them) |
| B. Marks erased inside the block | A rejected cluster inside the box, 0.2-1.2 c on both sides, on a traced text line | 36 of the 59 silent pages the stage agent took as family B (this report's triage has 62; the rest are erased before the content box and leave no record) | 0 of 28; 16 of 214 |
| C. Text cut at the gutter or the page edge | At least 3 rejected fragments against a vertical edge of the box, or a block flush with the page edge; and test the top and left margins for overflow as well | 3 of 3 silent pages of family C; 17 of 29 pages of C1 | 1 of 28 (timmermann.2015 p1); 9 of 214 |

Together (the union, counted once a page): 51 of the 78 silent pages, firing on 28 of the 225 pages without a loss (12%). Today's flags fire on 39% of the
pages without a loss (88 of 225) and on none of the 78. What these checks cannot see is ink removed before the
content box: B3 (descreening), B4 and B2 (threshold), C2 (desk mask). For those the pipeline would have to compare
the cleaned page with its input, for example the count of connected components before and after descreening, or the
masked fraction of the desk mask (0.60-0.81 on the six emptied pages).

Three smaller changes follow from 1.6: report the skew, split and detection terms apart and drop the two 0.5 floors;
write a diagnostic image for every page in "Pages to check"; drop "tighten it to the text".

## 2. Other causes, ranked

These are not losses of printed content on the page image. They come from the page reviews of session 3 (149
findings; the 78 of severity 1-2 are sorted in `report/TRIAGE.md`, and each has a refuter's verdict in `review/<book>/refute-*.json` and, with one exception, a crop
`review/<book>/evidence/<id>.png`) and from the runs of
session 2 (`arbiter-notes.md`). Ranked by how much of an output they spoil and on how many samples. In every command
below `<book>.sample.pdf` stands for `<lib>/<book>/00-pdf-orig/<book>.sample.pdf`.

### 2.1 The text layer is stretched sideways (21 of 26 outputs)

- **What.** The lines of the invisible text layer start at the right place and run 8-20% too wide; many reach the
  right edge of the page (flannery.1993: 390 of 550 lines; miranda.2014.01: 739 of 1004). Extracted text loses line
  ends and `pdftotext` splits words into letters; a search finds the word, but the highlight sits to its right. Good
  only where the type is large: anscombe.1963, donagan.1977, gury.1866, vermeersch.1934 (and cajetan).
- **Reproduce.** `scantailor-reborn-cli process flannery.1993.sample.pdf -o out.pdf`, then
  `pdftotext -raw -f 5 -l 5 out.pdf -`: the lines read "In using the phrase "the craniotom y case"..., I w ish to
  cons", "… a w om an is in labor bu", "… the only w". Checked on a fresh run in this session
  (`report/repro/flannery1993-default/`). For all samples: `tools/textlayer-fit.py --run v110`; table
  `textlayer-fit.json`.
- **Stage.** `ApplePDFDocumentWriter.drawInvisibleOCRLayer`
  (`Sources/ScanTailorAppleBackend/ApplePDFDocumentWriter.swift:147`; the horizontal scale is set at lines 207-216
  and the line is drawn by `CTLineDraw` at line 223). Seen in the content stream (`qpdf --qdf`): every glyph advance
  equals that of 12 pt Helvetica whatever the horizontal scale, so a line is as wide as its text in 12 pt Helvetica
  and fits only when the print is about that size. The same with `--portable-backend`. The user's reference PDFs
  (another producer) fit exactly.
- **Warned?** No. The benchmark's text-layer check passes, because it only asks whether a page has text.
- **Assertion.** On a born-digital page (timmermann.2015 or pilsner.2006), for every line of the text layer
  (`pdftotext -bbox-layout`), the right edge lies within 2% of the line width of the right edge of the printed line,
  and no line reaches the page edge.
- **Consequence for this campaign.** Word counts taken from output text layers are rough.

### 2.2 The text layer on columns, small type and other scripts (8 findings in 8 samples)

- **What.** On two-column pages each line of the left column is followed by the line of the right column at the same
  height, so the extracted text alternates between the columns: SLE.2 (F02), vasquez.1614 (F05) and vasquez.1631 on
  every text page, EN p15-16, pellegrino.1988 p28-30, simpson.1968 p16, donagan.1977 p15 (F04). vermeersch.1932 p5-8:
  nearly every line split into single letters, folios mixed into the running heads (F06). simpson.1968 p1 and p9:
  no text-layer words for most of column 1 (F07). pilsner.2006 p11: four lines of a footnote are on the page image
  and not in the text layer (F01). keenan.1993 p12: no word spaces (F08). singer.1994 p15: lines end early (F05).
  The default OCR reads Greek as Latin letters (EN) and vasquez.1614 as English. vasquez.1631 p5 and singer.1994 p1
  have no text layer at all.
- **Reproduce.** `scantailor-reborn-cli process SLE.2.sample.pdf -o out.pdf`, then `pdftotext -raw -f 6 -l 6 out.pdf -`.
  For Greek: `process EN.sample.pdf -o out.pdf` against the same with `--ocr-languages grc+lat`.
- **Stage.** The OCR text layer (PIPELINE §13 as the reviewers cite it); the order in which OCR lines are written
  was not traced in the code. The splitting into letters is the stretch of 2.1 at its worst.
- **Warned?** No.
- **Assertion.** On SLE.2 p6, `pdftotext -raw` gives every line of the left column before the first line of the right
  column.

### 2.3 Junk kept, or drawn in black (27 findings in 13 samples)

- **Kept:** library stamps and handwriting (anscombe.1963 p2, p14; donagan.1977 p2), fragments of a rotated download
  stamp in solid black (boyle.1978 p10; timmermann.2015, where the page then shifts 0.24 in sideways), the Google
  watermark in solid black (lugo.1893 every page; vasquez.1614 on 15 pages), pencil underlining as lines as dark as
  the print (hofstadter.1970 p7, p11), thumb tabs, page-edge arcs and a strip of the facing page (simpson.1968
  p12-16), the stack of page edges as a black bar (long.2015 p23, 29, 31), table streaks (keenan.1993 p15), a page
  made only of fragments of a date-due card (donagan.1977 p16).
- **Show-through, stains and scan edges turned into black marks:** vasquez.1614 (mirrored letters beside the headers
  on 14 pages), vasquez.1631 (edge lines on p1 and p15, rows of specks on p3, swirls through lines 2-13 of p7),
  gury.1866 p13 (black strips at the top and right edge; here the warning names the cause).
- **Drawn in, not in the source:** a dashed slanting line on blank pages (singer.1994 p5, donagan.1977 p14); a
  cluster of texture noise on a plain cloth cover (anscombe.1963 p16). Specks in word spaces that change the
  punctuation (keenan.1993 p1: "our wishes; but").
- **The recurring speck of pellegrino.1988** is removed where it lies in the margin (p9, 11, 15, 17, 21) and kept
  where it touches text (a dot before "easily" on p23, over the C of "Cardozo" on p29).
- **Reproduce.** `scantailor-reborn-cli process lugo.1893.sample.pdf -o out.pdf` (the watermark at the foot of every
  page); `process singer.1994.sample.pdf -o out.pdf`, page 5 (the slanting line on a blank page).
- **Stage.** Border cleaning and the content box (PIPELINE §7, §8) for what is kept; binarization (§6) for grey marks
  that come out solid black; the blank-page check (§10) for pages that hold only junk. Not traced in the code.
- **Warned?** Mixed: most of these pages are low confidence or in "Pages to check" for the size of their box; none
  says what was kept.
- **Assertion.** lugo.1893: no ink below the last text line on any page. singer.1994 p5 and donagan.1977 p14: the
  page has no black pixel.

### 2.4 Placement and page size (20 findings in 13 samples)

- **Pages on a page size of their own:** long.2015 p23, 29, 31; liguori.1905 p1, 9, 13, 29 (the split placed inside
  a blank half; p13 is 9.43 × 9.45 in beside 6.44 × 8.27 in); singer.1994 covers; torrell.2015 p9 (7.42 × 12.10 in
  beside 4.91 × 6.15 in); hofstadter.1970 p3; simpson.1968 p15 (10.18 × 12.83 in beside 6.59 × 9.81 in).
- **Block flush with a page edge:** belmans.1979 right-hand pages 17-29 (text on the left edge, about 1 in of white
  at the right); singer.1994 p15 (flush right, no flag) and p2 (flush left and top); timmermann.2015 p1 (last line
  on the bottom edge, a descender trimmed); flannery.2001 p13 (drop folio on the bottom edge); hofstadter.1970 p16.
- **The running header at a different height from page to page:** vasquez.1614 (0.02 to about 0.55 in below the top
  edge; headers not detected); anscombe.1963 p14 (header touches the top edge; 0.25 in elsewhere); keenan.1993
  p14-15; flannery.2001 p3 and p5 (0.16 in higher than p4).
- **Off centre:** boyle.1978 p9 (left margin 0.92 in, right 0.51 in); SLE.2 p10-11 (the columns left of centre, as
  the marginal references are not in the box); liguori.1905 p20 against p24 (0.54 and 1.06 in from the left edge).
- **Reproduce.** `scantailor-reborn-cli process liguori.1905.sample.pdf -o out.pdf`, then `pdfinfo -f 12 -l 13 out.pdf`
  (two page sizes); `process belmans.1979.sample.pdf -o out.pdf`, page 17.
- **Stage.** The outlier canvas (PIPELINE §12), the canvas and the tiers (§13), the vertical registration (§14).
- **Warned?** Mostly yes, by box size or registration; singer.1994 p15, boyle.1978 p9 and flannery.2001 p3, 5, 13 no.
- **Assertion.** liguori.1905: all pages of the sample have one page size. belmans.1979 p17: the left and right
  margins of the text block differ by less than 0.2 in.

### 2.5 Curl, perspective and skew left in on camera pages (7 findings in 4 samples)

- **What.** keenan.1993 p2-14: lines not level, by about 0.3 in across a line (F01). simpson.1968: the type about 20%
  larger at the foot than at the head of every page (F01); column 1 of the left-hand pages leans by 0.5-1.0 in (F02);
  curl left in on five pages (F03). torrell.2015: lines bend at the left edge (F03), the block slants (F04), the type
  is stretched vertically by 17-23% on p6, 8, 9 (F05). vermeersch.1932: the curl at the gutter is left in on every
  text page (F02). Dewarp is also applied to flat pages, born-digital ones included (pilsner.2006, EN,
  flannery.1993).
- **Reproduce.** `scantailor-reborn-cli process keenan.1993.sample.pdf -o out.pdf`, page 10. Never run simpson.1968
  beside another run (15.7 GB).
- **Stage.** Perspective and dewarp (PIPELINE §5; torrell F04 is put at §2, F05 at §9).
- **Warned?** Only by the low-confidence flag that every page of these samples carries.
- **Assertion.** On keenan.1993 p10 the baselines of the first and the last text line are level within 0.05 in across
  the line.

### 2.6 Stroke weight and filled letters (6 findings in 6 samples)

- **What.** cajetan-ii-ii-64-7: letters much heavier than in the source, counters partly filled, small marginal
  notes clogged ("Vers. 3" reads "Vera. 3"). hofstadter.1970 p16: letters and figures of the index filled into blobs.
  simpson.1968 p5, 6, 8, 10 and vasquez.1614 p10, vasquez.1631 p10: counters filled, show-through fused into the
  letters. gury.1866: the short last line of a paragraph is drawn visibly bolder than its neighbours on seven pages
  (p7 without a flag); the user's reference PDF shows the same, so this is older than v1.1.0.
- **Reproduce.** `scantailor-reborn-cli process cajetan-ii-ii-64-7.sample.pdf -o out.pdf`;
  `process gury.1866.sample.pdf -o out.pdf`, page 5, the line "cendum ob rationem oppositam."
- **Stage.** Binarization (PIPELINE §6). This is the same family as cause B2 of section 1, short of unreadable.
- **Warned?** No.
- **Assertion.** gury.1866 p5: the mean stroke width of the last line of the paragraph is within 10% of that of the
  line above it.

### 2.7 Memory and time

- **Peak memory:** 15.7 GB on simpson.1968 (8 phone photos), 9.5 GB on torrell.2015 (6 phone photos), 7.0-7.4 GB on
  SLE.2, liguori.1905 and pellegrino.1988; 2.4 GB at least (EN, hofstadter.1970). Default four jobs. `run.json` of
  each default run has wall time and peak memory.
- **Time** is not a problem on the samples: 12-68 s for a default run, a warm run a quarter of a cold one. The
  1956 s layout-only run of the whole pellegrino.1988 (session 1) was not reproduced; the 16-scan sample takes 37 s.
- **Manifests are large:** 176 MB for a 302-page book in the user's GUI job.
- **Reproduce.** `/usr/bin/time -l scantailor-reborn-cli process simpson.1968.sample.pdf -o out.pdf --no-cache`
  (alone).

### 2.8 Smaller observations

- **Options that change more than they say.** `--page-range` takes its first scan as a recto and moves boxes by a
  few pixels. `--no-dewarp` changes the registration flags of a flat born-digital book with the boxes unchanged
  (pilsner.2006: "Pages to check" 0 → 6). `--smoothing off` changes the layout of pellegrino.1988 (11 boxes).
  `--split-mode spread` gives the same boxes as the automatic mode and fewer low-confidence flags.
  `--cover-handling strip` removes printed covers (pilsner.2006, singer.1994).
- **Blank pages get invented skews** of 5 to 15 degrees and sometimes a phantom box (seen on the whole books in
  session 1: SLE.2 s140, s360; donagan.1977 s282; singer.1994 s20; flannery.2001 s357).
- **Recto and verso labels** are wrong on pilsner.2006 p2, 5, 6, 14, 16, with no visible effect.
- **`qpdf --check` warns** on 8 of 26 output PDFs ("object has offset 0").
- **The mechanical scores do not see the losses:** lugo.1893 and vermeersch.1932 pass every benchmark check and have
  confirmed losses (`scores.md`).
- **Invariants that hold:** cold, warm, `-j 1` and `-j 4` give equal manifests; the Homebrew build equals the
  repository build on vermeersch.1934; the fresh default runs of this session (`report/repro/`) equal the baseline
  manifests of session 2.
- **Good news:** EN has no finding above severity 3; pellegrino.1988 is split at the fold on every page with no
  surround left; vasquez.1614 keeps every catchword and signature; the anscombe.1963 contents number column, lost in
  an earlier version, stays inside the box.

## 3. The skill text (session 4)

Eight operator runs (Sonnet 5.5 on six samples, Haiku 5.5 on two of them) were given a sample, the path of the
repository's `SKILL.md` (v1.1.0, 101 lines) and one request: make a clean black-and-white PDF and make sure the pages
come out right. Six graders (Opus 5.5) compared each result with the automatic run page by page. Full account:
`agent/SUMMARY.md`; per sample `agent/<book>/grade.md`, `grade.json` and `evidence/`.

### 3.1 What the runs showed

| Run | Changed | Against the automatic run | Runs of the tool (layout / render / inspect) |
|---|---|---|---|
| anscombe.1963 · Sonnet | boxes on s1, s2, s14; back cover dropped | p2, p14 better; p1 slightly worse (specks); all 9 loss pages unchanged | 2 / 1 / 2 |
| long.2015 · Sonnet | boxes on s12L, s15L, s16L; `outlier-pages: none` | p23, p31 better; p29: folio "208" newly lost, one quotation mark repaired; 19 of 20 loss pages unchanged | 4 / 1 / 4 |
| vermeersch.1934 · Sonnet | tier of s10R | p19 better; the p11 loss not repaired | 2 / 1 / 2 |
| vermeersch.1934 · Haiku | `ocr-engine tesseract`, then drop s1L | 19 of 19 pages identical | 1 / 2 / 3 |
| miranda.2014.01 · Sonnet (control) | nothing | 28 of 28 identical; passed the flagged p4 as "clean" at 70 DPI although it lacks its folio | 1 / 1 / 1 |
| miranda.2014.01 · Haiku (control) | nudge of s2R +0.2 in | p4 repaired, with a scan-edge line brought in and the block 0.28 in off | 2 / 20 / 2 |
| torrell.2015 · Sonnet | `splitX` on all six scans, boxes on s1L, s1R, `gutter-trim-width 0` | better p1, 2, 5, 7, 9, 11; **worse p3, p4 (last 4 lines cut), p10 (new gutter cut)** | 5 / 12 / 6 |
| simpson.1968 · Sonnet | `splitX` 55% on s8, box on s8L | p15 better (all its losses repaired); **p16 worse** (10-16 leading characters a line lost) | 4 / 2 / 5 |

- **No operator noticed a loss on an unflagged page: 0 of 55 silent run-pages** (anscombe 4, long 13,
  vermeersch.1934 1 × 2 runs, miranda 18 × 2 runs). No operator opened an unflagged page above 80 DPI.
- **Five of the eight reports say that no text is clipped or that the pages looked fine**, after a look at contact
  sheets of 33 to 64 DPI a page. On every one of those samples text is missing.
- **9 of the 97 run-pages with a confirmed loss had a loss repaired**, all on flagged pages and all by a box or a
  split (torrell p1, 2, 3, 5, 7, 11; simpson p15; miranda p4 by Haiku; long p29).
- **Five pages lost printed content that the automatic run had kept** (long p29; torrell p3, p4, p10; simpson p16), in
  three of the five runs that moved a box or a split. No operator noticed.
- **The adjustments mechanism itself works:** 22 entries in seven files, all applied, none ignored, no syntax error.

### 3.2 Problems in the text, ranked by the runs they misled

Line numbers are those of `.claude/skills/scantailor-reborn/SKILL.md`. "Runs" counts the runs (of eight) in which a
grader tied a wrong step or an omission to the point.

| # | Problem | Lines | Runs | What it led to |
|---|---|---|---|---|
| 1 | **No resolution and no comparison with the source for looking at a page.** "Look at the images, not only the numbers" is all it says; the contact sheets are about 40 DPI a page | 38, 40 | 8 of 8 | Every run judged pages from sheets of 33-64 DPI or single pages of 60-150 DPI, where small marks, a missing folio, four missing lines at a foot and a gutter cut of a few letters cannot be seen |
| 2 | **No step to check the rendered PDF.** Section 6 ends at the command. "High zoom" stands only in the image-quality section, and the render command writes no manifest, so `inspect` cannot be run on the result | 84, 86-94 | 8 of 8 | Final PDFs checked at 40-70 DPI, or two pages of 28. torrell's last run listed p3 and p4 in "Pages to check" (both had just lost four lines): not read |
| 3 | **Nothing sends an agent to an unflagged page of text.** "Pages worth checking" are the flagged ones, pages whose margins differ, outliers, and number columns of contents and index pages | 40 | 6 of the 6 runs on samples with silent losses | 0 of 55 silent run-pages noticed |
| 4 | **No warning that a manual edit acts beyond what it names, and no instruction to look at every page again afterwards.** A `contentBox.rect` drops what lies outside it; a box of another size changes the page size of the whole book; `splitX` takes from the facing half what it gives; a nudge re-centres the page | 61, 62, 69 | 5 of the 5 runs that moved a box or a split | All five pages with newly lost text |
| 5 | **The tool's messages are not explained** ("registration: ambiguousTop", "sinkage", "header could not be moved into line (clamped)", "box N in tall (typical M)", "tighten it to the text") | 38-40 | 5 | The flagged page looked at and left (miranda × 2, where the flag marked a real loss). "Tighten it to the text" pushed long.2015 towards the box that cut the folio. What each message means is in section 1.6 |
| 6 | **No rule for a book in which most pages are low confidence** | 40 | 3 | anscombe: only "Pages to check" opened. torrell, simpson: the flag put down to "camera photos" |
| 7 | **The layout-only loop cannot show what only the render does, and a test render of a few pages (`--page-range`) can differ from the whole book** | 8, 31-38, 84 | 3 | miranda p4 is whole on the layout sheet and in a single-scan render and cut in the whole-book render |
| 8 | **Keys are listed without meaning, and the frame of `contentBox.rect` is not defined** | 61-63 | 4 | `disableDeskMask` tried blind; five trial renders to tune boxes (torrell); a first box that cut a column (simpson) |
| 9 | **"Ask what you cannot see" says nothing for the case that nobody can be asked, nor what the OCR engine also decides** | 23-29, 71 | 8 guessed; harm in 1 | vermeersch Haiku forced `ocr-engine tesseract`; the blank check then kept a blank half (20 pages for 19) |
| 10 | **"A page that looks wrong may be following these rules"** | 70 | 2 | torrell called p10-12 "legitimate partial pages"; each lost 12-17 lines |
| 11 | **"Check that report"** names only the applied/ignored lines | 46 | 1 | simpson filtered the output with `grep` and hid the warning about three pages on their own canvases |
| 12 | **Nothing on covers, library stamps, handwriting, blank pages inside the book** | 23-29, 71 | 2 | anscombe decided alone and unevenly |
| 13 | **Habits not kept** (every run's `adjustments.json`; a report of what stays doubtful) | 99, 100 | 2 and 5 | Files overwritten; reports that claim more than was looked at |

Problems 1 to 4 account for every loss that an operator missed or made. A text that fixed only these four would say:
at what resolution to look and against what (the source); that the rendered PDF is what is checked, page by page at
the edges of the block, and how to get its "Pages to check"; that unflagged pages lose text too; and that after any
change of a box or a split every page is looked at again.

### 3.3 The installed plugin carries the old text

All four installed plugin copies of the skill (`~/.claude/plugins/cache/scantailor-reborn/scantailor-reborn/1.0.1/…`
and under `~/.claude/plugins/marketplaces/scantailor-reborn/`) are the **v1.0.1 text (89 lines)**, identical to one
another; the repository's file has 101 lines. Missing in 1.0.1: section 5 (image quality), the keys `disableDescreen`
and `binarizeDPI`, and the note on 600 DPI in the opening line. A user of the plugin gets the 1.0.1 text with the
1.1.0 tool. Diff: `agent/_checks/skill-repo-vs-plugin-1.0.1.diff`. The operators of session 4 read the repository's
file.

### 3.4 What the runs showed about the tool

- A hand-made box changes the page size of the whole book without a message (long.2015 8.08 → 8.10 in;
  torrell.2015 6.11 → 5.64 in as `agent/SUMMARY.md` gives it (the automatic run's page is 6.15 in tall), which cut four lines off two other pages).
- `--ocr-engine tesseract` changes which blank halves are dropped (vermeersch.1934: 20 pages for 19); see cause C6.
- The adjustments report counts a `drop` twice (anscombe.1963: "5 applied" for 4 entries) and does not list
  book-level options.
- The render command of the skill writes no manifest, so the final run's "Pages to check" exist only in its standard
  output.
- First run of the Homebrew binary: `pass1.blankCheck` 56.9 s against 0.2 s in the baseline (seen once, not examined).

Limits of this test: one run per cell; the operators had nobody to ask; the path of the work directory showed that it
was a test; the graders knew the baseline's losses.

## 4. Coverage, and what was not tested

### 4.1 Stress categories by sample

The categories and samples are those of HANDOFF.md, "Coverage of the stress categories", with three placements added
from what the reviews showed: pellegrino.1988 under facing pages, vermeersch.1932 under curl and warp, simpson.1968
under two columns.

| Category | Samples | What the campaign found there |
|---|---|---|
| Straightforward (controls) | flannery.1993, timmermann.2015, miranda.2014.01, singer.1994 body | No loss in flannery.1993 and timmermann.2015. miranda.2014.01 loses a full stop on 19 of 28 pages (B1) and a folio (A4); singer.1994 loses quotation marks (B1) |
| Facing pages, crease, blank half | vermeersch.1934, vermeersch.1932, belmans.1979, long.2015, liguori.1905, miranda.2014.01, pellegrino.1988, keenan.1993, torrell.2015, simpson.1968 | The split is at the fold on the flat spreads. Gutter cut (C1), box merged with the gutter shadow (C3), a split inside a blank half (liguori p1, 9, 13, 29) |
| Curl and warp | keenan.1993, torrell.2015, simpson.1968, gury.1866, vermeersch.1932 | Curl and perspective left in after dewarp (section 2.5) |
| Dithered 1-bit | vermeersch.1932, vermeersch.1934, belmans.1979 | No dither left in the output; the descreening erases small marks under it (B3). `--no-descreen` is much worse |
| Real content in the margins | SLE.2, EN, liguori.1905, vasquez.1614, vasquez.1631, lugo.1893, cajetan-ii-ii-64-7, flannery.2001, gury.1866, anscombe.1963, pilsner.2006, timmermann.2015 | Family A. Kept in full on EN (every Bekker number, line number and apparatus line on 16 pages) and cajetan (about 40 marginal references) |
| Junk in the margins | anscombe.1963, boyle.1978, timmermann.2015, flannery.1993, lugo.1893, vasquez.1614, long.2015, donagan.1977, singer.1994, hofstadter.1970, torrell.2015, simpson.1968, belmans.1979, vermeersch.1934 | Section 2.3 |
| Specks, dust, stains, blanks | vasquez.1631, vermeersch.1932, vermeersch.1934, SLE.2, flannery.2001, anscombe.1963, singer.1994, donagan.1977 | Stains and show-through become black marks (B2, section 2.3); blank pages get a slanting line |
| Show-through | vasquez.1631, vasquez.1614, cajetan-ii-ii-64-7, torrell.2015 | Kept as black marks; words filled in (B2) |
| Camera photos | simpson.1968, keenan.1993, torrell.2015, hofstadter.1970, cajetan-ii-ii-64-7 | torrell.2015 loses content on 12 of 12 pages, simpson.1968 on 16 of 16, keenan.1993 on 7 of 15 (C1, C4) |
| Two columns, apparatus, early print | SLE.2, EN, cajetan-ii-ii-64-7, lugo.1893, vasquez.1614, vasquez.1631, liguori.1905, simpson.1968 | The text layer reads across the columns (section 2.2) |
| OCR beyond English | EN (Greek), SLE.2, gury.1866, lugo.1893, vasquez (Latin), torrell.2015, belmans.1979 (French), miranda.2014.01 (Spanish), donagan.1977 (a Hebrew line) | Default OCR reads Greek as Latin letters; `--ocr-languages grc+lat` is needed |
| A mark recurring on many pages | pellegrino.1988 (a speck of copier-glass dust on all 115 scans measured); two synthetic smudge probes | The speck is removed in the margin and kept where it touches text (p23, p29). A planted grey blot is removed, the text under it survives, nothing is flagged |

### 4.2 What was tested, by method

| Method | Coverage |
|---|---|
| Default run | All 26 samples, 458 output pages, all exit 0 |
| Variant runs | 73 runs: cold, warm, `-j 1`, `-j 4`, `--page-range`, `--no-descreen`, `--no-dewarp`, `--split-mode`, `--binarize sauvola`, `--smoothing off`, `--output-dpi 600`, OCR engines and languages, `--cover-handling`, `--portable-backend`, `--no-desk-mask`, `--page-size` |
| Clipping audit (four detectors) | All 26 default runs: 11,018 rows. Proved on 268 planted probe items and 24 planted clips (`<lib>/runs/dev-audit/PROOF.md`) |
| Margin audit by eye (source and output pages only) | All 26 samples; every claim sent to a refuter (about 240 claims, none refuted) |
| Page review against the rubric | All 26 samples: 149 findings (2 of severity 1, 76 of severity 2, 71 of severity 3); all 78 of severity 1-2 refuted or confirmed (75 confirmed, 3 "partly") |
| Agent loop | 8 operator runs on 6 samples, 6 graders |
| Reproduction and stage (this session) | 27 fresh runs on 12 samples (`report/repro/`), four code readings (`report/stage-A.md` to `stage-D.md`) |

### 4.3 Not tested, or tested thinly

- **The GUI.** Out of scope by decision.
- **Whole books.** Every sample is at most 16 scans. What the book as a whole decides (the common frame, the page
  size, outliers) can differ from the sample: the whole-book plan of pellegrino.1988 had a canvas of 5.74 × 5.55 in,
  the sample 5.69 × 5.06 in. The 1956 s layout run of that whole book (session 1) was not reproduced and stays
  unexplained; as a sample it takes 37 s.
- **A second operator run per cell** in the agent loop, and operators who can ask the user. The plugin's 1.0.1 text
  was not given to any operator.
- **Tier 3 of the clipping audit** (5,902 rows) was read only as capped subsets of silent rows. Tier 2 was read for
  all samples by the margin auditors.
- **Content removed before the cleaned page exists and unreadable by Tesseract** (desk mask, border cleaning,
  binarization of faint ink) escapes all four detectors of the audit; it was found only by eye. On dewarped camera
  pages the audit's crops are not registered to the source, so those rows were judged from the page images.
- **A large smudge recurring on many pages** was not found in any book; it was tested only as a synthetic probe.
- **`--binarize-dpi 1200`**, `--content-box-size`, `--margins`, `--first-page-side`, `--vertical-anchor`,
  `--dimension-consensus`, `--no-running-headers`, `--no-border-fallback`: no variant run. `--no-perspective` and
  `--outlier-pages` only in the three proof runs of this session. `--output-dpi 600` was checked for layout only. `--portable-backend` on three samples.
- **The Homebrew binary** was compared with the repository build on one sample (equal manifests).
- **The user's own adjustment files** never widen a box, so "every page the user had to widen" could not be tested.
- **Text-layer accuracy** was not scored: the stretched text layer (section 2.1) makes word counts from the output
  unreliable.

## 5. Needs your ruling

32 cases where the finished reference page and the tool's layout rules disagree, or where it is not clear which
behaviour is wanted. They are not counted as defects. Full list with measurements: `review/RULINGS.md`. By theme:

| # | Question | Cases | Samples and pages |
|---|---|---|---|
| R1 | **Page size and margins.** The tool makes the page from the text block plus default margins (0.5 in at the sides, 0.25 in at head and foot). The reference pages keep the same text size on a page of another size, mostly larger with wider margins. Which is wanted? | 11 | EN, anscombe.1963, belmans.1979, flannery.1993, hofstadter.1970, long.2015, lugo.1893, miranda.2014.01, singer.1994 (p4, p6), vasquez.1614, vermeersch.1934 |
| R2 | **Scale.** flannery.2001: the 360 ppi the source PDF declares, or the 300 ppi the reference was made with (text 1.2 times larger)? lugo.1893 and vasquez.1614 raise the same question inside R1 (reference text 12% and 8-9% larger) | 1 | flannery.2001 |
| R3 | **Chapter and article openings.** Should an opening keep its sinkage (the drop below the header line), hang from the top, or sit on the bottom of the frame? The tool hangs it from the top when its block is within 8% of the frame (Tier 1) and sits it on the bottom otherwise (Tier 2); the references mostly keep the sinkage | 10 | EN p2; SLE.2 p1 and p3, 4, 9, 13 (does a signature mark count as the foot?); anscombe.1963 p6; belmans.1979 p3; boyle.1978 p1; liguori.1905 p2; miranda.2014.01 p2, p28; pilsner.2006 p6; vermeersch.1934 p1, 3, 19 |
| R4 | **Front matter and title pages.** Keep their position on the page (as source and reference do), or hang from the top, sit on the bottom, keep the scan's offset? | 2 | long.2015 p1, p3; donagan.1977 p1 (title block 3.00 in from the left, 0.40 in from the right; the reference centres it) |
| R5 | **Blank versos, part titles and half-titles inside the book.** The tool keeps them to preserve recto and verso; the references leave them out | 4 | belmans.1979 p2; long.2015 p5, p27; pellegrino.1988 p2, 5, 6; hofstadter.1970 p1 |
| R6 | **Cloth covers.** Should they be output pages? The user's own adjustments drop both | 1 | anscombe.1963 p1, p16 |
| R7 | **A landscape table.** Its own page fitted to the table (reference: 8.75 × 6.41 in, centred), or the size of the scanned paper with the scan's offset (tool: 11.01 × 8.14 in, 0.54 in right of centre)? | 1 | SLE.2 p2 |
| R8 | **Centring when only the outer side summaries are complete.** Centre the body columns (reference) or the box with the side notes (tool: a 0.35 in jump between facing pages)? | 1 | lugo.1893 |
| R9 | **A low-confidence flag on a page that matches the reference** | 1 | singer.1994 p14 |

Two more decisions that the results ask for, outside the list:

- **Is a small mark a loss worth a warning?** The largest group of silent pages (cause B1) is a full stop, a quotation
  mark or a dot of an i. This report counts each as a loss of printed content, as the campaign's first decision says.
- **Should side notes count as part of the text block** when the page is centred and the "typical" box is computed?
  In liguori.1905 the correct boxes (with the notes) are the minority and the tool advises to tighten them.

## 6. A permanent local corpus

The samples are cut from copyrighted or licensed scans, so they stay outside the repository. What can go into the
repository are the **synthetic probes** (made by `<lib>/tools/make-probes.py`, truth by bitmap in `probe-truth.py`):
they are generated, they take seconds, and they already measure the distances of section 1.5.

**Proposal.** Keep `<lib>` as the corpus, with `runs/v110/confirmed-losses.json` as the list of known failures: a fix
is checked by rerunning the sample and looking at the entries of its cause. Three rings:

| Ring | Samples | Why | Time, peak memory |
|---|---|---|---|
| 1. Probes, in the repository's fast tests | margins-grey, margins-bilevel, gutter-spread, edge-shadow | The ladders of section 1.5 as assertions: an item at distance d from the block is kept. They fail today on 60 + 60 + 123 + 25 items | seconds |
| 2. Core, one command (`tools/run-all.sh`), about 7 minutes | miranda.2014.01 (B1, A4; a control), flannery.2001 (A1, B1 silent), long.2015 (A2, B1, B4), vermeersch.1932 (C1, B3), SLE.2 (A3, C6), liguori.1905 (A3, the advice that points the wrong way), vasquez.1631 (C2, B2), pellegrino.1988 (C3), belmans.1979 (C3 canvas foot, C1, B1), hofstadter.1970 (B2), torrell.2015 (C1 by the split, C4); and as controls that must stay clean flannery.1993, timmermann.2015 (exact text from the source), EN (every marginal number kept), cajetan-ii-ii-64-7 (about 40 marginal references kept) | Every ranked cause has a sample that shows it and a control that must not start to warn | 12-49 s each; up to 9.5 GB (torrell.2015) |
| 3. Extended, before a release | simpson.1968 (run alone: 15.7 GB), keenan.1993, vasquez.1614, pilsner.2006 (exact text), singer.1994, donagan.1977, anscombe.1963 (the user's adjustments exist), gury.1866, lugo.1893, boyle.1978, vermeersch.1934 | The remaining cases and the heaviest sample | 17-68 s each |

For each sample of ring 2 the corpus already holds: the default run with its manifest (`runs/v110/<book>/default/`),
the list of pages and what they lose, the evidence crops (`review/<book>/evidence/`), and, except for SLE.2, EN, cajetan-ii-ii-64-7 and flannery.1993, the
claims with their boxes (`review/<book>/claims-L*.json`), from which `tools/review-crop.py` cuts the same region out of a new run. What is
missing for an automatic check is a script that turns each confirmed loss into a pass or fail on a new output (ink
present in the claim's box, or the word found by OCR there); the clipping audit (`tools/clip-audit.py`) does this
today at the level of "rows in tier 1", which is a finder and needs an eye.

## Appendix A. Every confirmed loss, by cause

The 125 entries are those of `runs/v110/confirmed-losses.json`, numbered by their position in that file, from 0. The flag column gives the state of each page from `review/<sample>/flags.json` (LC: low confidence; PTC: in "Pages to check"); the labels of the JSON file are coarser, and entry 41 labels belmans.1979 p27 "silent" although the page is in "Pages to check". This report counts by page (78 silent pages, not 79). The JSON file was left as it is.

Evidence: for entries found in session 3 the file is a source crop beside an output crop, in `runs/v110/review/<sample>/evidence/<sample>-<id>.png` (the column gives the ids); for entries of session 2 ("s2") the verdict is in `runs/v110/arbiter-leads.md` and the crops are rows of `runs/v110/<sample>/audit/clipping.json` (`audit/crops/`); `tools/side-by-side.py v110 <sample> <scan>` renders the scan beside the page.

### A1. Folio, running header or caption outside the content box

| # | Sample | Pages | Lost | Flag | Evidence |
|---|---|---|---|---|---|
| 2 | pilsner.2006 | 15 | folio 259 | LC | s2 |
| 3 | pilsner.2006 | 16 | folio 273; leading ';' | LC | s2 |
| 5 | flannery.2001 | 15 | running header '288 Appendix D' and its rule | silent | s2 |
| 7 | flannery.2001 | 11 | caption 'DIAGRAM 1' | PTC | s2 |
| 9 | flannery.2001 | 5, 7, 9 | running header and folio; rule kept | silent | s2 |
| 10 | flannery.2001 | 8, 10 | folio at the left of the header line | silent | s2 |
| 28 | pellegrino.1988 | 30 | index header '240 Index' | LC | s2 |
| 63 | hofstadter.1970 | 15 | folio 257 at the right of the header line | silent | s2 |
| 65 | flannery.2001 | 14 | folio '254' at the left of the header line (header 'Appendix D' and rule kept) | PTC | N03 |
| 77 | keenan.1993 | 5, 11 | running header and folio (209, 215) | LC+PTC | N03, N06 |
| 78 | keenan.1993 | 10, 13 | folio (214, 217); header text kept | LC | N05, N07 |
| 97 | torrell.2015 | 4 | running header 'CATALOGUE DES ŒUVRES DE SAINT THOMAS' and folio 435; the i of 'Gentiles' in a heading reads as l | LC | N04, N05 |

### A2. Number or label column, list numbers, a word of a title or line starts outside the box

| # | Sample | Pages | Lost | Flag | Evidence |
|---|---|---|---|---|---|
| 0 | pilsner.2006 | 3 | column of contents page numbers | LC | s2 |
| 1 | pilsner.2006 | 4 | word 'Works' of a heading | silent | s2 |
| 8 | flannery.2001 | 1 | contents page numbers 3, 25, 50 | silent | s2 |
| 12 | vermeersch.1932 | 1 | word 'MORALI,' of the title line | LC | s2 |
| 15 | SLE.2 | 1 | three lines of the note at the foot | silent | s2 |
| 54 | long.2015 | 4 | contents label column: CHAPTER 1-3, CONCLUSION, APPENDIX 1-2 | silent | s2 |
| 56 | donagan.1977 | 1 | word 'The' of the title | silent | s2 |
| 57 | donagan.1977 | 3 | contents page numbers 9 and 26 | LC | s2 |
| 58 | gury.1866 | 9 | first word or letters of about 14 lines | LC | s2 |
| 89 | pellegrino.1988 | 3 | list numbers '13.' and '10.' at the left of the block; descenders of the last line cut at the canvas foot | LC | N01, N02 |
| 91 | pellegrino.1988 | 25-27 | note numbers at the left of the block: '5.' (p25), '15.' and '16.' (p26), '4.' (p27) | PTC (p25); LC+PTC (p26, 27) | N07, N08, N09 |

### A3. Side notes, marginal references and numbers, signature marks outside the box

| # | Sample | Pages | Lost | Flag | Evidence |
|---|---|---|---|---|---|
| 13 | SLE.2 | 3 | signature mark 'Ethica - 32' | LC | s2 |
| 16 | SLE.2 | 6 | Bekker references 1138 b 25, 1138 b 32; line number 80 | silent | s2 |
| 17 | SLE.2 | 10 | Bekker references 1139 a 15, 17, 21, 22; line number 75 | silent | s2 |
| 18 | SLE.2 | 11 | Bekker reference 1139 a 27 | silent | s2 |
| 33 | liguori.1905 | 25 | gutter-side side note | LC | s2 |
| 34 | liguori.1905 | 9 | side note 'Conscientia quid.'; last line of another | LC+PTC | s2 |
| 35 | liguori.1905 | 4 | last line 'tum.' of a side note | silent | s2 |
| 36 | liguori.1905 | 10, 11, 14, 29 | side notes | LC+PTC | s2 |
| 37 | liguori.1905 | 13, 15-17, 19, 22, 23, 26 | side notes (one or two a page) | LC | s2 |
| 40 | belmans.1979 | 9 | signature mark '2'; a comma | silent | s2 |
| 50 | lugo.1893 | 3 | marginal paragraph number 147 | LC | s2 |
| 51 | lugo.1893 | 4, 6 | last line of a side note | LC | s2 |
| 52 | lugo.1893 | 8 | marginal paragraph numbers 161 and 16.. | silent | s2 |
| 92 | lugo.1893 | 1, 4, 6 | parts of marginal paragraph numbers: the '2' of 142 (p1), fragments of 151 and 152 and a full stop after 'q.' (p4), a fragment of 156 (p6); the refuter also saw side-summary fragments 'so' (p4) and 'ven' (p6) gone | LC | N01, N02, N03, N04, N05 |

### A4. Lost after the box: the block is shifted off the page (miranda.2014.01 p4)

| # | Sample | Pages | Lost | Flag | Evidence |
|---|---|---|---|---|---|
| 59 | miranda.2014.01 | 4 | folio 37 and the end of the first line | PTC | s2 |

### B1. Small marks erased inside the block (quotation marks, stops, commas, dashes, dots of i)

| # | Sample | Pages | Lost | Flag | Evidence |
|---|---|---|---|---|---|
| 4 | pilsner.2006 | 6 | footnote number 1 | silent | s2 |
| 6 | flannery.2001 | 13 | opening quotation mark at the left edge of the block | silent | s2 |
| 11 | flannery.2001 | 7, 8, 10 | closing quotation marks at line ends | silent | s2 |
| 38 | liguori.1905 | 21-24 | comma after a footnote reference figure | LC | s2 |
| 41 | belmans.1979 | 5, 14, 27, 30 | single quotation marks inside the text | silent (p5, 14, 30); PTC (p27) | s2 |
| 42 | belmans.1979 | 1 | eight ditto marks in the contents list | PTC | s2 |
| 46 | singer.1994 | 8, 10, 12, 13 | single quotation marks inside the text | silent | s2 |
| 55 | long.2015 | 8-13, 15, 17, 30 | double quotation marks inside the text | silent | s2 |
| 60 | anscombe.1963 | 4, 6, 7 | quotation marks, a comma, a one-letter word inside the text | silent | s2 |
| 61 | boyle.1978 | 6 | opening quotation mark inside the text | silent | s2 |
| 62 | EN | 2, 11 | elision apostrophe of a Greek word | silent | s2 |
| 64 | flannery.2001 | 7 | quotation marks inside a line: closing mark after 'direction', opening mark before 'nail down' | silent | N01, N02 |
| 67 | anscombe.1963 | 3, 4, 7 | the full stop after a closing quotation mark, ending a sentence (p3 "Jews ’.", p4 "practical reasoning ’.", p7 "‘ involuntary ’.") | silent | N01..03 |
| 68 | anscombe.1963 | 8, 9, 11-13 | full stops after closing quotation marks (p8 "say ’.", p9 three), closing quotation marks after an ellipsis (p9, p11 two, p12 two with a comma, p13), two dots of a line-start ellipsis (p11) | LC | N04..14 |
| 71 | long.2015 | 7 | five opening double quotation marks (before 'rational animal', 'rational', 'animal', 'complex.', 'complex') | PTC | A05, A06 |
| 72 | long.2015 | 9 | opening single quotation mark before 'upon' in a footnote (page already listed for double quotation marks) | silent | A07 |
| 73 | long.2015 | 21 | closing double quotation mark after 'defensive homicide,' | silent | B01 |
| 74 | long.2015 | 28 | opening double quotation mark of 'conscience waivers' reduced to a single mark; closing mark after 'health insurance' lost | LC | B04, B05 |
| 75 | long.2015 | 29 | opening double quotation mark before 'non-' at a line end | PTC | B06 |
| 76 | keenan.1993 | 2 | footnote figures 1, 4 and 5 at the start of their footnotes (2, 3, 6 kept) | LC | N01, N02 |
| 80 | gury.1866 | 14 | the dot of the i in 'qui', the last word of a line at the right edge of the block (reads 'quı') | LC+PTC | N01 |
| 81 | miranda.2014.01 | 2, 3, 6, 8, 10-12, 14, 16-21, 23, 24, 26, 27 | the full stop after a footnote figure at the end of a line (24 stops on 18 pages; stops after a figure in mid-line are kept) | silent | A01, A02, A04, A05, A06, A07, A08, A09, A10, A11, A12, B01, B02, B03, B04, B05, B06, B07, B08, B09, B10, B11, B12, B13 |
| 82 | miranda.2014.01 | 4 | the full stop after footnote figure 35 at the end of a line | PTC | A03 |
| 83 | belmans.1979 | 6, 13, 16 | opening single quotation marks standing alone between spaces (p6 two, p13 one, p16 one) and a short spaced dash on p16 | silent | A02, A03, A04, A05 |
| 84 | belmans.1979 | 24 | the short spaced dash between 'K. DEMMER' and 'B. SCHÜLLER' in note 37 | silent | B02 |
| 85 | belmans.1979 | 1 | the dot leaders of the contents list (eight entries), besides the eight ditto marks already known | PTC | A01 |
| 86 | belmans.1979 | 19 | a short spaced dash in body line 13 | PTC | B01 |
| 93 | liguori.1905 | 2 | the dots of fourteen i's in the text (they read as dotless) | PTC | A01, A03 |
| 94 | liguori.1905 | 9 | two full stops after footnote figures; the refuter also notes the side note 'Conscientia quid.' and the last line 'manorum.' of another side note missing (side notes on p9 were already known lost) | LC+PTC | A02 |
| 95 | singer.1994 | 15 | the dots of two i's on the back flap ('in' reads 'ın' twice) | silent | N01 |
| 99 | vermeersch.1934 | 11 | the closing guillemet after 'contrahentium consensum.' | silent | N01 |

### B2. Small shapes filled in (ornaments, folios and figures in small type, side notes, words under show-through)

| # | Sample | Pages | Lost | Flag | Evidence |
|---|---|---|---|---|---|
| 106 | hofstadter.1970 | 6, 14 | p6 the laurel ornament under the chapter title filled into a black blob; p14 the footnote figure 3 filled in so that it reads 8 | silent | N02, N04 |
| 107 | hofstadter.1970 | 4, 9 | p4 the laurel ornament under 'FOREWORD' filled into a black blob; p9 the opening double quotation mark before 'wore' | LC | N01, N03 |
| 108 | hofstadter.1970 | 16 | the index folio 'xxii' filled into a solid mass (reads like 'xxdi') | LC+PTC | N05 |
| 116 | vasquez.1614 | 1, 3, 8, 12 | the folio filled in so that it reads wrongly or not at all ('159' reads '152', '457', '578' and '609' end in a blob); on p8 also the 'II.' of the running header 'Artic. II.' | LC | N01, N02, N04, N05, N10 |
| 117 | vasquez.1614 | 5, 11, 16 | marginal matter filled into a blot: the marginal number '25' (p5), the line 'mantinacer' of an italic side note (p11), the line 'S.Thom.' of a side note (p16) | LC | N03, N09, N12 |
| 118 | vasquez.1614 | 10, 12 | words of the text filled into smudges: 'nu' at a line end, the book number '3' of '3.Ethi.' and the word 'virtus' (p10); 'a-' at a line end (p12) | LC | N06, N07, N08, N11 |
| 119 | vasquez.1631 | 7 | 'restitutio' and 'solius' in the first line of the left column covered by black stain marks | LC | N01 |
| 120 | vasquez.1631 | 8, 10-14 | small italic side notes filled into solid black bars and unreadable ('Caietan.', 'Sotus.', 'Nauarr.', 'Communis sententia.', 'Commune placitum.', 'Gomez.', 'Limitatio.', 'Baldus.', 'Bartol.'), one to three a page | LC | N02, N03, N04, N05, N06, N07, N08, N09, N10, N11 |
| 121 | vasquez.1631 | 15 | the side notes 'Secunda notatio.' (merged into a black edge line) and 'Tertia notatio.' filled in and unreadable | LC+PTC | N12, N13 |

### B3. Marks and dots of i erased under the dither of a photocopy

| # | Sample | Pages | Lost | Flag | Evidence |
|---|---|---|---|---|---|
| 103 | vermeersch.1932 | 5, 15 | small marks at the gutter side of footnotes, under the dither: p5 the full stop after 'P', the apostrophe of 'dell'utero', the grave accent of 'è', an opening guillemet reduced to a dot, a letter filled in; p15 first letters of two footnote lines partly erased | silent | N11, N12, N13, N14, N23, N27 |
| 104 | vermeersch.1932 | 2, 3, 6, 10 | small marks and letters at the gutter side, under the dither: p3 a footnote colon and full stop, 40% of the footnote rule, letters broken ('proponitur', 'trimonii', 'gotiorum' reads 'gctiorum'); p2 'nor-' reads 'ncr-'; p6 a full stop after a guillemet; p10 'L. 5' broken, half a colon, a final m | LC | N01, N02, N03, N04, N05, N06, N07, N15, N18, N19, N20 |
| 105 | vermeersch.1932 | 19 | an opening guillemet reduced to a single dot | PTC | N28 |
| 122 | vermeersch.1932 | 5, 9, 15, 17 | the dot of the i at the gutter-side start of lines, under the dither: p5 'animatum', 'quia', 'tione'; p9 'intentionem', 'impedire'; p15 'indirecte'; p17 'immaturi', 'amico' | silent | F01 |
| 123 | vermeersch.1932 | 7, 13 | the dot of the i at the gutter-side start of lines, under the dither: p7 'distinctionem', 'cisio', 'dium', 'iuxta'; p13 'insufficientiam' | LC | F01 |
| 124 | vermeersch.1932 | 19 | the dot of the i at the gutter-side start of lines, under the dither: 'etiam', 'cite' | PTC | F01 |

### B4. Printed grey ornament lost at binarization

| # | Sample | Pages | Lost | Flag | Evidence |
|---|---|---|---|---|---|
| 53 | long.2015 | 26 | grey ornament under 'CONCLUSION' | PTC | s2 |
| 69 | long.2015 | 1, 4, 6 | printed grey ornament of three squares (p1 between paragraphs, p4 above 'Contents', p6 above 'Acknowledgments') | silent | A01, A03, A04 |
| 70 | long.2015 | 2, 24, 28, 32 | printed grey ornament of three squares: lost under 'CHAPTER THREE' (p24) and 'APPENDIX 2' (p28); reduced to a speck (p2) or dotted outlines (p32) | LC | A02, B02, B03, B07 |

### C1. Straight cut at the gutter of a spread half

| # | Sample | Pages | Lost | Flag | Evidence |
|---|---|---|---|---|---|
| 48 | simpson.1968 | 15 | line ends of the second column, at the page edge | LC+PTC | s2 |
| 49 | simpson.1968 | 16 | first letters of every line of the first column | LC | s2 |
| 87 | belmans.1979 | 25 | whole words at the start of lines on the gutter side ('taire,', 'une', 'reléguer', 'le', 'tatem') and the whole second line of note 38 ('17, 9.'); the rest of each line keeps its place, so the gaps look like indents | PTC | B03, B04, B05, B06, B07, B08 |
| 88 | belmans.1979 | 29 | whole words at the start of lines on the gutter side ('celle du', 'dont elle', 'rence'), the whole short line 'jours (89).' and an opening single quotation mark in note 87 (besides the known 'S.') | PTC | B09, B10, B11, B12, B13 |
| 96 | torrell.2015 | 3, 7 | a straight vertical cut on the gutter side removes 1-6 characters from the end of every full-width line (p3 also the N of the header 'D'AQUIN'; p7 also folio, header and the first six lines) | LC | N01, N02, N03, N06, N07, N08 |
| 100 | vermeersch.1932 | 18 | gutter-side line ends cut along a straight vertical line on about 22 lines (last 1-3 letters, hyphens, final punctuation: 'propter' reads 'propte', 'classico-' reads 'classico') | silent | N25, N26 |
| 101 | vermeersch.1932 | 4, 8, 12 | gutter-side line ends cut along a straight vertical line on about 31 (p4), 22 (p8) and 16 (p12) lines: last 1-3 letters, line-end hyphens and final punctuation | LC | N08, N09, N10, N16, N17, N21 |
| 102 | vermeersch.1932 | 14, 16 | the same gutter cut shaves the last letter or hyphen of a few lines | LC | N22, N24 |
| 109 | torrell.2015 | 1, 5, 11 | line ends cut at the gutter side on p5 and p11 (several characters of every full line), and the right edge of p1 cut ('1256)' reads '125('); in addition to the losses already known on these pages | LC+PTC (p1, 11); LC (p5) | F01 |
| 110 | simpson.1968 | 1, 3, 5, 7, 9, 11, 13 | left-hand pages: a straight vertical cut at the gutter removes the ends of the lines of column 2 (1-12 characters on most lines; on p13 the last third to half of every line) | LC | A01, A06, A10, A14, B01, B09, B16 |
| 111 | simpson.1968 | 2, 4, 6, 8, 10, 12, 14 | right-hand pages: a straight vertical cut at the gutter removes the first 1-10 letters of the lines of column 1 ('Hypermestra' reads 'ermestra'); on p12 every headword of the column and the short lines 'etc.' and 'q.v.'; on p14 also the ends of the last 15 lines at the outer edge | LC | A03, A04, A08, A12, A16, B06, B12, B13, B19, B20 |
| 112 | simpson.1968 | 1-14, 16 | the guide word over the gutter-side column missing or cut ('Hybla', 'O', 'obludo', 'vivo', 'vivus', 'volva' missing; 'impunitus' reads 'in', 'obiectus' reads 'ectus', 'tenerasco' reads 'co', 'tener' reads 'ten') | LC | A01, A04, A06, A08, A10, A12, A14, A16, B02, B03, B07, B10, B14, B17, B21, B25 |
| 113 | simpson.1968 | 15 | the guide word 'voluto' over the gutter-side column missing; in addition to the cut line ends known from session 2 | LC+PTC | B23 |

### C2. Desk mask empties the page

| # | Sample | Pages | Lost | Flag | Evidence |
|---|---|---|---|---|---|
| 19 | vasquez.1631 | 2, 5, 6, 16 | the whole body of the page (desk mask) | LC | s2 |
| 20 | vasquez.1614 | 14, 15 | most or all of the page (desk mask) | LC | s2 |

### C3. Wrong page size or box for the book; box cut at the canvas edge

| # | Sample | Pages | Lost | Flag | Evidence |
|---|---|---|---|---|---|
| 21 | pellegrino.1988 | 8-12, 15, 19, 23-25, 28, 29 | lower 0.8-3.2 in of the text cut at the canvas foot | PTC (p8-12, 15, 19, 23-25); LC+PTC (p28, 29) | s2 |
| 22 | pellegrino.1988 | 7, 13, 17, 18, 22, 26, 27 | half of the page outside a 4.56 in tall box | PTC (p7, 17); LC+PTC (p13, 18, 22, 26, 27) | s2 |
| 23 | pellegrino.1988 | 1 | title, subtitle, second author, imprint | LC | s2 |
| 24 | pellegrino.1988 | 3 | contents heading and entries 1-10 | LC | s2 |
| 25 | pellegrino.1988 | 4 | contents: header, '14.', page numbers 190, 203, 'Notes 207', 'Index 231' | silent | s2 |
| 26 | pellegrino.1988 | 5 | chapter number and half of the chapter title | LC | s2 |
| 27 | pellegrino.1988 | 14, 16, 20, 21 | most of a full text page | LC | s2 |
| 39 | belmans.1979 | 17, 19, 21, 23, 25, 27, 29 | last 0.6-1.3 in of the page (footnote lines) cut at the canvas foot | PTC | s2 |
| 43 | belmans.1979 | 29 | 'S.' at the start of a line, at the canvas edge | PTC | s2 |
| 44 | singer.1994 | 15 | bullet; 'PRINTED IN THE U.S.A.'; a line cut through at the foot | silent | s2 |
| 45 | singer.1994 | 2 | ISBN and price at the top; last 4 lines at the foot | PTC | s2 |
| 90 | pellegrino.1988 | 8, 12, 19, 25 | the top of the page: running head and the lines under it (p8 header + paragraph + heading; p12 same kind; p19 header; p25 header + notes 38-41) | PTC | N03, N04, N05, N06 |

### C4. Camera pages: head, foot or part of the page outside the box; rules broken

| # | Sample | Pages | Lost | Flag | Evidence |
|---|---|---|---|---|---|
| 29 | keenan.1993 | 1 | title, author and the first two paragraphs | LC | s2 |
| 31 | torrell.2015 | 1, 2 | date column at the left; folio and header | LC+PTC (p1); LC (p2) | s2 |
| 32 | torrell.2015 | 5, 6, 9-12 | first or last 6-12 lines of the page | LC (p5, 6, 9, 12); LC+PTC (p10, 11) | s2 |
| 79 | keenan.1993 | 6 | top right of the page blanked: '1993' of the header and the gutter-side ends of 9 of the first 10 lines, cut at one vertical edge | LC | N04 |
| 98 | torrell.2015 | 8 | running header, folio 439 and the first nine lines of the page | LC+PTC | N09 |
| 114 | simpson.1968 | 1-14, 16 | the rule under the guide words missing or reduced to a stub, and the rule between the two columns missing or broken into pieces (p6: the column rule survives beside the first 8 and the last 5 lines) | LC | A02, A05, A07, A09, A11, A13, A15, A17, B04, B05, B08, B11, B15, B18, B22, B26 |
| 115 | simpson.1968 | 15 | the rule between the two columns missing; the rule under the guide words reduced to stubs | LC+PTC | B24 |

### C5. Printed cover reduced to fragments

| # | Sample | Pages | Lost | Flag | Evidence |
|---|---|---|---|---|---|
| 47 | singer.1994 | 1, 16 | front and back cover reduced to fragments | LC | s2 |
| 66 | pilsner.2006 | 1 | printed cover (white type on dark grey): 'OXFORD' box, title lines 'THE SPECIFICATION / OF HUMAN ACTIONS', author, series line lost; 'IN ST THOMAS AQUINAS' kept as white letters in a ragged black band | LC | N01, N02, N03, N04 |

### C6. Printed page pruned as blank

| # | Sample | Pages | Lost | Flag | Evidence |
|---|---|---|---|---|---|
| 14 | SLE.2 | left out | scan 16: two-line printer's colophon, pruned as blank | left-out | s2 |
| 30 | keenan.1993 | left out | scan 1 left half: full-page advertisement pruned as blank | left-out | s2 |

## Appendix B. Files and tools

All paths are under `~/Claude/Projects/ScanTailorReborn-samples/` (`<lib>`), run id `v110`.

| What | Where |
|---|---|
| The 125 confirmed losses | `runs/v110/confirmed-losses.json` |
| Triage: every entry and every finding of severity 1-2 with its cause | `runs/v110/report/TRIAGE.md`, `triage.json` (from `tools/report-triage.py v110`) |
| Flat tables (per sample, flags as a detector, Appendix A) | `runs/v110/report/TABLES.md` (from `tools/report-tables.py v110`) |
| Figures of this report | `runs/v110/report/figures/fig-<name>.png`, spec `report/figures.json` (from `tools/report-figures.py v110 [names]`): A1 to C6 the causes, R-… the variant runs, P-… the proof runs |
| Code readings by cause family | `runs/v110/report/stage-A.md` to `stage-D.md`, brief `STAGE-BRIEF.md` |
| Reproduction and proof runs | `runs/v110/report/repro/<name>/` (`command.txt`, `out.pdf`, `manifest.json`, `inspect.txt`, `stdout.log`), script `report/repro.sh`, log `repro/repro.log`, adjustments files beside them |
| Page review of session 3 | `runs/v110/review/<sample>/` (`findings.json`, `flags.json`, `claims-*.json`, `evidence/`), rulings `review/RULINGS.md` |
| Operator runs of session 4 | `runs/v110/agent/SUMMARY.md`, `agent/<sample>/` |
| Probes | `<lib>/_probes/` (`README.md` there), runs in `<lib>/runs/dev-audit/` |
| Budget ledger of this session | `runs/v110/report/STATUS.md` |
| Plan and state of the campaign | `docs/testing/HANDOFF.md` |


# Remediation of the v1.1.0 findings: handoff

**Last updated:** 2026-12-14, end of session 0 (setup). **Next:** session 1, the harness and fix 1.
[RESUME.md](RESUME.md) holds the prompt for it.
**Branch:** `fix/v110-findings`, cut from `main` at `f674894` (v1.1.0). Nothing is pushed.
**The report being remedied:** [../testing/FINDINGS.md](../testing/FINDINGS.md), frozen. The campaign's own handoff
and resume prompt are in git at commit `027c776` (`docs/testing/HANDOFF.md`, `docs/testing/RESUME.md`); this file
replaces them. There is one handoff and one resume prompt, here.

**At the end of every session, this file and RESUME.md are updated in place**, whether the session finished its
work or stopped on the budget.

## What this is

The stress test found that 233 of 458 output pages lose printed content, 78 of them without a warning. Most of it
comes from one mechanism: the content-box detector rejects small or marginal clusters, and the renderer draws only
the rectangles of the retained ones. The plan approved on 2026-12-14 fixes the findings in the order of the report's
table "What to fix first", applies the user's nine rulings and two decisions, and makes the sample library a
permanent corpus. It runs in twelve sessions (0 to 11).

**The overriding rule, from the user:** losing printed information is not tolerable. Keeping a little junk is the
lesser error. Whatever the tool cannot keep, it must warn about.

`<lib>` below is `~/Claude/Projects/ScanTailorReborn-samples/`: 26 samples, the baseline run `runs/v110/`, the
probes `_probes/`, the tools `tools/`.

## The rulings (given 2026-12-14), as they are applied

| # | Ruling | What it means for the code | Session |
|---|---|---|---|
| R1 | Margins stay 0.5 in at the sides and 0.25 in at the foot | No change to the defaults (the head stays 0.25 in). One test pins them | 5 |
| R2 | Scale: where the original dimensions are not known, judge from the font size, the known dimensions of the edition and what is best for OCR | Where the declared DPI is doubtful (`physicalScaleAmbiguous`), choose the scale from the body type size and report the judgment in the summary; the skill tells an agent to use known edition dimensions (`--input-dpi`, `--page-size`) | 9 |
| R3 | Match the original, minus the white space: keep the sinkage of an opening if the original has it | Openings keep their natural drop from the frame top, instead of hanging (Tier 1) or sitting on the foot (Tier 2). `MarginHarmonizer` computes `naturalY` already (`:464-494`, `:550`) | 5 |
| R4 | Titles are centred and offset vertically as printed; dedications keep their side and their height | The same natural placement on both axes for floating pages (Tier 3 has the horizontal part, `:584-590`) | 5 |
| R5 | The PDF's pages match the book's pages. Default: from the first front-matter page (page i) to the last page with text; blank pages inside are kept; blank pages at the very beginning and end are left out. Cover to cover (not the default): everything, blank pages included | Today's behaviour, plus one switch (`--scope cover-to-cover`, equal to `--no-auto-prune --cover-handling keep`). Blank pages must come out truly blank | 6 |
| R6 | Cloth covers are dropped by default | **The arbiter's reading, stated to the user with the plan and not contradicted:** by R5 a printed cover is dropped by default as well, because it stands before page i. Cover to cover keeps both, drawn whole | 6 |
| R7 | A table set rotated on a normal page is printed as in the book (rotated, its head towards the outer margin) and counts for page-size uniformity. A fold-out or unusually large table gets a page size of its own | An outlier page gets a page fitted to its content plus the book's margins, centred (today: the scanned paper size with the scan's offset) | 5 |
| R8 | In a work with marginalia the centring follows the main text; where notes stand on one side only, the white space where they would stand on the other is kept | A book-level marginalia model: the frame is the main text block, the notes hang into side margins wide enough for them on both sides. "Typical box" is computed from the main text | 4, 5 |
| R9 | The user asked what the difficulty was | None in the trimming. singer.1994 p14 is right; it is flagged low confidence (0.62) only because the skew term is weak on a two-column index page (`skewConfidence` 0.62, angle −0.002°). A false alarm; it must come out unflagged | 2 |

**Two decisions beside the rulings.** A lost small mark (a full stop, a quotation mark, the dot of an i) is a loss:
if the tool erases the stop after a footnote figure, its despeckling is too aggressive; fix it, and warn where a
mark cannot be kept. In every work with marginalia or margin summaries the columns of main text are centred with
enough room for the notes (R8).

The user agreed with the order of "What to fix first" and with the permanent corpus, and allowed `docs/testing/` to
be committed; whether these documents stay is revisited at the end.

## How the work is organized

### Where state lives

- **Git:** branch `fix/v110-findings`; one commit per fix. **No push, no tag, no release without the user's word.**
  Releases are proposed at three points: after session 3 (the silent-loss fixes, v1.1.1), after session 8 (v1.2.0),
  and at the end.
- **This folder:** `HANDOFF.md` (state, plan, closure table) and `RESUME.md` (the prompt for the next session).
- **Corpus:** scans and run outputs stay in `<lib>`, outside the repository. Session 1 puts the tools that check a
  run into the repository (`scripts/corpus/`) and the list of known losses into
  `Tests/Corpus/confirmed-losses.v110.json` (page references and descriptions, no scans), and documents the three
  rings in `docs/DEVELOPMENT.md`.
- **Ledger:** `<lib>/runs/fix/STATUS.md`, one line per wave with the usage reading. Run ids `fix-s1`, `fix-s2`, …
  `<lib>/runs/v110/` is the baseline and is never deleted.

### Models and effort

**Arbiter: Fable 5.2 at high, in every session.** What protects a decision is the failing test written first, the
corpus diff and an independent reviewer, not longer thinking. In session 5 of the campaign the arbiter's own turns
cost about two thirds of the budget.

| Task | Model · effort | Why |
|---|---|---|
| Design of each fix; changes in `ContentBoxDetector`, `MarginHarmonizer` and the coordinator; acceptance; looking at evidence | Fable 5.2 · high (the arbiter itself) | Heuristics that interact; a brief would be as long as the change |
| Bounded modules from a written spec with failing tests (`PageReview` guards, desk mask, blank check, descreener, text layer, cover scope, the check script if it grows) | Opus 5.5 · high | Clear inputs and an assertion that decides |
| Tracing a stage that the report left open (the perspective step on pellegrino.1988, C4 on camera pages, B2, the bold last line of gury.1866, memory) | Opus 5.5 · high | Reading across files; the arbiter checks every cited line |
| Independent review of each diff, in a fresh context, given the code and not the arbiter's conclusion | Opus 5.5 · high | A read that is not anchored |
| Check of a claimed **new** loss caused by a fix | Opus 5.5 · xhigh | The costliest mistake; rare |
| Page review of changed pages, source against output, one sample each | Opus 5.5 · medium | About 1.5 points each in the campaign |
| Scripts, synthetic-bitmap test scaffolding, README / usage / CHANGELOG sync | Sonnet 5.5 · medium | Mechanical, from a spec |
| Operators of the skill retest | Sonnet 5.5 · medium (6), Haiku 5.5 · medium (2) | The operator's model is what the retest measures |
| Runs, diffs, audits | Shell jobs | Deterministic: cold, warm, `-j 1` and `-j 4` give equal manifests |

Two writers never touch the same files; implementers that run side by side get their own worktree.

### The loop of every session

1. Read this file. Read the usage limits (`mcp__ccd_session_mgmt__get_usage`) and write the reading and its reset
   time into the ledger.
2. Find the stage again (lines may have moved; the lines in this file are those of `f674894`).
3. **Red:** write the regression assertion first and see it fail: a Swift test on a synthetic bitmap (the
   repository's tests make their own bitmaps and need no files), and the corpus entries of the cause.
4. Implement.
5. **Green:** `scripts/test.sh fast`; a filtered debug run of the touched suites in the background
   (`scripts/test.sh debug <Suite>`). Never the full debug suite.
6. **Corpus:** ring 1 (probes) and ring 2 (about 7 minutes, one shell job). Then, by script: the entries of the
   cause pass; no entry that passed fails; the controls (flannery.1993, timmermann.2015, EN, cajetan-ii-ii-64-7)
   stay clean and do not start to warn; the list of changed pages (`manifest-diff.py`).
7. **Eye:** changed pages as contact sheets to page reviewers; any claimed new loss to a refuter; the arbiter looks
   at a sample itself.
8. Independent review of the diff. Update `docs/PIPELINE.md`, the README, `usageText` and the skill where behaviour
   changed (the canonical skill is `plugins/scantailor-reborn/skills/scantailor-reborn/SKILL.md`; then
   `scripts/sync-skill.sh`).
9. Commit. Update the closure table below, rewrite RESUME.md, close the ledger.

### Budget rules

1. **A session's plan is sized to about 50 points of the five-hour limit; that is an orientation, not a limit.** A
   session may use what is left of the window. Do not ask the user about the start reading, and do not stop or ask
   because of the weekly limits.
2. **Waves of at most six subagents.** Before a wave, add its estimate to the current reading: launch only if the
   sum stays at or under 85%.
3. **The hard rule: save the state before the window is used up.** Past 85%, or when the next wave does not fit
   under it, update this file and RESUME.md at once, before any other work; then only work that needs no subagent;
   stop for good at 95%. A session split in two is the plan working.
4. After each wave, read the limits and add a line to the ledger.
5. **Keep the arbiter's context small.** Subagents answer in at most 200 words plus file paths. Evidence is read as
   contact sheets. A long context makes every turn dear (session 0 ended at 240 thousand tokens after reading the
   report and the code; a fix session should start fresh and read only what its stage needs).

### What a subagent costs (measured in the campaign, points of the five-hour limit)

| Kind | Tokens (thousands) | Points |
|---|---|---|
| Opus 5.5 · medium review of one sample | 145-207 | about 1.5 |
| Opus 5.5 · high refuter, 4-10 claims | 91-105 | about 0.9 |
| Opus 5.5 · xhigh refuter, one loss claim | 159 | about 1.4 |
| Opus 5.5 · high stage agent or checker (reads `Sources/` and manifests, 70-125 tool calls) | 244-298 | about 2.5 |
| Opus 5.5 · high grader of one sample | 126-192 | about 1.5 |
| Sonnet 5.5 · medium review or operator | 68-124 | 0.5 to 0.7 |
| Haiku 5.5 · medium operator | 83-106 | about 0.3 |
| The arbiter | – | about 2 for a wave it launches, reads and logs; 17 to 25 in a session where it wrote scripts and a long document with a context of 340 thousand tokens |

An Opus 5.5 · high implementer with tests has not been measured; plan it as a stage agent (about 2.5 points) and
write the measured figure here.

## The sessions

| # | Session | State |
|---|---|---|
| 0 | Setup: branch, commits, this handoff | **Done** (2026-12-14) |
| 1 | The harness, and fix 1 (marks erased inside the block) | Next |
| 2 | Fix 2 (the warnings), and R9 | Open |
| 3 | Fixes 3 and 4 (gutter strip, edge strip), A4, the width trim, the canvas. Release checkpoint v1.1.1 | Open |
| 4 | Fix 5, part 1 (number and label columns, side notes; the marginalia model) | Open |
| 5 | Layout rulings R8, R3, R4, R7, and placement (2.4) | Open |
| 6 | Fix 6 (desk mask, perspective), camera margins, blank pruning, scope and covers | Open |
| 7 | Fix 7 (the skill text), the tool leads of 3.4, a small retest | Open |
| 8 | Fix 8 (the text layer). Release checkpoint v1.2.0 | Open |
| 9 | Losses before the content box (B3, B4, B2, 2.6), junk (2.3), scale (R2) | Open |
| 10 | Camera pages (2.5), memory (2.7), the rest of 2.8 | Open |
| 11 | Closure: full rerun, audit, operator retest, closure table, release proposal | Open |

Each session is sized for about 35 to 50 points. "Exit" is what must be true to call it done. Section numbers are
those of FINDINGS.md.

### Session 1: the harness, and fix 1

- **Harness.** `scripts/corpus/check-losses.py`: turns each of the 125 confirmed losses
  (`<lib>/runs/v110/confirmed-losses.json`) into pass or fail on a new run: ink present in the claim's box mapped to
  the output page, or the word found there by Tesseract. It reuses `<lib>/tools/review-crop.py` and `clipkit.py`;
  the claims with their boxes are `<lib>/runs/v110/review/<book>/claims-L*.json` (none for SLE.2, EN,
  cajetan-ii-ii-64-7, flannery.1993). `scripts/corpus/ring.sh 1|2|3 <run-id>` on top of
  `<lib>/tools/run-sample.sh`; the rings are in FINDINGS section 6. **Prove the checker on the v110 baseline: it
  must fail exactly the known entries.** (Sonnet 5.5 · medium writes from a spec; the arbiter proves.)
- **Fix 1, the principle:** what sets the box and what is drawn are two questions. Inside the content box nothing
  is erased unless a rule has positively identified it as not print (crease sliver, edge-stack band, line art
  outside the body on camera pages, a cluster trimmed as a smudge). "Small" and "isolated" are not such a rule.
  - `ContentBoxDetector`: record a reason with every rejected box (a new `rejectedClusters` with `reason`, decoded
    with `decodeIfPresent`; `rejectedBoxes` stays for old manifests). The places that reject: the split strip and
    crease slivers (`:193-250`), line art (`:258-269`), edge stacks (`:275-281`), margin outliers (`:457-463`), the
    speck and edge-strip guard (`:489-491`), the header and footer test (`:525-529`), the gap filter (`:569-572`),
    the width trim (`:787-792`).
  - `MarginHarmonizer.renderPage` (`:633-661`): copy the whole content box, then clear only the rejected boxes
    whose reason is a positive one and that do not overlap a retained rectangle. The render source is the page's
    cleaned bitmap (`BookPipelineCoordinator.swift:2013`), which still holds all the ink. A hand-set box is one
    rectangle already (`:1928-1932`).
  - Speck rule (`:344`, `:375-376`, `:489`): a mark level with a retained line and within about 0.2 in of its end
    joins the line, so hanging punctuation also widens the box (the probes lose it from 0.1 in).
- **Assertions:** every black pixel of the cleaned page inside the box is black on the output, unless it lies in a
  positively rejected cluster. miranda.2014.01 p2 has ink at the stop after "28" (a 12 × 11 px cluster, 67 px after
  the last letter). The hanging-punctuation ladder of the probes passes to 0.1 in.
- **The risk to measure:** dust inside the box comes back. `BorderAndSpeckleCleaner` has already removed isolated
  components of up to 24 px before the detector runs. Count the components newly drawn outside text lines on rings
  2 and 3 and look at them; if it is too much, narrow the rule to marks near a retained cluster and let the guard
  of session 2 name the rest.
- **Exit:** the B1 entries pass (73 pages); controls clean; fast tests green.

### Session 2: fix 2 (the warnings), and R9

- `PageReview.reviewFindings` (`Sources/ScanTailorCLI/PageReview.swift:29-96`): three new reasons from the manifest
  (FINDINGS 1.7; the conditions are in `<lib>/runs/v110/report/stage-D.md`, "What a guard would need"): text-sized
  ink left outside the box; marks on a text line removed; text cut at the gutter or the page edge (and test the top
  and left margins for overflow, `:70-73`). Each message says what may be missing and where. Drop "tighten it to
  the text" (`:78`).
- A fourth reason for ink removed before the box exists: the desk mask's masked fraction (0.60 to 0.81 on the six
  emptied pages).
- Confidence (`BookPipelineCoordinator.swift:2137-2139`; `ContentBoxDetector.swift:590-598`): report the split,
  skew and detection terms apart; drop the two 0.5 floors; a weak skew peak alone, with a near-zero angle, is not a
  flag (R9: singer.1994 p14 unflagged). Count the ink blanked in the gutter strip in the detection term.
- A diagnostic image for every page in "Pages to check" (`ScanTailorCLI.swift:786`).
- Recount the guards on the new manifests: the report's counts are a stage agent's and were not recounted, and
  fix 1 changes what guard B sees.
- **Exit:** of the silent pages that still lose content after session 1, each is fixed or listed. False alarms on
  the four controls: at most 1 page of 46. The stage-D assertions pass: flannery.2001 p5, long.2015 p4,
  vermeersch.1932 p18 and singer.1994 p15 are listed (unless fixed by then); flannery.1993 has none.

### Session 3: fixes 3 and 4, A4, the width trim, the canvas

All in `ContentBoxDetector.swift` and the placement code; one writer.

- **Fix 3 (C1, 29 pages):** the 4% split-edge strip is blanked whole (`:184-221`). Erase in it only what is
  identified as crease or shadow (the sliver rule exists, `:225-248`); glyph-sized components that continue a
  retained line stay and set the box. Assertion: a synthetic spread with line ends 0.1 in from the fold keeps every
  glyph; vermeersch.1932 p18 reads "propter".
- **Fix 4 (A1, 17 pages):** a cluster in the 3.5% outer strip that passes the header and folio test (inside the
  body's columns, within the header gap, text height) is kept even when it does not reach the interior (`:366`,
  `:375`, `:489`). Assertion: flannery.2001 scan 5 keeps header and folio (they end at y = 175, the strip edge).
- **A4:** give each glyph to the coarse cluster it is connected to, not to the first whose bounding box it touches
  (`:305-316`). Assertion: miranda.2014.01 p4 holds "37".
- **Pass-2 width trim (`:736-806`):** never drop a text line because it sticks out of the window; trim only what a
  gap separates and what is not text-like; otherwise keep and flag "wider than the book's block". Covers SLE.2 p1,
  gury.1866 p9 and the line-number and overlong-line ladders of the probes.
- **Canvas invariant:** a retained box is never cut at the canvas edge (`MarginHarmonizer.clampOrigin`, `:736`). A
  box that does not fit gets its own page and a flag. Covers the foot of belmans.1979 p17-29 and the footnote and
  signature ladders.
- **Exit:** C1, A1, A4 entries pass; the probe ladders for folios, footnotes, signatures and gutter pass or flag.
  **Ask the user about a release v1.1.1.**

### Session 4: fix 5, part 1 (number and label columns, side notes)

- Replace "little ink behind a gap" by "does it look like type": a dropped group is kept when its clusters are
  glyph-sized and share rows with body lines; it is dropped when it is a texture (tall thin pieces, a sparse web).
  Touches step 2 (`:457-460`), step 4 (`:555-582`) and `marginalGlyphColumn` (`:687-701`: at least 3 clusters, at
  most 0.75 in wide).
- **A book-level marginalia model** (needed for R8, and it solves the page with one or two references): pass 1
  collects the candidate marginal clusters of every page; if they recur at a steady distance on a side, pass 2
  keeps glyph-like clusters in that zone on every page.
- Calibrate on data first: the rejected boxes of the 26 baseline manifests, sorted into print and junk by page
  reviewers from contact sheets.
- **Assertions:** long.2015 p4 keeps all six labels; SLE.2 scan 10 keeps "1139 a 15", "1139 a 17", "1139 a 21",
  "1139 a 22" and "75"; pilsner.2006 p3, p4; the side-note and line-number ladders. EN and cajetan keep everything
  they keep today. Edge stacks (long.2015 p23, 29, 31) and gutter shadows stay out.
- **Exit:** A2 and A3 entries pass or are listed; no new junk class on ring 2.

### Session 5: layout rulings (R8 layout, R3, R4, R7) and placement (2.4)

- **R8:** frame and centring from `mainBodyBox`; side margins at least the marginal zone plus an edge margin, the
  same on both sides; `PageReview`'s "typical" from the main text. **Show the user lugo.1893 and liguori.1905
  before fixing the numbers.**
- **R3, R4:** natural placement on both axes for every page that is not a full page; snap to top, foot or centre
  only inside a small tolerance. Update `docs/PIPELINE.md` §13-14 and the tier tests. (`docs/DEVELOPMENT.md` notes
  that SLE.2's lectio openings hang from the top in the reference but should sit on the bottom.)
- **R7:** outlier canvas fitted to content plus margins, centred (SLE.2 p2: the reference is 8.75 × 6.41 in).
- **R1:** a test that pins the default margins.
- **2.4:** measure placement again on the new runs; fix what is left (pages on their own page size from a split
  inside a blank half, blocks flush with an edge, header height from page to page).
- **Exit:** the ten R3 cases, R4 (long.2015 p1, p3; donagan.1977 p1), R7 and R8 match the sources by measurement
  (the cases are in `<lib>/runs/v110/review/RULINGS.md`); liguori.1905 has one page size.

### Session 6: fix 6 and what belongs with it

- **C2:** the desk mask's "full" mode (`PaperRegionMasker.swift:246-247`) must not flood a region that holds text
  lines on a scan that is not a photo. Assertion: vasquez.1614 scan 14 is not in "full" mode and holds its block.
- **C3, pellegrino.1988:** trace which part of the perspective step makes the small boxes (the report did not),
  then fix the camera classification of a photocopy with a black surround (`SourcePageGeometry.swift:221-224`).
  Assertion: every page holds all its lines; the page is at least as tall as the tallest full box plus margins.
- **C4:** on camera pages a text block above or below the heaviest block, in its columns, joins the body
  (`ContentBoxDetector.swift:508-518`). Assertion: torrell.2015 p5 holds its first and last line.
- **C6:** a page with a line of glyph-sized clusters is not blank whatever the OCR engine says
  (`ScanProcessing.swift:441-463`); otherwise it is listed as "possibly printed". Assertion: SLE.2 scan 16 is kept
  under both engines.
- **R5, R6, C5:** `--scope`; covers dropped by default; in cover to cover a cover is drawn whole, without the
  content-box cut; blank pages truly blank (singer.1994 p5 and donagan.1977 p14 have no black pixel).
- **Exit:** C2, C3, C4, C6 entries pass or are listed.

### Session 7: fix 7 (the skill text) and the tool leads of 3.4

- Rewrite the skill for problems 1 to 13 of FINDINGS 3.2, first of all 1 to 4: at what resolution to look, and
  against the source; check the rendered PDF page by page; unflagged pages lose text too; after any change of a box
  or a split look at every page again. Explain every message (the table of 1.6, with the new reasons). (Opus 5.5 ·
  high drafts; the arbiter edits.)
- Tool: the render run writes a manifest; the adjustments report counts a `drop` once and lists book options; a
  message when a hand-made box changes the page size of the book; an `erase` key for stamps and handwriting.
- The plugin: `plugin.json` follows the release; the installed 1.0.1 copies update with the release (3.3).
- A small retest: four operators (Sonnet 5.5 · medium) on long.2015, torrell.2015, miranda.2014.01,
  anscombe.1963; two graders (Opus 5.5 · high). The briefs of the campaign are in `<lib>/tools/GRADE-BRIEF.md` and
  `<lib>/runs/v110/agent/`.
- **Exit:** operators open unflagged pages at reading resolution, and no operator causes a new loss.

### Session 8: fix 8 (the text layer)

- **2.1:** fit each line (or each word) to its printed width in `ApplePDFDocumentWriter.drawInvisibleOCRLayer`
  (`:147`, scale at `:207-216`, `CTLineDraw` at `:223`): the text matrix alone does not reach the glyph advances.
  Assertion (born-digital timmermann.2015, pilsner.2006): the right edge of every line within 2% of the printed
  line; no line at the page edge. The same with `--portable-backend`.
- **2.2:** write columns one after the other. Assertion: SLE.2 p6 by `pdftotext -raw`.
- `qpdf --check` clean on all outputs; then score text-layer accuracy, which the stretch made impossible (4.3).
- **Exit:** `<lib>/tools/textlayer-fit.py` good on all 26. **Ask the user about a release v1.2.0.**

### Session 9: losses before the content box, junk, scale

- **B3:** the descreener's 10 px minimum in the dither zone (`BilevelDescreener.swift:182-189`) becomes aware of
  context, like `BorderAndSpeckleCleaner.despecklePreservingDiacritics`. Assertion: the dot of "immaturi",
  vermeersch.1932 p17.
- **B4:** a flat grey tint with sharp edges is drawn (`AdaptiveBinarizer.swift:543-556`). **Show the user
  long.2015 p4 as a halftone and as solid.**
- **B2 and 2.6:** trace the fill-in on soft, low-resolution sources; try `--binarize-dpi 1200` chosen
  automatically below a source resolution; the bold last line of gury.1866. A guard for what stays (components
  before and after).
- **2.3:** the Google watermark at the foot; the slanting line on blank pages. Stamps and pencil stay: they cannot
  be told from print safely, and the `erase` key is the tool.
- **R2:** the scale judgment and its report (flannery.2001, lugo.1893, vasquez.1614).
- **Exit:** each entry fixed, or listed by a guard with the reason written down.

### Session 10: camera pages (2.5), memory (2.7), the rest of 2.8

The least certain part: curl and perspective left in on phone photos may be improved, not cured.

- Trace why dewarp runs on flat pages and what it leaves on keenan.1993, torrell.2015, simpson.1968; fix what has a
  clear cause; for the rest, a warning that names it.
- Memory: profile simpson.1968 (alone); bound the jobs by pixels in flight instead of a fixed four.
- 2.8: the side effects of `--page-range` and `--no-dewarp`, recto and verso labels, skews invented on blank pages.

### Session 11: closure

- Rings 2 and 3 on the final build; `check-losses.py` on all 125 entries; the clipping audit
  (`<lib>/tools/clip-audit.py`) on all 26; page reviews of every changed page that no session reviewed; the full
  operator retest (6 Sonnet, 2 Haiku, 6 graders) as in the campaign's session 4.
- Close the table below: every cause and item fixed, warned, or left with the reason. CHANGELOG. Release proposal.
- Ask the user whether `docs/testing/` and `docs/remediation/` stay.

## Closure table

Pages and silent pages are those of FINDINGS 1.2. State: open, fixed (with commit and evidence), warned (the loss
stays and is listed), or left (with the reason).

| Item | What | Pages / silent | Session | State |
|---|---|---|---|---|
| B1 | Small marks erased inside the block | 73 / 53 | 1 | Open |
| Flags | Low confidence and "Pages to check" do not look at lost content (1.6, 1.7) | 78 silent | 2 | Open |
| R9 | False low-confidence flag, singer.1994 p14 | – | 2 | Open |
| C1 | Straight cut at the gutter of a spread half | 29 / 1 | 3 | Open |
| A1 | Folio, running header or caption outside the box | 17 / 7 | 3 | Open |
| A4 | Lost after the box, miranda.2014.01 p4 | 1 / 0 | 3 | Open |
| C3 (canvas) | Box cut at the canvas edge, belmans.1979, singer.1994 | part of 36 / 2 | 3 | Open |
| A2 | Number or label column, a word of a title, line starts | 13 / 5 | 4 (3 for the width trim) | Open |
| A3 | Side notes, marginal references, signature marks | 25 / 6 | 4 | Open |
| R8 | Centring and margins with marginalia | – | 4, 5 | Open |
| R3, R4 | Openings, title pages and dedications keep their place | 12 cases | 5 | Open |
| R7 | Fold-out or oversize table on a fitted page | 1 case | 5 | Open |
| R1 | Default margins pinned by a test | – | 5 | Open |
| 2.4 | Placement and page size | 20 findings | 5 | Open |
| C2 | The desk mask empties the page | 6 / 0 | 6 | Open |
| C3 (pellegrino) | Wrong page size from the perspective step | 27 pages | 6 | Open |
| C4 | Camera pages: head, foot or corner outside the box | 27 / 0 | 6 | Open |
| C5 | Printed cover reduced to fragments | 3 / 0 | 6 | Open |
| C6 | A printed page pruned as blank | 2 left out | 6 | Open |
| R5, R6 | Scope: substantive pages by default, cover to cover on request | – | 6 | Open |
| 3.2 | The skill text, problems 1 to 13 | – | 7 | Open |
| 3.3 | The installed plugin carries the 1.0.1 text | – | 7 and the release | Open |
| 3.4 | Tool leads from the operator runs | – | 7 | Open |
| 2.1 | The text layer is stretched sideways | 21 of 26 outputs | 8 | Open |
| 2.2 | The text layer on columns, small type, other scripts | 8 findings | 8 | Open |
| B3 | Marks and dots of i erased under dither | 11 / 4 | 9 | Open |
| B4 | A printed grey ornament lost | 8 / 3 | 9 | Open |
| B2, 2.6 | Small shapes filled in; stroke weight | 21 / 2; 6 findings | 9 | Open |
| 2.3 | Junk kept, or drawn in black | 27 findings | 9 (covers and blank pages: 6) | Open |
| R2 | Scale where the declared resolution is doubtful | 3 samples | 9 | Open |
| 2.5 | Curl, perspective and skew left in on camera pages | 7 findings | 10 | Open |
| 2.7 | Peak memory (15.7 GB on simpson.1968) | – | 10 | Open |
| 2.8 | Smaller observations | – | 10 (`qpdf`: 8) | Open |
| Corpus | The three rings, the check script, the tools in the repository (section 6) | – | 1 | Open |

## Practical notes

- **CLI:** `.build/release/scantailor-reborn-cli`, built with `swift build -c release -Xswiftc -enable-testing`
  (about 16 s when little changed). `<lib>/tools/env.sh` points the tools at this binary. Rebuild after every
  change before a corpus run.
- **Tests:** `scripts/test.sh fast [filter]` (about a minute); `scripts/test.sh debug <Suite>` for one suite. The
  script first checks that the skill mirrors equal the canonical file.
- **Timing:** a default run of a sample takes 12 to 68 s; ring 2 about 7 minutes; a `--stop-after layout` run
  about 1.6 s per spread scan.
- **Memory:** simpson.1968 peaks at 15.7 GB and is never run beside another run; torrell.2015 9.5 GB.
- **Cache:** use `--cache-dir` inside `<lib>/runs/<run-id>/` or `--no-cache`, not the default cache, so that a fix
  is not hidden by an old cleaned page.
- **Disk:** 61 GB free on 2026-12-14; `<lib>/runs/v110` is 8.4 GB. Diagnostic overlays are 600 DPI PNGs: write
  them for the pages that are looked at, not for whole rings.
- **Python:** the audit tools need numpy, PIL and scipy: `/opt/homebrew/bin/python3.14` (`clip-audit.py`,
  `probe-truth.py`, `make-probes.py`, `textlayer-fit.py`, `audit-sheet.py`). The system `python3` is enough for
  `manifest-diff.py`, `score.py`, `side-by-side.py` (which takes a scan number and an absolute `-o`).
- **zsh:** an unmatched glob aborts the command line; wrap loops over optional paths in `sh -c`.
- **Scan names:** adjustments names count scans in the file being processed (the sample, not the whole book).
- **Where the evidence of the report is:** `<lib>/runs/v110/report/` (`stage-A.md` to `stage-D.md` for the code
  readings, `repro/` for the reproduction and proof runs with their adjustments files, `figures/`),
  `<lib>/runs/v110/review/<book>/` (findings, flags, claims, evidence crops), `<lib>/_probes/README.md`.
- **Conventions of the repository** (`docs/DEVELOPMENT.md`): Swift 6, Swift Testing, new manifest fields with
  `decodeIfPresent`, every new CLI flag in `usageText`, the README and the skill together.

## Standing constraints

Never the full debug suite. Nothing fetched from OneDrive without asking. simpson.1968 never beside another run.
No push, tag or release without asking. Nothing under `<lib>/runs/v110/` is changed or deleted.

## Session log

### Session 0 (2026-12-14): setup

- The arbiter read FINDINGS.md, the rulings (`<lib>/runs/v110/review/RULINGS.md`) and the stages in `Sources/`
  (the lines of the report still hold at `f674894`), and wrote the plan; the user approved it as written.
- Branch `fix/v110-findings`. Commit `027c776`: `docs/testing/` as it stood at the end of the campaign. Next
  commit: `HANDOFF.md` and `RESUME.md` moved to `docs/remediation/` and rewritten.
- No code, test or skill text was changed. No run of the tool, no subagent.
- Usage: 6% of the five-hour limit at 17:31 (window resets at 22:00 local time); the arbiter's context had reached
  240 thousand tokens.

# Resume: session 8 (fix 8: the text layer; release checkpoint v1.2.0)

The findings of the v1.1.0 stress test ([../testing/FINDINGS.md](../testing/FINDINGS.md)) are being remedied in
twelve sessions. **Sessions 0 to 7 are done.** The plan, the rulings, the rules and the state are in
[HANDOFF.md](HANDOFF.md). This is the only resume prompt.

## Where things stand

- **Release v1.1.4 was made on 2026-12-23** on the user's word: session 7 is on `main`, pushed, tagged
  `v1.1.4` (on `362434a`), and the Homebrew tap delivers it. The branch `fix/v110-findings` was merged and
  deleted: **cut it again from `main`** before the first commit. The installed plugin was updated to 1.1.4 the
  same day. Nothing more is pushed, merged or tagged without the user's
  word. The formula builds with `--build-system native` since this release (the plan of session 8 says why,
  and what is to be found out before v1.2.0).
- **Session 7 as closed** (session log in the handoff): the skill is rewritten (rules for looking at reading
  size beside the scan, checking the rendered PDF page by page, every message of "Pages to check" and "Pages
  left out" explained, sections 7 and 8 kept) and was tested with five operators; a render saves its manifest
  beside the PDF (`--no-manifest`); the adjustments report counts each entry once and lists the `book` options;
  a message when hand-made boxes or erasures change the book's page; the `erase` key; five false alarms cured
  in "Pages to check"; a page with next to no print is not rotated; stored page edits are matched by scan and
  half; a page is listed when a hand-made box cuts ink or leaves print-sized ink out, and when the edge of an
  `erase` rectangle cuts ink; "Releasing" gives both ways of updating the installed plugin.
- **A fault in v1.1.3, fixed in v1.1.4 (`ab95210`):** page edits stored in a manifest were read back by
  output page number, so `--manifest <existing file>` or `--apply-manifest <a complete manifest>` could put an
  edit on the wrong page when a stored edit sat on output page 1, a page was dropped, or the scope, split or
  range changed (on anscombe.1963 a full page of text came out blank without a warning). An adjustments file
  written by hand, the documented way, is not affected.
- **The retest** (`<lib>/runs/fix/retest-s7/`, `retest-s7b/`; six operator runs on five samples): every
  operator opened every unflagged page at reading resolution beside the scan; four runs caused no loss; on
  torrell.2015 two operators each cut one mark with the edge of their own rectangle (a serif by a box, half a
  comma by an `erase`), which the tool now reports. The handoff's log has the table and what the skill gained.
- **The last run is `fix-s7d`** (rings 1 to 3 and the variants on the closing code): the handoff's log gives its
  numbers. In it simpson.1968 p4 and p8 are off by 23 px of ink (a run that was not repeatable): compare
  simpson.1968 against `fix-s7d-rerun1`, every other sample against `fix-s7d`. The checks to repeat on any new run: `<lib>/runs/fix/adhoc/s7/rings.sh <run-id>` (copy it and
  `COMMON.md` to `adhoc/s8/` first; it takes the lock, runs rings 1 to 3 with simpson.1968 last and alone, the
  variants, `check-detection.py` and `check-placement.py`); `check-detection.py` has 123 cases, five red (the
  handoff's log names them); `check-placement.py` 52 cases, one red (vasquez.1631 p12); the loss checks against
  `<lib>/runs/fix-s7d/check-losses.ring-{2,3}.json`; `scripts/corpus/flags-diff.py <lib>/runs/fix-s7d
  <lib>/runs/<new> <samples>` inside `sh -c` (zsh does not split `$S`). Grep the rings log, never print it
  whole (70 KB).
- **The disk:** 82 GB were free at the close. `fix-s7a`, `fix-s7b`, `fix-s7c`, the `dev-s7-*` runs (but not
  `dev-s7-boxcut`, which holds the evidence of the run that was not repeatable) and
  `<lib>/runs/fix/retest-s7*/*/work/` (about 1 GB) can go on the user's word (the six worktrees of session 7
  were removed on 2026-12-23; their branches stay); keep
  `fix-s7d`, `fix-s7d-rerun1`, `fix-s6c`, `fix-s5d` with its cache, `dev-audit`, `<lib>/runs/v110` and everything under
  `<lib>/runs/fix/` but the operators' work folders.

## What to do

Run session 8 as the handoff describes it ("Session 8: fix 8 (the text layer)" with its "From session 7"
items, "The loop of every session", the budget rules, and the lessons at the end of the session 7 entry).

1. Read the handoff's header, the plan of session 8, the closure rows 2.1 and 2.2, and FINDINGS 2.1, 2.2 and
   4.3; not the whole log. Read the usage limits and write the reading into the ledger
   (`<lib>/runs/fix/STATUS.md`).
2. Measure first: `<lib>/tools/textlayer-fit.py --run fix-s7d` on all 26 (width ratio of each text-layer line
   to its printed line, right overshoot, lines that reach the page edge, one-letter words). That is the red
   state. The retest's operators give ready cases: miranda.2014.01 ("asignar", the last word of p2, is not
   found; 14 to 27 words per page past the right edge), anscombe.1963 p9 and p13 (footnotes as single letters),
   long.2015 and the probe `end-folio` (running headers as spaced letters), `end-folio` p5 and p8 (lone folios
   not in the text layer).
3. **2.1:** fit each line (or each word) to its printed width in
   `ApplePDFDocumentWriter.drawInvisibleOCRLayer`: the text matrix alone does not reach the glyph advances.
   Assertion (born-digital timmermann.2015, pilsner.2006): the right edge of every line within 2 % of the
   printed line; no line at the page edge. The same with `--portable-backend`. Red first: a Swift test that
   reads the text positions back from a written PDF.
4. **2.2:** write columns one after the other. Assertion: SLE.2 p6 by `pdftotext -raw`.
5. The page with an `erase`: on anscombe.1963 p13 (s14) the text layer loses the signature "E" that the page
   draws; find out why (does OCR read the page before or after the erasure?).
6. `qpdf --check` clean on all outputs; then score text-layer accuracy, which the stretch made impossible
   (FINDINGS 4.3).
7. The skill says of the text layer "In this version the hidden text is written wider than the printed lines
   … No option cures it" (section 6): rewrite that paragraph to what is true after the fix, keep the two
   commands that check it. Edit the plugin copy of SKILL.md, then run `scripts/sync-skill.sh`.
8. Rings 1 to 3 on the closing code: the page images must be identical to `fix-s7d` on every page (only the
   text layer changes); an independent review of the diff; one commit per fix. Run `scripts/test.sh fast`
   after every merge of an agent's commits.
9. **Exit:** `textlayer-fit.py` good on all 26. **Ask the user about a release v1.2.0** ("Releasing" in
   `docs/DEVELOPMENT.md`; the plugin's two ways of updating are in step 6 there).
10. Close session 8 in the handoff (closure table, session log, measured costs) and rewrite this file for
    session 9 (losses before the content box, junk, scale).

You are the arbiter (Fable 5.2 at high); choose the model and effort for each delegated task from the table in
the handoff (Opus 5.6 and Sonnet 5.6 since session 7), and give implementation from a written spec and long
tuning loops to Opus agents instead of running them yourself. What worked in session 7: reviewers and
diagnoses run while implementers build; every agent writes its tables to a file under
`<lib>/runs/fix/adhoc/<session>/` and returns ten lines; a read-only diagnosis simulates a rule over the
manifests of every sample before anyone builds it (`inspect --pages` rebuilds "Pages to check" from a
manifest, so a rule of the review is proved without a pipeline run); an implementer gets at most two turns and
its own worktree (cut from a stale commit: its first command is `git reset --hard <head of the branch>`); the
implementers do not edit SKILL.md, they hand the exact strings to the arbiter, who writes the skill; one run
of the CLI at a time on the machine, through the lock directory; a fact-checker runs every claim of a document
against the tool before it is believed (ten false statements in the skill's draft); an agent's report is
checked against the pages before it is believed; a small retest with operators found two faults that no
review had (an edge of the operator's own rectangle through ink), so a change of the skill is tested with an
operator before it is called done. One of 23 runs of torrell.2015 differed by 6 px on one page (finding 3 of
the session 7 log): a single differing page in a ring is run again before it is believed. Never build in the main checkout while a ring runs (the ring
uses its binary). Read `date` before writing a time into the ledger or the handoff. At the end, finished or
not, update docs/remediation/HANDOFF.md (the closure table, the session log, the measured costs) and rewrite
docs/remediation/RESUME.md for the next session.

## Constraints

Never run the full debug test suite (use scripts/test.sh fast and filtered runs). Do not fetch anything from
OneDrive without asking. Do not run simpson.1968 beside any other run of the tool (torrell.2015 and
pellegrino.1988 are heavy too: no agent runs them beside another agent's runs). Nothing under `<lib>/runs/v110/`
is changed or deleted. Do not push, tag or release without asking me.

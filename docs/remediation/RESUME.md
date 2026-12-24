# Resume: session 9 (losses before the content box, junk, scale)

The findings of the v1.1.0 stress test ([../testing/FINDINGS.md](../testing/FINDINGS.md)) are being remedied in
twelve sessions. **Sessions 0 to 8 are done.** The plan, the rulings, the rules and the state are in
[HANDOFF.md](HANDOFF.md). This is the only resume prompt.

## Where things stand

- **Session 8 (the text layer) is closed and not released.** Its work is on the branch `fix/v110-findings`
  (cut from `main` at `42b5f02`), committed, with the fast suite green; nothing of it is pushed, merged or
  tagged. **The user was asked about a release v1.2.0 at the close of session 8. If this conversation does not
  hold their answer, ask again before anything else**, and go on with session 9 on the same branch while they
  decide. On a yes: "Releasing" in `docs/DEVELOPMENT.md`; the formula changes with this release
  (`ENV.delete("CC")` before `swift build`, and no `--build-system native`:
  `<lib>/runs/fix/adhoc/s8/diag-brew/formula.diff`; proved by builds in Homebrew's environment, not yet by
  `brew install`, `brew test` and `brew audit --strict`, which belong to the release), then
  `docs/DEVELOPMENT.md` line 110 and the note in the plan of session 8 are corrected; the plugin is updated
  both ways (step 6 there).
- **What session 8 changed** (session log in the handoff): the hidden text lies on the printed lines; columns
  are written one after the other; with the default engine, print that Apple Vision leaves out is read a second
  time by Tesseract and added from a confidence of 0.8 (`--no-ocr-fill`); with two engines no line is written
  twice and a language whose Tesseract data does not load is named; `scripts/corpus/textlayer-fit.py` and
  `textlayer-score.py` measure the layer; the skill's paragraph on the text layer is rewritten. **No page image
  changed:** every output of the closing ring is identical to `fix-s7d` page by page.
- **Not reached:** `textlayer-fit.py` is `good` on 26 of 30 outputs, not on all: keenan.1993, simpson.1968,
  vasquez.1614 and vasquez.1631 stay `bad` because the engine's line boxes are not the printed lines there.
  What else the text layer still lacks is listed in the plan of session 10 ("From session 8").
- **The last run is `fix-s8d`** (rings 1 to 3 and the variants on the closing code). Its page images equal
  `fix-s7d` (simpson.1968: `fix-s7d-rerun1`), so either serves as the reference for images; for the text layer
  the reference is `fix-s8d` (`<lib>/runs/fix/adhoc/s8/fit.fix-s8d.json`, `score.fix-s8d.json`). The checks to
  repeat on any new run: `<lib>/runs/fix/adhoc/s8/rings.sh <run-id>` (copy it, `read-ring.py` and `COMMON.md`
  to `adhoc/s9/` first and change the paths; it takes the lock, runs rings 1 to 3 with simpson.1968 last and
  alone, the variants, `check-detection.py` and `check-placement.py`, and holds the lock to the end of the
  variants); `read-ring.py <run-id> [<reference run>]` compares page images by hash, the loss checks and the
  manifests; `check-detection.py` has 123 cases, five red; `check-placement.py` 52 cases, one red
  (vasquez.1631 p12); `scripts/corpus/flags-diff.py <lib>/runs/fix-s8d <lib>/runs/<new> <samples>` inside
  `sh -c` (zsh does not split `$S`); `scripts/corpus/textlayer-fit.py --run <run-id>` (26 good, 4 bad, no layer
  with lines twice) and `textlayer-score.py --run <run-id>`; `qpdf --check` on every output. Session 9 changes
  page images on purpose: say for every sample which pages changed and why. Grep the rings log, never print it
  whole.
- **When OCR or the text layer is touched,** run SLE.2 once with `--ocr-languages lat+grc+eng` as well (two
  engines; the rings run the default engine only) and read "twice" in `textlayer-fit.py`: that is how the
  doubled lines of session 8 stayed unseen through two rings.
- **The disk:** 58 GB free at the close. `fix-s8a`, `fix-s8b`, `fix-s8c`, the `dev-s8-*` runs,
  `<lib>/runs/fix/retest-s8/SLE.2/work/`, `<lib>/runs/fix/adhoc/s8/arbiter-dup/`, the worktrees under
  `.claude/worktrees/`, and from before `fix-s7a`, `fix-s7b`, `fix-s7c`, the `dev-s7-*` runs (not
  `dev-s7-boxcut`) and `<lib>/runs/fix/retest-s7*/*/work/` can go on the user's word (about 9 GB); keep
  `fix-s8d`, `fix-s7d`, `fix-s7d-rerun1`, `fix-s6c`, `fix-s5d` with its cache, `dev-audit`, `<lib>/runs/v110`
  and everything else under `<lib>/runs/fix/`.

## What to do

Run session 9 as the handoff describes it ("Session 9: losses before the content box, junk, scale" with its
"From session 5" and "From session 6" items, "The loop of every session", the budget rules, and the lessons in
the session 7 and session 8 entries of the log).

1. Read the handoff's header, the plan of session 9, the closure rows it names (B2, B3, B4, 2.3, 2.6, R2), and
   those sections of FINDINGS; not the whole log. Read the usage limits and write the reading into the ledger
   (`<lib>/runs/fix/STATUS.md`). If the user has not answered about v1.2.0, ask.
2. **B3:** the descreener's 10 px minimum in the dither zone (`BilevelDescreener.swift:182-189`) becomes aware
   of context, like `BorderAndSpeckleCleaner.despecklePreservingDiacritics`. Assertion: the dot of "immaturi",
   vermeersch.1932 p17. Red first.
3. **B4:** a flat grey tint with sharp edges is drawn (`AdaptiveBinarizer.swift:543-556`). **Show the user
   long.2015 p4 as a halftone and as solid** and take their word before choosing. The covers of cover to cover
   (anscombe.1963 s16, pilsner.2006 s1, singer.1994) belong with it.
4. **B2 and 2.6:** trace the fill-in on soft, low-resolution sources; try `--binarize-dpi 1200` chosen
   automatically below a source resolution; the bold last line of gury.1866. A guard for what stays
   (components before and after).
5. **2.3 and the junk of sessions 5 and 6:** the Google watermark at the foot (vasquez.1614 p14, p15), the
   slanting line on blank pages, junk taken as marginal print that moves the text (hofstadter.1970 p7, p11;
   torrell.2015 p6; keenan.1993 p7, p9), download stamps (boyle.1978, timmermann.2015), the box larger than the
   page (anscombe.1963 p14, hofstadter.1970 p3), vasquez.1631 (the edge stroke of p15, the clipped side notes,
   the widths of the text blocks). Stamps and pencil stay: the `erase` key is the tool. A read-only diagnosis
   simulates each rule over the manifests of every sample before anyone builds it.
6. **R2:** the scale judgment and its report (flannery.2001, lugo.1893, vasquez.1614).
7. Rings 1 to 3 on the closing code; page reviews of the pages that changed; an independent review of the
   diff, of the arbiter's own code too; one commit per fix; `scripts/test.sh fast` after every merge of an
   agent's commits, with its exit status kept (`> log; echo $?`, never through a pipe).
8. **Exit:** each entry fixed, or listed by a guard with the reason written down.
9. Close session 9 in the handoff (closure table, session log, measured costs) and rewrite this file for
   session 10 (camera pages, memory, the rest of 2.8, and what session 8 left of the text layer).

You are the arbiter (Fable 5.2 at high); choose the model and effort for each delegated task from the table in
the handoff (Opus 5.6 and Sonnet 5.6 since session 7), and give implementation from a written spec and long
tuning loops to Opus agents instead of running them yourself. What worked in sessions 7 and 8: reviewers and
diagnoses run while implementers build; every agent writes its tables to a file under
`<lib>/runs/fix/adhoc/<session>/` and returns ten lines; an implementer gets at most two turns and its own
worktree (cut from a stale commit: its first command is `git reset --hard <head of the branch>`); the
implementers do not edit SKILL.md, they hand the exact strings to the arbiter, who writes the skill (plugin
copy, then `scripts/sync-skill.sh`); one run of the CLI at a time on the machine, through the lock directory;
an agent's report is checked against the pages before it is believed, and its total row is copied, never a
subtotal (in session 8 the arbiter wrote a precision into the changelog that left two samples out); a reviewer
who feeds a rule made-up inputs finds what the samples cannot (an endless recursion, a sure line giving way to
an unsure one), so every new rule gets such a review, the arbiter's own code included; a change of the skill is
tested with an operator before it is called done, and the operator found a fault no ring had (lines written
twice with two engines). A single differing page in a ring is run again before it is believed. Never build in
the main checkout while a ring runs (the ring uses its binary); copy each ring's binary to
`adhoc/<session>/bin/<name>/`. Read `date` before writing a time into the ledger or the handoff. At the end,
finished or not, update docs/remediation/HANDOFF.md (the closure table, the session log, the measured costs)
and rewrite docs/remediation/RESUME.md for the next session.

## Constraints

Never run the full debug test suite (use scripts/test.sh fast and filtered runs). Do not fetch anything from
OneDrive without asking. Do not run simpson.1968 beside any other run of the tool (torrell.2015 and
pellegrino.1988 are heavy too: no agent runs them beside another agent's runs). Nothing under `<lib>/runs/v110/`
is changed or deleted. Do not push, tag or release without asking me.

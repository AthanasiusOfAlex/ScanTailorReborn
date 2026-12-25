# Resume: session 10 (camera pages, memory, the rest of 2.8, the text layer's leftovers)

The findings of the v1.1.0 stress test ([../testing/FINDINGS.md](../testing/FINDINGS.md)) are being remedied in
twelve sessions. **Sessions 0 to 9 are done.** The plan, the rulings, the rules and the state are in
[HANDOFF.md](HANDOFF.md). This is the only resume prompt.

## Where things stand

- **Session 9 (losses before the content box, junk, scale) is closed and lies on `main`, not released.** At the
  close the branch `fix/v110-findings` was merged into `main` by fast-forward and deleted with the agents'
  branches and worktrees, on the user's word; a bundle of every branch as it stood is
  `<lib>/runs/fix/adhoc/s9/branches-before-cleanup.bundle`. Whether `main` was pushed is in the last lines of the
  ledger (`<lib>/runs/fix/STATUS.md`); read `git status -sb` first. **Cut the branch again from `main`** for
  session 10. Nothing is pushed, tagged or released without the user's word. The last release is v1.2.0
  (`d834df4`); the changelog's "Unreleased" section holds session 9.
- **What session 9 changed** (session log in the handoff): a `Scale:` line on every run; the descreener keeps
  the small marks of type; flat grey areas are drawn in dots (`--tint halftone|solid|off`), covers as pictures
  in dots with solid type; the letters of a book with many filled shapes are opened (`--open-counters
  auto|on|off`; `auto` opens only shapes that ink encloses) with the guards `filled`, `solid`, `apart`; the
  scanning service's light line at the foot is left out (`--keep-light-marks`; `Left out:` and `Kept:` lines);
  a download stamp turned 90 degrees is left out; only marks that look like type claim room; a page drawn blank
  with 1 % of ink or more is listed; four rules for photographed sheets (the cut beside a thumb notch, a block
  weighed by its own ink, line ends few lines share, a mark with a crumb beside it).
- **The 11 pt trial was withdrawn.** The user asked for a body type of 11 pt where the scale is judged from the
  type. At 11 pt both photographed books lost print (torrell.2015 p9, mended; simpson.1968 p3, p11, p13, not
  mended: the skew of p11 came out +5.13 degrees instead of -2.22), because pass 1 draws the scan at a
  resolution that follows the target and its split, skew and crop are not stable against it. The target is 10
  pt again (`c34b986`). **The way back is the first item of session 10**: decide the split, the skew, the desk
  mask and the camera paper mask on a raster of fixed size; then revert `c34b986`, ring, and have simpson and
  torrell read page by page against `fix-s9d`.
- **Open after session 9, listed in the closure table:** B2 entries 107, 116 to 118, 120 (hofstadter.1970 stays
  shut; vasquez.1614's figures: 9 of 69 read otherwise than the scan, as in v1.2.0); the light mark can take a
  hyphen or full stop that touches it; long.2015's squares behind the folios are solid on some pages and dots
  on others. Decisions of the arbiter the user has not confirmed are named in the session log (the defaults of
  `--open-counters`, of the light mark, of the stamp, and the 10 pt target).
- **The last run is `fix-s9d`** (rings 1 to 3 and the variants on the closing code, binary in
  `<lib>/runs/fix/adhoc/s9/bin/s9d/`). It is the reference for page images and for the text layer
  (`fix-s9d/textlayer-fit.txt`: 26 good, 4 bad, none twice). `fix-s9b` and `fix-s9c` are the two 11 pt rings
  (keep them: they are the evidence for the trial); `fix-s9a` is the first 10 pt ring. The checks to repeat on
  any new run: `<lib>/runs/fix/adhoc/s9/rings.sh <run-id>` (copy it, `read-ring.py`, `COMMON.md` and `PAGES.md`
  to `adhoc/s10/` first and change the paths; it takes the lock, runs rings 1 to 3 with simpson.1968 last and
  alone, the variants, `check-detection.py` and `check-placement.py`). **Start it detached** and wait for the
  `.done` file (a ring inside a tool call dies with the call's time limit):
  `(nohup sh -c './rings.sh <run> > rings-<run>.out 2>&1; echo "exit $?" > rings-<run>.done' >/dev/null 2>&1 &)`.
  Then `read-ring.py <run-id> <reference run>` (page images by hash, the loss checks, the manifests); the loss
  checks must show `worse: []` (now: ring 2 pass 61, fail 40, 107, 120, stale 70; ring 3 pass 31, fail 66, 114,
  116 to 118); `check-detection.py` 123 cases, six red (pellegrino.1988 C3, vasquez.1631 S5 `offBorder`, four
  C5 `drawnWhole` on covers drawn in dots, which the check must be taught); `check-placement.py` 52 of 52;
  `scripts/corpus/flags-diff.py <lib>/runs/fix-s9d <lib>/runs/<new> <samples>` inside `sh -c`;
  `/opt/homebrew/bin/python3.14 scripts/corpus/textlayer-fit.py --run <run-id>` and `textlayer-score.py`;
  `qpdf --check` on every output. Grep the rings log, never print it whole.
- **A ring that passes is not a page review.** Twice in session 9 every check passed and a reader of the pages
  found print lost (torrell.2015 p9, simpson.1968 p3, p11, p13); the arbiter's look at thumbnails missed it
  too. Every change to camera pages is read page by page, all pages of simpson.1968 and torrell.2015, against
  `fix-s9d` and the scans, by a page reviewer (brief: `adhoc/s9/PAGES.md`).
- **Two runs of the same binary can differ by a few pixels on one page** (long.2015 p15 and pellegrino.1988 p12
  in `fix-s9c`; torrell.2015 in session 7). A single differing page in a ring is run again before it is
  believed; tracing the cause is on session 10's list.
- **When OCR or the text layer is touched,** run SLE.2 once with `--ocr-languages lat+grc+eng` as well (two
  engines) and read "twice" in `textlayer-fit.py` (`dev-s9-two` is the run of the closing code: `bad` at 94.2 %
  as v1.2.0, nothing twice).
- **The disk:** read `df -h ~` first. The worktrees are gone. These can go on the user's word: `fix-s8a`,
  `fix-s8b`, `fix-s8c`, the `dev-s8-*` and `dev-s9-*` runs (not `dev-s9-simp177`, `dev-s9-simp161`,
  `dev-s9-two`), `fix-s9c-again`, `<lib>/runs/fix/retest-s8/SLE.2/work/`, and from before `fix-s7a`, `fix-s7b`,
  `fix-s7c`, the `dev-s7-*` runs (not `dev-s7-boxcut`) and `<lib>/runs/fix/retest-s7*/*/work/`; keep `fix-s9a`
  to `fix-s9d`, `fix-s8d` (with `gury.1866/cache`: entry 58 reads it), `fix-s7d`, `fix-s7d-rerun1`, `fix-s6c`,
  `fix-s5d` with its cache, `dev-audit`, `<lib>/runs/v110` and everything else under `<lib>/runs/fix/`.

## What to do

Run session 10 as the handoff describes it ("Session 10: camera pages (2.5), memory (2.7), the rest of 2.8" with
its "From session 6", "From session 7", "From session 8" and "From session 9" items, "The loop of every
session", the budget rules, and the lessons in the session 7, 8 and 9 entries of the log).

1. Read the handoff's header, the plan of session 10, the closure rows it names (2.5, 2.7, 2.8, and 2.2 for
   the text layer), and the FINDINGS sections they point to. Read the usage limits
   (`mcp__ccd_session_mgmt__get_usage`) and write them into the ledger.
2. **The scale-independent pass 1 for photographed sheets** (from session 9): a read-only diagnosis first
   (where does each of split, skew, desk mask, paper mask, crop take a length in pixels of the working raster;
   simulate a fixed raster on simpson.1968 and torrell.2015 at both scales with `--input-dpi 177` and `161`),
   then the build, then the 11 pt target again if the user still wants it: **ask the user before turning it
   on**, and show simpson p11 and torrell p9 at both sizes.
3. **2.5:** why dewarp runs on flat pages and what it leaves on keenan.1993, torrell.2015, simpson.1968; fix
   what has a clear cause; a warning that names the rest. The camera paper mask that takes torrell.2015 p12's
   line ends; the old silent cuts on simpson.1968 (guide words of p1, p5, p7; p14 at both sides).
4. **2.7:** profile simpson.1968 alone (16.9 GB in `fix-s9d`, and a third more or less from run to run); bound
   the jobs by pixels in flight; the cost of `pass1.fillings` on books that are not opened (the ring takes 1.2
   times v1.2.0's time).
5. **2.8** and the adjustments-file items of session 7; the run-to-run difference of a few pixels.
6. **What session 8 left of the text layer** (plan of session 10, "From session 8"): a line of "Pages to
   check" where print stays without hidden text; small type and lone figures; Greek read as Latin letters; lines
   read across a gutter; the four samples that stay `bad`.
7. A made-up-input review of the four camera rules of session 9 and of every new rule, the arbiter's own code
   included; rings 1 to 3 on the closing code; page reviews of every changed page; an independent review of
   the diff; one commit per fix; `scripts/test.sh fast` after every merge of an agent's commits with the exit
   status kept (`> log; echo $?`, never through a pipe; run `scripts/sync-skill.sh` first if the skill
   changed).
8. **Exit:** each item fixed, or warned with a message that names it, or left with the reason written down.
9. Close session 10 in the handoff (closure table, session log, measured costs) and rewrite this file for
   session 11 (closure: full rerun, clipping audit, operator retest, closure table, release proposal).

You are the arbiter (Fable 5.2 at high); choose the model and effort for each delegated task from the table in
the handoff (Opus 5.6 and Sonnet 5.6 since session 7), and give implementation from a written spec and long
tuning loops to Opus agents instead of running them yourself. What worked in sessions 7 to 9: reviewers and
diagnoses run while implementers build; every agent writes its tables to a file under
`<lib>/runs/fix/adhoc/<session>/` and returns ten lines; an implementer gets at most two turns and its own
worktree (cut from a stale commit: its first command is `git reset --hard <head of the branch>`); the
implementers do not edit SKILL.md, they hand the exact strings to the arbiter, who writes the skill (plugin
copy, then `scripts/sync-skill.sh`); one run of the CLI at a time on the machine, through the lock directory;
an agent's report is checked against the pages before it is believed, and its total row is copied, never a
subtotal; a reviewer who feeds a rule made-up inputs finds what the samples cannot, so every new rule gets such
a review, and a rule that removes ink needs three turns of it; a change of the skill is tested with an operator
before it is called done. After a restart of the app an agent that was out has stopped without a report:
resume it by message. Never build in the main checkout while a ring runs (the ring uses its binary); copy each
ring's binary to `adhoc/<session>/bin/<name>/`. Read `date` before writing a time into the ledger or the
handoff. At the end, finished or not, update docs/remediation/HANDOFF.md (the closure table, the session log,
the measured costs) and rewrite docs/remediation/RESUME.md for the next session.

## Constraints

Never run the full debug test suite (use scripts/test.sh fast and filtered runs). Do not fetch anything from
OneDrive without asking. Do not run simpson.1968 beside any other run of the tool (torrell.2015 and
pellegrino.1988 are heavy too: no agent runs them beside another agent's runs). Nothing under `<lib>/runs/v110/`
is changed or deleted. Do not push, tag or release without asking me.

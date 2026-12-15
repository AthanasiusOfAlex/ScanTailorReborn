# Resume: session 5 of the remediation (layout rulings and placement), after the end of session 4

The findings of the v1.1.0 stress test ([../testing/FINDINGS.md](../testing/FINDINGS.md)) are being remedied in
twelve sessions. Sessions 0 to 4 are done; **session 5 is next**. The plan, the rulings, the rules and the state
are in [HANDOFF.md](HANDOFF.md). This is the only resume prompt.

## Where things stand

- **The branch `fix/v110-findings`** (cut from `main` at `2b50a9c`) holds session 4 and is not pushed and not
  merged. `main` is at release v1.1.1. **The user decided on 2026-12-15: the release v1.1.2 (session 4 with
  JBIG2, and session 5) is made after session 5**, not before; ask again at the end of session 5 before
  anything is merged, pushed or tagged.
- **Session 4 did:** marginal print that looks like type is kept (number and label columns, side notes, marginal
  references: A2 12 of 13 checks, A3 26 of 27); the book's marginalia zones are learnt and written to the
  manifest; widths and scale are judged on the text block without marginal print (`textBlockBox`,
  `marginaliaBoxes` in the plan); only the spine of a crease is erased and the page is listed (`crease`); the
  page images are lossless JBIG2 (files about 40 % of their size, pixel-identical). Run `fix-s4b` (rings 1 to 3
  on `ad15309`): no check that passed fails, the controls are unchanged; six reviewers saw 46 pages better, 20
  with a speck kept in the margin, none worse.
- **The dewarp no longer moves print beyond the traced lines** (`36d45fe`; pilsner.2006 p3 had its contents
  numbers 1.8 lines above their entries; they are level within 4 px now). Rings 1 to 3 ran on it as `fix-s4c`,
  **the state after session 4**: no check goes from pass to fail against `fix-s4b`, and three reviewers saw 9
  pages better, 4 with junk, none with print lost. **Left over: 12 loss checks are "stale"** on the pages whose
  cleaned image moved (pilsner.2006 p3, 4, 15, 16; flannery.2001 p1; long.2015 p4; vermeersch.1932 p3; C1 on 11
  pages of simpson.1968): rebuild their targets first, so that the harness covers them again.
- **What session 4 leaves to session 5:** a page with marginal print is still centred on block plus print, so a
  kept speck moves the text sideways (gury.1866 p14 by 0.41 in to the left edge; hofstadter.1970 p7, p11 by
  0.34 in; the list is in the session 4 log) and pages with notes on one side sit off-centre (liguori.1905
  0.27 in). Centring on `textBlockBox` is R8 and comes first. The guard's "box wide" is a false alarm on pages
  with side notes until "typical" is taken from the text block.
- **Silent losses known and open:** gutter-spread p10 (the first letter of every line at the cut of the split);
  long.2015 p1, p6, vermeersch.1932 p5, hofstadter.1970 p6, vasquez.1631 p12, p13, anscombe.1963 p11 (before
  the box, session 9).
- What worked in session 4 and should be repeated: targets before the fix; a calibration on labelled data before
  the rule (it overturned the arbiter's first rule); a read-only diagnosis of failing checks before tuning (43
  of 48 were the check tool's own); six page reviewers from one brief (`<lib>/runs/fix/sheets/s4/EYE-BRIEF.md`),
  and a tracer for the one defect they found.

## To continue

Start a fresh session in `~/Claude/Projects/ScanTailorReborn` with **model Fable 5.2, effort high**, and paste:

---

We are remedying the findings of the v1.1.0 stress test. Read docs/remediation/HANDOFF.md: the top, "How the work
is organized", "Session 5: layout rulings (R8 layout, R3, R4, R7) and placement (2.4)", "Practical notes",
"Standing constraints" and the log of session 4 with its open points; read rulings R1, R3, R4, R7 and R8 and
section 2.4 of docs/testing/FINDINGS.md, and the cases in `<lib>/runs/v110/review/RULINGS.md`. Then run session 5
as the handoff describes it, following "The loop of every session" and the budget rules:

1. First what session 4 left: new targets for the 12 stale loss checks (docs/remediation/RESUME.md and open
   point 1 of the session 4 log), seen to pass on `fix-s4c`. Then R8: centre and frame each page on its text block (`textBlockBox`),
   with side margins sized for the book's marginalia zones, the same on both sides, and the guard's "typical"
   from the text block. Write the failing assertions first: the pages whose text a kept speck moves sideways
   (session 4 log) and the pages with notes on one side. Show me lugo.1893 and liguori.1905, before and after,
   before fixing the numbers.
2. R3, R4, R7, R1 and what is left of 2.4, each with its assertion first.
3. Rings 1, 2 and 3 as run id fix-s5 (`scripts/corpus/ring.sh`; simpson.1968 runs last in ring 3 and alone),
   compared with v110 and `fix-s4c`: the R3, R4, R7 and R8 cases match the sources by
   measurement, no entry that passed fails, the controls stay clean. Have a read-only agent diagnose every check
   that still fails before tuning. Every page whose box or placement changed is looked at (contact sheets to
   page reviewers).
4. An independent review of the diff, the documents (PIPELINE §13-14, README, skill) where behaviour changed, and
   one commit per fix on the branch fix/v110-findings.

You are the arbiter (Fable 5.2 at high); choose the model and effort for each delegated task from the table in the
handoff, and give implementation from a written spec and long tuning loops to Opus agents instead of running them
yourself. Never build while a ring runs. At the end, finished or not, update docs/remediation/HANDOFF.md (the
closure table, the session log, the measured costs) and rewrite docs/remediation/RESUME.md for the next session.

Never run the full debug test suite (use scripts/test.sh fast and filtered runs). Do not fetch anything from
OneDrive without asking. Do not run simpson.1968 beside any other run of the tool. Do not push, tag or release
without asking me.

---

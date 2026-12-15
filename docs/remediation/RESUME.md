# Resume: session 4 of the remediation (number and label columns, side notes, the marginalia model)

The findings of the v1.1.0 stress test ([../testing/FINDINGS.md](../testing/FINDINGS.md)) are being remedied in
twelve sessions. Sessions 0 to 3 are done; **session 4 is next**. The plan, the rulings, the rules and the state
are in [HANDOFF.md](HANDOFF.md). This is the only resume prompt.

## Where things stand

- Branch `fix/v110-findings`; nothing pushed. Session 3 moved the content boxes for the first time: the strip at
  the cut of a split scan is clustered with the page (C1), headers and folios in the outer edge strip are kept
  (A1), each glyph belongs to the cluster it is connected to (A4), the pass-2 width trim drops no text, and a box
  larger than the canvas gets a canvas of its own. Six reviewers saw about 60 pages better and one worse
  (torrell.2015 p7, one more line at the head on a camera page; C4, session 6).
- **Release v1.1.1:** the user answered "Prepare v1.1.1" on 2026-12-15. The CHANGELOG section and the plugin
  version are committed on the branch ("Release v1.1.1"). Whether it was merged into `main`, pushed and tagged is
  in the header of the handoff; if not, those steps still need the user's word. Changes after that commit belong
  to a new "Unreleased" section of the CHANGELOG.
- Run `fix-s3b` (rings 1 to 3, the committed binary) is the state after session 3: `<lib>/runs/fix-s3b/` with
  `check-losses.ring-2.json`, `check-losses.ring-3.json`, `page-ink.ring-*.json` and `warned.json`. Compare
  session 4 with `v110` and with `fix-s3b`. `fix-s3` is the run the six reviewers saw (two small commits older);
  the 26 pages that differ between the two were looked at by two more reviewers (2 better, none worse).
  In `fix-s3b` nothing is worse than v1.1.0, the controls pass, C1 fails only on torrell.2015 p7 and A1 only on
  pilsner.2006 p15, p16 (session 4), torrell.2015 p4 and pellegrino.1988 p30 (session 6).
- A worktree of session 3 is left at `.claude/worktrees/agent-a320cd90129554e0d` (branch `s3-trim-canvas`); its
  two commits are on the branch as `2ad5b9c` and `37b54ee`. It can be removed with the user's word.
- The check list has 39 more ink checks since session 3 (`Tests/Corpus/claim-boxes.s3.json`); a session that
  fixes A2 and A3 (13 manual checks of A2, 24 of A3) should give them targets the same way first.
- Open points of session 3 that belong to the detector and should be taken first in session 4, because they are
  silent: letters joined to a crease in the gutter strip are erased with it (erase only the spine of the crease);
  see "Open points" at the end of the session 3 log.
- What worked in session 3 and should be repeated: the arbiter designs from the manifests and writes a spec;
  two Opus 5.5 · high implementers work test first (one in a worktree, cut from a named commit); a read-only
  Opus 5.5 · high agent diagnoses failing checks before anything is tuned (most failures were junk in the
  targets, not losses); six Opus 5.5 · medium reviewers look at the changed pages from one shared brief
  (`<lib>/runs/fix/sheets/s3/EYE-BRIEF.md`).

## To continue

Start a fresh session in `~/Claude/Projects/ScanTailorReborn` with **model Fable 5.2, effort high**, and paste:

---

We are remedying the findings of the v1.1.0 stress test. Read docs/remediation/HANDOFF.md: the top, "How the work
is organized", "Session 4: fix 5, part 1 (number and label columns, side notes)", "Practical notes", "Standing
constraints" and the log of session 3 with its open points; read the sections on A2 and A3 in 1.4 of
docs/testing/FINDINGS.md and ruling R8. If the header of the handoff says the release v1.1.1 is still not
merged, pushed and tagged, ask me about it first. Then run session 4 as the handoff describes it, following "The loop of every session" and the budget
rules:

1. First the silent open point of session 3: letters joined to a crease in the gutter strip are erased with the
   crease (gutter-spread p12, simpson.1968 p9, 13, 16); erase only the spine of the crease, or warn. Then fix 5,
   part 1: number and label columns and line starts (A2), side notes, marginal references and signature marks
   (A3), and the book-level marginalia model of R8 that replaces the `isolatedColumn` and `marginOutlier` rules.
   Give the manual checks of A2 and A3 their targets first and see them fail on v110; write each failing
   assertion first (a synthetic bitmap, and the corpus entries of the cause).
2. Rings 1, 2 and 3 as run id fix-s4 (`scripts/corpus/ring.sh`; simpson.1968 runs last in ring 3 and alone),
   compared with v110 and fix-s3b: the A2 and A3 entries pass, no entry that passed fails, the controls stay
   clean. Have a read-only agent diagnose every check that still fails before tuning. Every page whose box or
   placement changed is looked at (contact sheets to page reviewers).
3. An independent review of the diff, the documents (PIPELINE, README, skill) where behaviour changed, and one
   commit per fix on the branch fix/v110-findings.

You are the arbiter (Fable 5.2 at high); choose the model and effort for each delegated task from the table in the
handoff, and give implementation from a written spec and long tuning loops to Opus agents instead of running them
yourself. Never build while a ring runs. At the end, finished or not, update docs/remediation/HANDOFF.md (the
closure table, the session log, the measured costs) and rewrite docs/remediation/RESUME.md for the next session.

Never run the full debug test suite (use scripts/test.sh fast and filtered runs). Do not fetch anything from
OneDrive without asking. Do not run simpson.1968 beside any other run of the tool. Do not push, tag or release
without asking me.

---

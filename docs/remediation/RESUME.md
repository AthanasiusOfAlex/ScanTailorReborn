# Resume: session 3 of the remediation (gutter strip, edge strip, A4, width trim, canvas)

The findings of the v1.1.0 stress test ([../testing/FINDINGS.md](../testing/FINDINGS.md)) are being remedied in
twelve sessions. Sessions 0 to 2 are done; **session 3 is next**. The plan, the rulings, the rules and the state
are in [HANDOFF.md](HANDOFF.md). This is the only resume prompt.

## Where things stand

- Branch `fix/v110-findings`; nothing pushed. Session 1: the corpus harness and fix 1 (small marks inside the box
  are drawn, marks at a line end hang in the margin, every rejected cluster carries its reason). Session 2: the
  loss guard (nine kinds of reason in "Pages to check", from `layoutPlan.rejectedClusters` and the placement) and
  R9 (the confidence terms apart, without floors; singer.1994 p14 unflagged).
- The layout of every corpus page is still identical to v1.1.0's: sessions 1 and 2 changed what is drawn inside
  the box and what is warned, not the box. **Session 3 is the first that moves boxes**, so `flags-diff.py` and
  `manifest-diff.py` will show changed pages, and each changed page needs a look.
- Run `fix-s2` (rings 1 and 2) is the state after session 2: `<lib>/runs/fix-s2/` with `check-losses.ring-2.json`,
  `page-ink.ring-2.json` and `warned.json`. Ring 3 was last run as `fix-s1b`. Compare session 3 with `v110` and
  with `fix-s2` (ring 3: with `fix-s1b`).
- The guard gives session 3 its assertions for free: after fix 3 the kind `gutter` should be gone from the C1
  pages, after fix 4 the kind `outside` from the A1 pages (flannery.2001 p5, p7, p9, p15), after the width trim
  the kind `trim` from SLE.2 p1, gury.1866 p9, miranda.2014.01 p4 and belmans.1979 p1, after the canvas invariant
  the kind `overflow` from belmans.1979 p27. `scripts/corpus/warned.py <run-id>` counts the flagged and silent
  pages of the loss list.
- The weekly limit for Fable stood at 90 % at the end of session 2 and resets on 2026-12-16 at 03:00 local time:
  read the usage first; if that limit is still near its end, say so (the arbiter can run on Opus 5.5).

## To continue

Start a fresh session in `~/Claude/Projects/ScanTailorReborn` with **model Fable 5.2, effort high**, and paste:

---

We are remedying the findings of the v1.1.0 stress test. Read docs/remediation/HANDOFF.md: the top, "How the work
is organized", "Session 3: fixes 3 and 4, A4, the width trim, the canvas", "Practical notes", "Standing
constraints" and the logs of sessions 1 and 2 (their open points feed this session); read sections 1.3 and 1.4 (C1,
A1, A4, C3) of docs/testing/FINDINGS.md. Then run session 3 as the handoff describes it, following "The loop of
every session" and the budget rules:

1. Fix 3 (C1): in the split-edge strip erase only what is identified as crease or shadow; glyph-sized components
   that continue a retained line stay and set the box. Fix 4 (A1): a cluster in the outer edge strip that passes
   the header and folio test is kept. A4: each glyph goes to the coarse cluster it is connected to. The pass-2
   width trim never drops a text line. The canvas invariant: a retained box is never cut at the canvas edge.
   Write each failing assertion first (a synthetic bitmap, and the corpus entries of the cause; give the entries
   with manual checks their targets first and see them fail on v110).
2. Rings 1, 2 and 3 as run id fix-s3 (`scripts/corpus/ring.sh`; simpson.1968 runs last in ring 3 and alone),
   compared with v110, fix-s2 and fix-s1b: the C1, A1 and A4 entries pass, no entry that passed fails, the
   controls stay clean, and the guard's kinds `gutter`, `outside`, `trim` and `overflow` leave the pages these
   fixes repair. Every page whose box or placement changed is looked at (contact sheets to page reviewers).
3. An independent review of the diff, the documents (PIPELINE, README, skill) where behaviour changed, and one
   commit per fix on the branch fix/v110-findings. Then ask me about a release v1.1.1.

You are the arbiter (Fable 5.2 at high); choose the model and effort for each delegated task from the table in the
handoff, and give long tuning loops on the manifests to an Opus agent instead of running them yourself. Never
build while a ring runs. At the end, finished or not, update docs/remediation/HANDOFF.md (the closure table, the
session log, the measured costs) and rewrite docs/remediation/RESUME.md for the next session.

Never run the full debug test suite (use scripts/test.sh fast and filtered runs). Do not fetch anything from
OneDrive without asking. Do not run simpson.1968 beside any other run of the tool. Do not push, tag or release
without asking me.

---

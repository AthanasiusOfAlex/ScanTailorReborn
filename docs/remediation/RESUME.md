# Resume: session 2 of the remediation (the warnings, and R9)

The findings of the v1.1.0 stress test ([../testing/FINDINGS.md](../testing/FINDINGS.md)) are being remedied in
twelve sessions. Sessions 0 and 1 are done; **session 2 is next**. The plan, the rulings, the rules and the state
are in [HANDOFF.md](HANDOFF.md). This is the only resume prompt.

## Where things stand

- Branch `fix/v110-findings`; nothing pushed. Session 1 committed the corpus harness (`scripts/corpus/`,
  `Tests/Corpus/confirmed-losses.v110.json`) and fix 1: small marks inside the content box are drawn again, marks
  at a line end hang in the margin, and every rejected cluster carries its reason. The layout of every corpus page
  is identical to v1.1.0's. 72 of the 78 B1 page checks pass; the six others are listed in the closure table.
- Run `fix-s1b` (rings 1 to 3) is the state after fix 1: `<lib>/runs/fix-s1b/` with `check-losses.ring-N.json`
  and `page-ink.ring-N.json` for rings 2 and 3. Compare session 2 against it as well as against `v110`.
- The weekly limit for Fable stood at 86 % at the end of session 1 and resets on 2026-12-16 at 03:00 local time:
  read the usage first, and if that limit is still near its end, say so and run the arbiter on Opus 5.5.
- Session 2 makes the tool warn: low confidence and "Pages to check" must look at lost content (78 silent pages),
  and the false flag on singer.1994 p14 must go (R9).

## To continue

Start a fresh session in `~/Claude/Projects/ScanTailorReborn` with **model Fable 5.2, effort high**, and paste:

---

We are remedying the findings of the v1.1.0 stress test. Read docs/remediation/HANDOFF.md: the top, "How the work
is organized", "Session 2: fix 2 (the warnings), and R9", "Practical notes", "Standing constraints" and the log of
session 1 (its open points feed the guard); read sections 1.6 and 1.7 of docs/testing/FINDINGS.md. Then run
session 2 as the handoff describes it, following "The loop of every session" and the budget rules:

1. Fix 2: a guard that looks at what the page loses (ink of the cleaned page that is not drawn: rejected clusters
   larger than a speck outside the box, a box cut by the canvas or by the pass-2 trim, a hanging mark off the
   canvas, ink erased inside the box) and puts the page into "Pages to check" with the reason. Write the failing
   assertions first; the reasons of the rejected clusters are in `layoutPlan.rejectedClusters`.
2. R9: singer.1994 p14 must come out unflagged (the skew term on a two-column index page).
3. Rings 1 and 2 as run id fix-s2 (`scripts/corpus/ring.sh`), compared with v110 and with fix-s1b: the silent pages
   of the loss list become warned pages, and the controls do not start to warn. Then the changed flags looked at,
   an independent review of the diff, and a commit on the branch fix/v110-findings.

You are the arbiter (Fable 5.2 at high); choose the model and effort for each delegated task from the table in the
handoff. Never build while a ring runs. At the end, finished or not, update docs/remediation/HANDOFF.md (the
closure table, the session log, the measured costs) and rewrite docs/remediation/RESUME.md for the next session.

Never run the full debug test suite (use scripts/test.sh fast and filtered runs). Do not fetch anything from
OneDrive without asking. Do not run simpson.1968 beside any other run of the tool. Do not push, tag or release
without asking me.

---

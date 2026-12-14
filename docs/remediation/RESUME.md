# Resume: session 1 of the remediation (the harness, and fix 1)

The findings of the v1.1.0 stress test ([../testing/FINDINGS.md](../testing/FINDINGS.md)) are being remedied in
twelve sessions. Session 0 (setup) is done; **session 1 is next**. The plan, the rulings, the rules and the state
are in [HANDOFF.md](HANDOFF.md). This is the only resume prompt.

## Where things stand

- Branch `fix/v110-findings`; nothing pushed. No code has been changed yet.
- Session 1 builds the check harness for the corpus and fixes the largest cause: small marks erased inside the text
  block (B1, 73 pages, 53 of them silent).

## To continue

Start a fresh session in `~/Claude/Projects/ScanTailorReborn` with **model Fable 5.2, effort high**, and paste:

---

We are remedying the findings of the v1.1.0 stress test. Read docs/remediation/HANDOFF.md down to the end of
"Session 1: the harness, and fix 1", then its "Practical notes" and "Standing constraints"; read section 1.3 and
the B1 part of section 1.4 of docs/testing/FINDINGS.md. Then run session 1 as the handoff describes it, following
"The loop of every session" and the budget rules:

1. The harness: scripts/corpus/check-losses.py and scripts/corpus/ring.sh, the list of known losses as
   Tests/Corpus/confirmed-losses.v110.json, the three rings documented in docs/DEVELOPMENT.md. Prove the checker on
   the baseline run v110 before you rely on it.
2. Fix 1: a reason for every rejected cluster, a render that erases inside the content box only what a rule has
   identified as not print, and marks at a line end that join their line. Write the failing assertions first.
3. Rings 1 and 2, the changed pages looked at, an independent review of the diff, then commit on the branch
   fix/v110-findings.

You are the arbiter (Fable 5.2 at high); choose the model and effort for each delegated task from the table in the
handoff. At the end, finished or not, update docs/remediation/HANDOFF.md (the closure table, the session log, the
measured costs) and rewrite docs/remediation/RESUME.md for the next session.

Never run the full debug test suite (use scripts/test.sh fast and filtered runs). Do not fetch anything from
OneDrive without asking. Do not run simpson.1968 beside any other run of the tool. Do not push, tag or release
without asking me.

---

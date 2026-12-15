# Resume: session 5, second part (checking the layout rulings), after session 5 stopped on the budget

The findings of the v1.1.0 stress test ([../testing/FINDINGS.md](../testing/FINDINGS.md)) are being remedied in
twelve sessions. Sessions 0 to 4 are done. **Session 5 is built and committed but not closed.** The plan, the
rulings, the rules and the state are in [HANDOFF.md](HANDOFF.md). This is the only resume prompt.

## Where things stand

- **The branch `fix/v110-findings`** holds sessions 4 and 5 and is not pushed and not merged. `main` is at
  release v1.1.1. **The user decided on 2026-12-15: the release v1.1.2 is made after session 5.** Session 5 is
  not closed, so ask about the release only when this part is done, and before anything is merged, pushed or
  tagged.
- **Session 5 as built** (commits `55d2e72`, `4335bf9`, `ccfd59c`, `a5c35cc`, `626908e`; session log in the
  handoff): the loss check finds its targets again where the cleaned page moved; each page is centred and framed
  on its text block, with side margins for the book's marginalia zones (R8); a page that is not full keeps its
  drop from the head (R3, R4); an outlier that fits takes the book's page, another a page fitted to its content
  (R7); the default margins are pinned (R1). An independent review found five points, all fixed (`a5c35cc`).
  The documents (PIPELINE §8, §12 to §14, README, skill, CHANGELOG) follow.
- **Measured on run `fix-s5`** (before the review fixes): all 37 placement cases pass
  (`scripts/corpus/check-placement.py check <run-id>`), the loss checks are the same as on `fix-s4c` entry by
  entry, rings 1 and 3 are ok, ring 2 reports CHECK only because the control cajetan-ii-ii-64-7 p2 is listed.
- **Run `fix-s5b`** (on `a5c35cc`, rings 1 to 3) was started at 18:50 on 2026-12-15 and **has not been read**:
  `<lib>/runs/fix/adhoc/s5/ring{1,2,3}.s5b.out`, the last line of each is `ringN exit S`. If a ring is missing
  or broken, run it again (`scripts/corpus/ring.sh N fix-s5b`; simpson.1968 last in ring 3 and alone).
- **Not done:** no page of session 5 has been looked at by a reviewer. The brief for the reviewers is written:
  `<lib>/runs/fix/sheets/s5/EYE-BRIEF.md` (it compares `fix-s5b` with `fix-s4c`).
- **Open, with the diagnosis in the handoff:** the control cajetan-ii-ii-64-7 p2 (its text block swallows the
  left side notes; two cures named, neither done); seven red placement cases for what is left of 2.4 (blocks
  that touch the head or foot, the singer.1994 flaps), with the rules F1 and F2 proposed for them.

## What to do

Run the second part of session 5 as the handoff describes it ("The loop of every session", the budget rules,
and the lessons at the end of the session 5 log: the arbiter reads little, agents write tables to files).

1. Read `fix-s5b`: the ring results, `check-placement.py check fix-s5b` (37 cases must pass; the last 7 are red
   until F1 and F2), the loss checks against `fix-s4c` (`<lib>/runs/fix/adhoc/s5-stale/fix-s4c.ring-{2,3}.json`),
   `flags-diff.py` from `fix-s4c` and from `fix-s5` (count the new line "box N in wide, its text block M in").
2. F1 and F2 (handoff, end of the session 5 log), from the written rules, by an Opus agent; the seven cases turn
   green, no other case turns red. Decide on the cajetan control: cure it (the two cures together, with a probe
   for tables and boxed text) or record it as a known regression of a control. Ask me if in doubt.
3. Rings 1 to 3 once more as `fix-s5c` if the code changed, compared with v110, `fix-s4c` and `fix-s5b`.
4. The page reviewers (Opus 5.5 · medium, at most 6 per wave, from the brief; point it at the last run): every
   page whose box or placement changed, the R3, R4, R7 and R8 cases against the source scans, the controls,
   long.2015 (a narrower frame), hofstadter.1970 p3, p7, p11, vasquez.1614 p5, p7, p10, timmermann.2015,
   cajetan. A read-only agent diagnoses whatever they find before anything is tuned.
5. Filtered debug runs of the touched suites, an independent review of what changed since `626908e`, the
   documents where behaviour changed, one commit per fix.
6. Close session 5 in the handoff (closure table, session log, measured costs), rewrite this file for session 6
   (fix 6: desk mask, perspective, camera margins, blank pruning, scope and covers), and ask me about the
   release v1.1.2.

You are the arbiter (Fable 5.2 at high); choose the model and effort for each delegated task from the table in
the handoff, and give implementation from a written spec and long tuning loops to Opus agents instead of running
them yourself. Never build while a ring runs. At the end, finished or not, update
docs/remediation/HANDOFF.md (the closure table, the session log, the measured costs) and rewrite
docs/remediation/RESUME.md for the next session.

## Constraints

Never run the full debug test suite (use scripts/test.sh fast and filtered runs). Do not fetch anything from
OneDrive without asking. Do not run simpson.1968 beside any other run of the tool. Nothing under
`<lib>/runs/v110/` is changed or deleted. Do not push, tag or release without asking me.

# Resume: session 6 (fix 6: desk mask, perspective, camera margins, blank pruning, scope and covers)

The findings of the v1.1.0 stress test ([../testing/FINDINGS.md](../testing/FINDINGS.md)) are being remedied in
twelve sessions. **Sessions 0 to 5 are done.** The plan, the rulings, the rules and the state are in
[HANDOFF.md](HANDOFF.md). This is the only resume prompt.

## Where things stand

- **Release v1.1.2 was made on 2026-12-17** on the user's word: sessions 4 and 5 are on `main`, pushed, tagged
  `v1.1.2` (on `14d3b8d`), and the Homebrew tap delivers it. The branch `fix/v110-findings` was merged and
  deleted: **cut it again from `main`** before the first commit. The update of the installed plugin is the
  user's (two commands, in the handoff's header); ask whether it was done only if the skill text matters to the
  session. Nothing more is pushed, merged or tagged without the user's word.
- **Session 5 as closed** (session log in the handoff, two entries): each page is centred and framed on its
  text block, with side margins for the book's marginal print (R8); a page that is not full keeps its drop
  from the head, in books whose heads agree within 0.20 in (R3, R4); outlier pages are fitted (R7); the margins
  are pinned (R1); a box pushed in keeps 0.05 in from every edge within the configured margins (F1), floating
  pages stand at the frame's edge (F2), a page whose indent set its text block is placed by its line ends (N1),
  a registration that contradicts the scan is refused (N3), a title page is placed by its box (N4); printed
  vertical rules are erased for the clustering only, which cured the control cajetan-ii-ii-64-7. Every sample
  was looked at by page reviewers; no print was lost by the session.
- **The last run is `fix-s5d`** (rings 1 to 3 on the closing code): the handoff's log gives its numbers. The
  checks to repeat on any new run: `scripts/corpus/ring.sh N <run-id>` (1, 2, 3; simpson.1968 is last in ring 3
  and runs alone), `python3 scripts/corpus/check-placement.py check <run-id>` (52 cases; one is red, the R8 case
  of vasquez.1631 for p12), the loss checks against `<lib>/runs/fix-s5d/check-losses.ring-{2,3}.json`,
  `flags-diff.py` from `fix-s5d`.
- **Known and left by session 5, for this session** (the handoff's plan of session 6 has them with numbers):
  vasquez.1631 finds its column rule on some pages only, so its text blocks have two widths and p4, p13 stand
  off the column (this is the price of the cajetan cure, taken by the arbiter, put to the user and released with
  v1.1.2; the cure is `2447f98` with `b80da46` on top); gury.1866 p13 and five more clusters that
  touch the bitmap border; singer.1994 p5, an empty endpaper that is not pruned; print missing since v1.1.0 on
  torrell.2015 p1, p11, p12 and pellegrino.1988 p4.
- **Left over on disk, removable on the user's word:** the worktrees `.claude/worktrees/agent-aadf0aaafd4c2102e`
  (branch `feature/jbig2`) and `.claude/worktrees/agent-a5fde054fe6fccf9b` (branch
  `worktree-agent-a5fde054fe6fccf9b`, squashed into `2447f98`); the dev runs `<lib>/runs/dev-s5c`, `dev-s5d`,
  `dev-s5e`, `dev-caj`, `dev-caj2`.

## What to do

Run session 6 as the handoff describes it ("Session 6: fix 6 and what belongs with it", "The loop of every
session", the budget rules, and the lessons at the end of both session 5 entries).

1. Read the handoff's header, the rulings R5 and R6, the plan of session 6 and the closure rows C2 to C6, R5,
   R6; not the whole log. Read the usage limits and write the reading into the ledger
   (`<lib>/runs/fix/STATUS.md`).
2. Red first: the corpus entries of C2 (vasquez.1614 scan 14, vasquez.1631 p2, p5), C3 (pellegrino.1988), C4
   (torrell.2015 p5, p7, p11, p12; simpson.1968, entry 114), C5, C6 (SLE.2 scan 16), and a Swift test on a
   synthetic bitmap for each stage.
3. The trace of pellegrino.1988's perspective step is open (the report did not do it): a read-only Opus agent
   first, then the fix.
4. `--scope` (R5, R6): `cover-to-cover` equals `--no-auto-prune --cover-handling keep`; covers are dropped by
   default and drawn whole in cover to cover; blank pages come out truly blank. Every new flag goes into
   `usageText`, the README and the skill together; in `parseProcessOptions` every `case` advances `i`.
5. The items left by session 5 (above), where they belong to detection on camera pages and scan edges.
6. Rings 1 to 3, the page reviewers on every page whose box, placement or page count changed, a read-only
   diagnosis before anything is tuned, an independent review of the diff, the documents, one commit per fix.
7. Close session 6 in the handoff (closure table, session log, measured costs) and rewrite this file for
   session 7 (fix 7: the skill text and the tool leads of 3.4).

You are the arbiter (Fable 5.2 at high); choose the model and effort for each delegated task from the table in
the handoff, and give implementation from a written spec and long tuning loops to Opus agents instead of running
them yourself. What worked in session 5's second part: reviewers and diagnoses run while implementers build;
every agent writes its tables to a file under `<lib>/runs/fix/adhoc/<session>/` and returns ten lines; a
read-only diagnosis simulates a rule over the manifests of every sample before anyone builds it; an implementer
gets at most two turns; an implementer that must work beside another gets its own worktree and its own copy of
`run-sample.sh` and `env.sh` pointing at its binary. Never build while a ring runs. At the end, finished or not,
update docs/remediation/HANDOFF.md (the closure table, the session log, the measured costs) and rewrite
docs/remediation/RESUME.md for the next session.

## Constraints

Never run the full debug test suite (use scripts/test.sh fast and filtered runs). Do not fetch anything from
OneDrive without asking. Do not run simpson.1968 beside any other run of the tool (torrell.2015 and
pellegrino.1988 are heavy too: no agent runs them beside another agent's runs). Nothing under `<lib>/runs/v110/`
is changed or deleted. Do not push, tag or release without asking me.

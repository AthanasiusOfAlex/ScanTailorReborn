# Resume: session 7 (fix 7: the skill text, the tool leads of 3.4, a small retest)

The findings of the v1.1.0 stress test ([../testing/FINDINGS.md](../testing/FINDINGS.md)) are being remedied in
twelve sessions. **Sessions 0 to 6 are done.** The plan, the rulings, the rules and the state are in
[HANDOFF.md](HANDOFF.md). This is the only resume prompt.

## Where things stand

- **Release v1.1.3 was made on 2026-12-17** on the user's word: session 6 is on `main`, pushed, tagged
  `v1.1.3` (on `545aa94`), and the Homebrew tap delivers it. The branch `fix/v110-findings` was merged and
  deleted: **cut it again from `main`** before the first commit. The installed plugin is left to the user
  (closure row 3.3 has the commands). Nothing more is pushed, merged or tagged without the user's word.
- **Session 6 as closed** (session log in the handoff): the desk mask refuses to flood a page of type (C2); a
  flat copy with a black surround is not a camera photo, so pellegrino.1988 has one page size (C3); on camera
  pages head and foot paragraphs join the body (C4); `--scope substantive|cover-to-cover` and `--cover-handling
  keep|sheets|auto`, covers left out by default and drawn whole when kept (R5, R6, C5); a page with a line of
  glyphs, a picture, a small folio or a rule is not blank, a kept blank page has no black pixel (C6); strokes
  that hug the bitmap border no longer set the box; every page left out is listed on stdout and by `inspect`.
  Seven page reviews over two runs found no page worse; two independent reviews of the diff were fixed.
- **The last run is `fix-s6c`** (rings 1 to 3 and the variants on the closing code): the handoff's log gives
  its numbers. The checks to repeat on any new run: `scripts/corpus/ring.sh N <run-id>` (1, 2, 3; simpson.1968
  is last in ring 3 and runs alone), or all of it at once with `<lib>/runs/fix/adhoc/s6/rings.sh <run-id>`
  (copy it and `COMMON.md` to `adhoc/s7/` first); `/opt/homebrew/bin/python3.14
  scripts/corpus/check-detection.py check <run-id>` (123 cases, five red: the handoff's log names them);
  `python3 scripts/corpus/check-placement.py check <run-id>` (52 cases, one red: vasquez.1631 p12); the loss
  checks against `<lib>/runs/fix-s6c/check-losses.ring-{2,3}.json`; `flags-diff.py` from `fix-s6c`.
- **Known and left by session 6** (each is in the handoff, in the plan of the session it belongs to): for this
  session, the false alarms in "Pages to check" and the new messages the skill must teach; for session 9, how
  covers are drawn, the junk let in by the desk-mask fix, vasquez.1631's column rule and edge stroke; for
  session 10, torrell.2015 p9, p12 and scan 1, keenan.1993 p1, simpson.1968 p14.
- **The disk was cleared on 2026-12-18** on the user's word (worktrees, dev runs, `fix-s6a`, `fix-s6b`): 16 GB
  were free afterwards. A second clearing the same day removed every superseded `fix-s1`…`fix-s5c` run, the
  `-dev` and `jbig2-*` runs, and the caches of `fix-s6c` and `dev-audit`: the library is 14 GB, the disk had
  90 GB free. Only `fix-s6c`, `fix-s5d` (cache kept: the `ref` of `check-detection.py`), `dev-audit`,
  `<lib>/runs/v110` and `<lib>/runs/fix/` remain. Ask the user before the retest fills the disk.

## What to do

Run session 7 as the handoff describes it ("Session 7: fix 7 (the skill text) and the tool leads of 3.4", "The
loop of every session", the budget rules, and the lessons at the end of the session 6 entry).

1. Read the handoff's header, the plan of session 7 with its "From session 6" items, the closure rows 3.2, 3.3
   and 3.4, and FINDINGS 3.2 and 3.4; not the whole log. Read the usage limits and write the reading into the
   ledger (`<lib>/runs/fix/STATUS.md`).
2. The skill: rewrite it for problems 1 to 13 of FINDINGS 3.2, first of all 1 to 4 (at what resolution to look,
   and against the source; check the rendered PDF page by page; unflagged pages lose text too; after any change
   of a box or a split look at every page again). Explain every message of "Pages to check" and "Pages left
   out" as the tool prints them now (take the strings from `PageReview.swift` and the README's table, not from
   memory). Keep sections 7 and 8. Edit the plugin copy of SKILL.md, then run `scripts/sync-skill.sh`. An Opus
   5.5 · high agent drafts; you edit.
3. The tool leads of 3.4: the render run writes a manifest; the adjustments report counts a `drop` once and
   lists book options; a message when a hand-made box changes the page size of the book; an `erase` key for
   stamps and handwriting. Red first: a Swift test for each. Every new flag or key goes into `usageText`, the
   README and the skill together; in `parseProcessOptions` every `case` advances `i`; new manifest and
   configuration fields decode with `decodeIfPresent`.
4. The false alarms listed in the plan: a read-only diagnosis first (which of them a rule cures without hiding
   a true warning on any sample), then the cure or a sentence in the skill.
5. "Releasing" in the documents gives both ways of updating the installed plugin (closure row 3.3).
6. Rings 1 to 3 if any code changed; page reviewers on every page whose box, placement or page count changed;
   an independent review of the diff; one commit per fix. Run `scripts/test.sh fast` after every merge of an
   agent's commits, not only at the end.
7. The small retest: four operators (Sonnet 5.5 · medium) on long.2015, torrell.2015, miranda.2014.01,
   anscombe.1963 with the new skill; two graders (Opus 5.5 · high). The briefs of the campaign are in
   `<lib>/tools/GRADE-BRIEF.md` and `<lib>/runs/v110/agent/`. Operators run the tool: one at a time behind the
   lock, torrell.2015 never beside another run. Exit: operators open unflagged pages at reading resolution, and
   no operator causes a new loss.
8. Close session 7 in the handoff (closure table, session log, measured costs) and rewrite this file for
   session 8 (fix 8: the text layer; release checkpoint v1.2.0).

You are the arbiter (Fable 5.2 at high); choose the model and effort for each delegated task from the table in
the handoff, and give implementation from a written spec and long tuning loops to Opus agents instead of running
them yourself. What worked in session 6: reviewers and diagnoses run while implementers build; every agent
writes its tables to a file under `<lib>/runs/fix/adhoc/<session>/` and returns ten lines; a read-only
diagnosis simulates a rule over the manifests of every sample before anyone builds it; an implementer gets at
most two turns, its own worktree, and its own copy of `run-sample.sh` and `env.sh` pointing at its binary; one
run of the CLI at a time on the machine, through the lock directory; an agent's report is checked against the
pages before it is believed (three reports of session 6 claimed more than the pages showed). Never build while
a ring runs. Read `date` before writing a time into the ledger. At the end, finished or not, update
docs/remediation/HANDOFF.md (the closure table, the session log, the measured costs) and rewrite
docs/remediation/RESUME.md for the next session.

## Constraints

Never run the full debug test suite (use scripts/test.sh fast and filtered runs). Do not fetch anything from
OneDrive without asking. Do not run simpson.1968 beside any other run of the tool (torrell.2015 and
pellegrino.1988 are heavy too: no agent runs them beside another agent's runs). Nothing under `<lib>/runs/v110/`
is changed or deleted. Do not push, tag or release without asking me.

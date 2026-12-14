# Resume: the campaign is complete

The stress test of ScanTailorReborn v1.1.0 (commit `f674894`) is finished: five sessions, all done on 2026-12-13 or
before. There is no further session to resume. This file says what is left for you, and holds one prompt in case you
want a follow-up.

## Where things are

- **The report:** [FINDINGS.md](FINDINGS.md). Start with its summary and the table "What to fix first".
- **How the work was done, and the state of everything:** [HANDOFF.md](HANDOFF.md), last section "Session 5
  (finished 2026-12-13): the report".
- **The data:** `~/Claude/Projects/ScanTailorReborn-samples/runs/v110/` (the report's Appendix B lists the files).

## The result in four lines

- 233 of 458 output pages lose printed content, in 23 of 26 samples; 78 of them carry no warning.
- Most of it happens in one place: the content-box detector rejects small or marginal clusters, and the renderer
  copies only the rectangles of the retained ones.
- The flags do not look at lost content: a page without a flag loses content in 36% of cases, a flagged one in 64%.
- An agent that follows the skill finds none of the silent losses (0 of 55), and its repairs cost new losses on five
  pages.

## What is left for you

1. **The nine rulings** (FINDINGS.md section 5, R1 to R9, 32 cases): questions of taste or intent that the test could
   not decide, such as page size and margins, chapter openings, blank versos, cloth covers.
2. **What to fix first.** The summary table of FINDINGS.md gives an order by silent pages cured, with the evidence
   for each stage. The campaign changed nothing in the pipeline, the tests or the skill text.
3. **Whether to commit `docs/testing/`** (FINDINGS.md, HANDOFF.md, RESUME.md). They are uncommitted, as agreed.
4. **Whether to keep a permanent corpus** (FINDINGS.md section 6 proposes three rings; ring 2 runs in about
   7 minutes).

## If you want a follow-up session

Start a fresh session in `~/Claude/Projects/ScanTailorReborn` with **model Fable 5.2, effort high**, and paste:

---

The stress-test campaign of ScanTailorReborn v1.1.0 is complete; its report is docs/testing/FINDINGS.md and its state
is in docs/testing/HANDOFF.md (last section). Read the summary of FINDINGS.md, its section 1.3 and 1.4, and the last
section of HANDOFF.md. I want to work on this item of the table "What to fix first": [number]. Make a plan first:
the stage as the report names it (check the file and line again, the code may have moved), the change, the regression
assertion the report proposes for it, and which samples of ~/Claude/Projects/ScanTailorReborn-samples/ prove it
(the reproduction and proof runs are in runs/v110/report/repro/). Show me the plan before you change anything.

Never run the full debug test suite (use scripts/test.sh fast and filtered runs). Do not fetch anything from OneDrive
without asking. Do not run simpson.1968 beside any other run of the tool. Leave docs/testing/ uncommitted unless I
say otherwise.

---

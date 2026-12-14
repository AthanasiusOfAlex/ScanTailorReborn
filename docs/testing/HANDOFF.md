# Stress-test campaign: handoff

**Last updated:** 2026-12-13, end of session 5. **The campaign is complete.** The report is [FINDINGS.md](FINDINGS.md) (see "Session 5 (finished 2026-12-13): the report" at the end of this file). Sessions 1 to 4 are finished as well.
**Build under test:** v1.1.0, commit `f674894`. No pipeline code is changed during the campaign.
**Next:** nothing is planned. What is left is for the user: the nine rulings (FINDINGS.md section 5), the decision what to fix first (its summary table), and whether to commit `docs/testing/`. [RESUME.md](RESUME.md) says so in short and holds a prompt for a follow-up session, if one is wanted.
**Budget rule from the user (2026-12-13; replaces the 75% rule of 2026-12-09):** plan each session for about 50% of the five-hour usage limit. That figure sizes the plan; it is not a stop. The hard rule is that **the state is saved cleanly before the five-hour window is used up**. The weekly limits are not a constraint. Keep one resume prompt only. **At the end of every session, this file and RESUME.md are updated in place**, whether the session finished its work or stopped on the budget.

## What the campaign is

A five-session test of the ScanTailorReborn workflow on a small local library of real book leaves. The approved plan is at `~/.claude/plans/it-is-time-to-generic-locket-of-624979b1-2fd3-4a47-a6a3-4a9121f2674e.md`; the essentials are repeated here so this file stands alone.

Decisions taken with the user:

- **Scope:** the CLI, and the agent loop through the `scantailor-reborn` skill. Not the GUI.
- **Defects:** report only. The deliverable is `docs/testing/FINDINGS.md` in session 5.
- **First priority: text silently clipped at the margins.** "Silently" means the page was neither in "Pages to check" nor usefully flagged. Every confirmed loss of printed content is severity 1, and sessions 2 and 3 look for it before anything else.
- **OneDrive:** fetch one file at a time and free it again; ask before fetching any file of about 100 MB.
- **These three files stay uncommitted** unless the user asks.

| # | Session | Arbiter | Subtasks | State |
|---|---|---|---|---|
| 1 | Build the library | Fable 5.2 · high | Scouts: Sonnet 5.5 · medium | **Done** |
| 2 | Clipping audit, baseline runs, scoring | Fable 5.2 · high | `clip-audit.py` and probes: Opus 5.5 · high. `run-sample.sh`, `score.py`: Sonnet 5.5 · medium | **Done** |
| 3, parts 1–2 | Visual review | Fable 5.2 · high | As run: margin auditors Opus 5.5 · high (source and output pages only); reviewers Opus 5.5 · high for stress samples, Sonnet 5.5 · medium for controls; refuters Opus 5.5 · xhigh | **Done** |
| 3, part 3 | Visual review, rest | Fable 5.2 · high | As run: reviewers Opus 5.5 · medium for six stress samples, Sonnet 5.5 · medium for EN; five refuters on findings Opus 5.5 · high; one refuter on a new loss claim Opus 5.5 · xhigh | **Done** (2026-12-13) |
| 4 | Agent loop | Fable 5.2 · high | Operators: Sonnet 5.5 · medium on six samples, Haiku 5.5 · medium on two (unchanged: they are the test subjects). Graders: Opus 5.5 · high, one per sample (six, not eight). Counting script: written by the arbiter (under 60 lines) | **Done** (2026-12-13) |
| 5 | Triage and report | Fable 5.2 · high | As run: four stage agents Opus 5.5 · high (one per cause family A, B, C, D); one checker Opus 5.5 · high; table, triage and figure scripts written by the arbiter (short); 27 reproduction and proof runs as shell jobs | **Done** (2026-12-13) |

## Calibration (set 2026-12-13; it rules all work still open)

On 2026-12-13 the user asked for four things: Fable 5.2 as the arbiter; a model and an effort chosen for each task; sessions sized to about half of the five-hour limit; both handoff files updated at the end of every session. Where an older section of this file names another model or effort for work that is still open, this section rules.

### What a subagent costs

Four measurements exist.

- **Session 3 part 2 (2026-12-09):** about 30 subagents (Opus 5.5 at high and xhigh, three of them Sonnet 5.5 at medium) and the arbiter moved the five-hour meter by about 65 points: about 2 points for each subagent, the arbiter's share included.
- **Session 3 part 3 (2026-12-13):** 13 subagents and the arbiter used **about 17 points** (9 in the window that ended at 13:20, and 8 in the next one up to the last reading at 13:32): **about 1.3 points for each subagent, the arbiter's share included**. The plan had estimated 30. Wave 1 fell wholly inside one window and is the only clean measure of a wave: two Opus high refuters, one Sonnet medium review, three Opus medium reviews and the arbiter's look at ten contact sheets moved the meter from 22% to 31%.

- **Session 4 (2026-12-13):** 14 subagents (6 Sonnet 5.5 medium and 2 Haiku 5.5 medium operators, 6 Opus 5.5 high graders) and the arbiter moved the meter from **10% to 28%** between 14:52 and about 15:17, all inside one window; with the summary and the handoff the session ended at 31% (15:24): **21 points** against a plan of 25. The only clean part-measure: the four light Sonnet operators, with the arbiter writing two small tools, moved it from 11% to 14%.

- **Session 5 (2026-12-13):** 5 subagents (4 Opus 5.5 high stage agents, 1 Opus 5.5 high checker) and the arbiter moved the meter from **32% to about 70%** between 16:19 and 17:00, all inside one window: **about 38 points** against a plan of 30-35. Wave 1 (the four stage agents, 1.1 million tokens together) with the arbiter's triage, three scripts and the draft of the report: 32% to 59% in about 17 minutes. The proof runs and their figures: to 61%. The checker (277 thousand tokens, 70 tool calls, 9.7 minutes) with the arbiter writing the handoff beside it: to 67%. Corrections: to 69%. Apportioned at 0.9 points per 100 thousand Opus tokens: agents about 12.5, **the arbiter about 25**. The arbiter's context reached 340 thousand tokens and was compacted once; from then on a turn cost visibly less.

The meter cannot be read per agent, so the figures per kind below are **wave 1 apportioned by the token count each agent reported** (about 0.9 points per 100 thousand Opus tokens, with about 2 points of the 9 put down to the arbiter). They are measured as a sum and apportioned as parts.

| Kind of subagent | Tokens reported (thousands) | Points of the five-hour limit |
|---|---|---|
| Opus 5.5 · medium review of one sample (6 measured; pellegrino.1988 with 30 pages the largest) | 145–207, mean 167 | about 1.5 |
| Opus 5.5 · high refuter with 4–10 finding claims, mostly two small samples batched (5 measured) | 91–105 | about 0.9 |
| Opus 5.5 · xhigh refuter on one loss claim across seven pages (1 measured) | 159 | about 1.4 |
| Sonnet 5.5 · medium review of one sample (1 measured, EN) | 118 | about 0.7 |
| Opus 5.5 · high review or audit of one sample (part 2, not measured again) | 170–250 | about 2 |
| Sonnet 5.5 · medium operator (6 measured: 9-55 tool calls, 1.3-7 minutes) | 68-124, mean 89 | about 0.5 (four of them with the arbiter: 3 points) |
| Haiku 5.5 · medium operator (2 measured: 20 and 37 tool calls) | 83, 106 | about 0.3 (apportioned) |
| Opus 5.5 · high grader of one sample, one or two operator runs, with 5-19 evidence crops (6 measured; the two camera samples the largest) | 126-192, mean 158 | about 1.5 (apportioned at 0.9 points per 100 thousand Opus tokens) |
| Opus 5.5 · high stage agent: one cause family, reads `Sources/` and the manifests, writes 3,600-4,600 words (4 measured: 74-125 tool calls, 10.7-12.8 minutes) | 244-298, mean 274 | about 2.5 (apportioned at 0.9 points per 100 thousand Opus tokens) |
| Opus 5.5 · high checker of a 1,000-line report against its sources (1 measured: 70 tool calls, 9.7 minutes) | 277 | about 2.5 |
| The arbiter's own turns | – | about 2 for each wave it launches, reads and logs; 5–6 in part 3 with the handoff; about 8 in session 4 (pre-checks, 20 evidence images, summary, handoff) ; **about 17 in session 5 by the time the report was drafted** (it wrote the triage, three scripts and 1,000 lines of report, with a context that grew to 340 thousand tokens; a long context makes every turn dear) |

Wall time: a refuter 1.5–3.5 minutes, a review 2–6 minutes (simpson.1968 12 minutes), the xhigh refuter 6 minutes; an operator 1.3–7 minutes; a grader 4–8.5 minutes.

| Session | Subagents | Estimate with the measured figures |
|---|---|---|
| 3, part 3 (done) | 6 Opus medium reviews, 1 Sonnet review, 5 Opus high refuters, 1 Opus xhigh refuter | used about 17 points |
| 4 (done) | 6 Sonnet and 2 Haiku operators, 6 Opus high graders; the scripts by the arbiter | used 21 points (operators about 4, graders about 9, arbiter about 8); the estimate was 25 |
| 5 (done) | 4 Opus high stage agents, 1 Opus high check; the scripts by the arbiter | used about 38 points (stage agents about 10, checker about 2.5, arbiter about 25); the estimate was 30-35 |

### Model and effort for each task, and why

| Task | Model · effort | Reason |
|---|---|---|
| Arbiter, sessions 3–5 | Fable 5.2 · high | The arbiter orchestrates, looks at evidence crops and decides. What protects its decisions is the independent refuter, not longer thinking of its own, so xhigh would mostly make routine turns dearer |
| Page review of a stress sample (gury.1866, pellegrino.1988, simpson.1968, vasquez.1614, vasquez.1631, vermeersch.1932) | Opus 5.5 · medium (was high) | The search for lost content, the first priority, is finished and refuted for all 26 samples. What these reviews still look for is the rest of the rubric (split, skew, junk, specks, stroke weight, dither, placement, text layer), and every finding of severity 1–2 still goes to a refuter. On five of the six nearly every page is already known to be badly wrong, so a further finding changes little in the report |
| Page review of EN | Sonnet 5.5 · medium (was Opus high) | The audit read all 16 pages and found nothing lost: EN behaves as a control, and Sonnet at medium did the three controls of part 2 with findings that the refuter confirmed |
| Refuter on findings of severity 1–2 | Opus 5.5 · high (was xhigh) | Of the 43 findings sent to a refuter so far, 40 were confirmed and 3 "partly" (counted from the `refute-F1.json` files); of about 240 loss claims none was refuted. At that rate xhigh buys almost nothing. High keeps the check stronger than the thing checked (a medium review) |
| Refuter on a new claim of lost content | Opus 5.5 · xhigh (unchanged) | A wrongly confirmed loss is the costliest mistake the report can make, and there will be very few such claims (a review turned up one in part 2) |
| Operators, session 4 | Sonnet 5.5 · medium on six samples, Haiku 5.5 · medium on two (unchanged) | The operator's model is what the session measures, not a cost choice |
| Graders, session 4 | Opus 5.5 · high, one per sample | Saying where the skill text sent an operator wrong is the deliverable of the session, so it keeps high. One grader takes both runs of a sample that has two: six graders instead of eight |
| Counting for the grade (entries applied and ignored, re-runs, which pages the adjustments touch against `confirmed-losses.json`) | Script: Sonnet 5.5 · medium from a written spec, or the arbiter if it is under about 50 lines | Mechanical |
| Flat tables and figure sheets for the report, session 5 | Scripts: Sonnet 5.5 · medium from a written spec | Mechanical |
| Stage in `Sources/` and a regression assertion for each cause family, session 5 | Opus 5.5 · high, one agent per cause family (three or four) | Reading code across files; the result is printed in the report, so the arbiter checks every cited file and line |
| Reproduction of each ranked cause on a fresh output directory, session 5 | Background shell jobs, no agent | The runs are deterministic: cold, warm, `-j 1` and `-j 4` gave equal manifests in session 2 |
| Check of the finished report, session 5 | Opus 5.5 · high, fresh context | Every number, page list and command in `FINDINGS.md` against the files it cites. The arbiter does not re-prove losses it already saw in session 3 |
| Runs, audits, merges, contact sheets | Shell jobs | No agent needed |

### Rules for every session

1. **At the start**, read the limits (`mcp__ccd_session_mgmt__get_usage`) and write the five-hour reading and its reset time into the session's ledger (sessions 2-3: `<library>/runs/v110/review/STATUS.md`; session 4: `<library>/runs/v110/agent/STATUS.md`; session 5: a new `<library>/runs/v110/report/STATUS.md`). **The plan of a session is sized to about 50 points; that is an orientation, not a limit.** A session may use whatever is left of the window: if the user starts it with the meter already at 50%, the user expects it to use the other half. Do not ask the user about the start reading, and do not stop or ask because of the weekly limits. If the plan plainly does not fit in what is left, do the part that fits (rule 3).
2. **Waves of at most six subagents.** Before a wave, add its estimate from the table to the current reading: **launch only if the sum stays at or under 85%.** The figures for operators are still estimates, which is why the margin stays at 15 points.
3. **The hard rule: save the state before the window is used up.** As soon as the meter passes 85%, or the next wave does not fit under it, update HANDOFF.md and RESUME.md in place at once, before any other work. After that, only work of the arbiter itself that needs no subagent (a merge, a look at crops), with the files updated again if it changes the state; stop for good at 95%. STATUS.md is brought up to date after every wave (rule 4), so that even a sudden stop can be picked up from the files. A session split in two is the plan working, not a failure. If the window resets while the session runs, the new reading counts and work goes on under the same rules.
4. **After each wave**, read the limits again and add one line to STATUS.md: the wave, its agents by model and effort, the reading before and after. At the end of the session, put the measured points per kind of agent into the table above in place of the estimates.
5. **Escalate one sample, not the whole plan.** If a medium review comes back thin (no verdict line for some page, or findings without crops), rerun that sample at high. If a refuter answers "partly" or "refuted", the arbiter looks at the images itself.
6. **Keep the arbiter's context small.** Subagents answer in at most 200 words plus file paths. The arbiter reads evidence as contact sheets (eight crops to a sheet), reads `findings.json` for severity 1–2 only, and does not read `verdicts.md` in full.
7. **At the end, always:** update this file (state, numbers, what the next session does, measured costs) and rewrite RESUME.md for the next session, naming model and effort. Then tell the user to start a fresh session.

## Session 1: what exists now

The library is at `~/Claude/Projects/ScanTailorReborn-samples/` (outside git and OneDrive). Start with its `README.md` and `catalog.json`.

- **26 samples, 349 scans, 175 MB** of sample PDFs; 321 MB with the scouting sheets.
- **20 samples have reference pages** cut from the user's finished PDFs. Six have none: keenan.1993 (finished PDF is 0 bytes), torrell.2015, simpson.1968, pilsner.2006, liguori.1905 and vasquez.1631 (no `03-pdf-out`). vermeersch.1934 has only 4 reference pages, because the finished PDF itself is 4 pages.
- **Fetched from OneDrive:** 67 files, 622 MB (`fetch.log`; the last two, 119 MB, are pellegrino.1988, fetched with the user's approval). Every cloud copy was freed again; the staging copies are deleted.
- **Each sample** has a `decision.json` (why these leaves, tags, clipping suspects) and a `scout/` folder with whole-book evidence: raw contact sheets, the tool's layout sheets, `inspect.txt`, and `chosen-rows.json` (what the tool planned for the chosen scans when it saw the whole book).

### The samples

| Sample | Scans | Kind | Main stress |
|---|---|---|---|
| flannery.1993 | 16 (whole) | JSTOR 1-bit article | Control; cover sheet; JSTOR footer under real footnotes |
| timmermann.2015 | 13 | Born-digital article | Control with exact text; footer lines under footnotes; rotated sidebar junk |
| miranda.2014.01 | 14 | Grey spreads | Control for spreads; long footnotes |
| singer.1994 | 16 | Internet Archive scan | Running feet instead of heads; jacket, slip, flap text to the scan edge |
| pilsner.2006 | 16 | Born-digital book | Contents number column, title word and index folios outside the box; thumbnail cover |
| boyle.1978 | 14 | Project MUSE article | Rotated watermark taken as text; box overflows the canvas |
| anscombe.1963 | 16 | Library scan, dim grey | Stamps, handwriting, pen dash; contents number column; signature marks |
| donagan.1977 | 16 | Internet Archive scan | Sparse front matter, stamp, date-due card, blank with false skew |
| flannery.2001 | 16 | Internet Archive scan | Marginal line numbers, drop folios, header outside the box, tables |
| gury.1866 | 16 | Library scan, 1866 Latin | Tight header (scans 300–307), signature lines at the foot, hanging guillemets |
| SLE.2 | 16 | BnF 1-bit, Leonine edition | Marginal line numbers and Bekker refs, signature marks, landscape table, dropped colophon |
| EN | 16 | 600 ppi 1-bit, Greek | Marginal numerals touching the scan edge; apparatus; sideways scans; CropBox |
| lugo.1893 | 8 (whole) | Google Books, Latin | Tiny side summaries on both sides; watermark |
| cajetan-ii-ii-64-7 | 2 (whole) | Internet Archive photos | About 40 marginal references; two columns with commentary; no consensus possible |
| vasquez.1614 | 16 | Google Books, 1614 | Marginal notes, catchwords, signatures; show-through; two pages lose most of their text |
| vasquez.1631 | 16 | Colour JPEG, 1631 | Stains, show-through, torn edges; whole page bodies lost |
| liguori.1905 | 16 | Grey spreads, critical edition | Side notes on outer and gutter sides; frame consensus split |
| long.2015 | 16 | Copier spreads | Fore-edge stacks, blank halves, clamped headers, mark beside folios |
| pellegrino.1988 | 16 | Copier spreads, stored with /Rotate 90, black surround | A glass speck at the same spot on every scan, on four chosen scans against the text; whole-book plan has a near-square canvas |
| belmans.1979 | 16 | 1-bit photocopy spreads | Gutter shadow merged into the box; footnotes below the frame |
| vermeersch.1934 | 10 (whole) | 1-bit photocopy spreads | Crease, halftone shadow, stamp, title beside a blank half |
| vermeersch.1932 | 10 (whole) | 1-bit photocopy spreads | Heavy dither over the inner third of every page |
| keenan.1993 | 8 (whole) | Camera photos of spreads | Perspective, curl; title page reduced to its last 7 lines |
| torrell.2015 | 6 (whole) | Phone photos of spreads | Desk, fingers, curl; text outside the box on most pages |
| simpson.1968 | 8 (whole) | Phone photos of a dictionary | Curl, glare, thumb tabs, tiny type |
| hofstadter.1970 | 16 | Internet Archive camera JPEGs | Black surround, pencil underlining, index to the bottom edge |

### Coverage of the stress categories

| Category | Samples where a scout saw it |
|---|---|
| Straightforward | flannery.1993, timmermann.2015, miranda.2014.01, singer.1994 body |
| Facing pages, crease, blank half | vermeersch.1934, vermeersch.1932, belmans.1979, long.2015, liguori.1905, miranda.2014.01, keenan.1993, torrell.2015, simpson.1968 |
| Curl and warp | keenan.1993, torrell.2015, simpson.1968, gury.1866 (mild) |
| Dithered 1-bit | vermeersch.1932, vermeersch.1934, belmans.1979 |
| Real content in the margins | SLE.2, EN, liguori.1905, vasquez.1614, vasquez.1631, lugo.1893, cajetan, flannery.2001, gury.1866, anscombe.1963, pilsner.2006, timmermann.2015 |
| Junk in the margins | anscombe.1963, boyle.1978, timmermann.2015, flannery.1993, lugo.1893, vasquez.1614, long.2015, donagan.1977, singer.1994, hofstadter.1970, torrell.2015, simpson.1968, belmans.1979, vermeersch.1934 |
| Specks, dust, stains, blanks | vasquez.1631, vermeersch.1932, vermeersch.1934, SLE.2, flannery.2001, anscombe.1963, singer.1994, donagan.1977 |
| Show-through | vasquez.1631, vasquez.1614, cajetan, torrell.2015 |
| Camera photos | simpson.1968, keenan.1993, torrell.2015, hofstadter.1970, cajetan |
| Two columns, apparatus, early print | SLE.2, EN, cajetan, lugo.1893, vasquez.1614, vasquez.1631, liguori.1905 |
| OCR beyond English | EN (polytonic Greek), SLE.2, gury.1866, lugo.1893, vasquez (Latin), torrell.2015, belmans.1979 (French), miranda.2014.01 (Spanish), donagan.1977 (a Hebrew line) |
| **Mark recurring on many pages** | pellegrino.1988: one speck of copier-glass dust at the same sheet position on all 115 scans measured (verified by stacking the scans and by full-resolution crops). It is small (a few pixels at 300 DPI), usually in the gutter-side margin, but on s43, s110, s120 and s122 it lies against the text and imitates punctuation ("·easily", a dot under "38.", "33." reading like "33:"). **No large smudge was found in any book**: in pellegrino.1988 no other spot of the page is dark on more than 30% of scans. Still unverified candidates: the black block beside the folios in long.2015, a slanting mark in anscombe.1963, a dot in the outer margin in gury.1866. |

The open question about this category is settled: the user approved the fetch of pellegrino.1988 and it is in the library. If a large smudge is still wanted, it has to be planted synthetically (a grey blot composited at a fixed position on a clean sample), which session 2 can do alongside the margin probes.

## Clipping leads from scouting

These come from the tool's own layout plan for the whole book (`--stop-after layout`, layout sheets at about 40 DPI) and from closer renders of the source scans. **Session 2 confirmed or dismissed every one of them on finished output pages: the verdicts are in "Session 2: results" below and, page by page, in `<library>/runs/v110/arbiter-leads.md`.** The table is kept as the scouts wrote it. Two of them (pilsner.2006 scans 10–11, vasquez.1631 scans 23 and 25) the arbiter checked on the layout sheets directly; the rest rest on the scouts' reports.

| Sample, scan | What appears to be lost | Did the tool flag it? |
|---|---|---|
| vasquez.1631 s23, s35, s45, s125 (13 of 151 scouted pages) | The whole body of a full two-column page: the kept box holds only specks or the running head. On the layout sheet the cleaned page itself is nearly empty, so the loss may happen at binarization, before the box | Low confidence only, as is every page of the book. Not in "Pages to check" |
| pellegrino.1988, whole book | The canvas is planned at 5.74 × 5.55 in; the user's finished PDF is 5.51 × 8.51 in. 149 of 250 pages have text 6.6–7.9 in tall with bottom margins down to −2.40 in, so the foot of the text lies outside the canvas; 62 pages have text of 4.67 × 5.04 in that looks squeezed vertically on the layout sheet. Title page s1R keeps only the author lines; contents s5R and s6L keep a few entries | 120 of 250 pages low confidence, 159 in "Pages to check"; no message says that the page size itself is wrong |
| vasquez.1614 s19, s21 | 60% and about 90% of a full text page | Low confidence only. "Pages to check" is empty for the book |
| keenan.1993 s1R | Title page: header, title, author and about 12 lines; only the last 7 lines kept | Low confidence only (every page is at the 0.50 floor) |
| torrell.2015, most pages | Date column, folios, first or last 5–14 lines, line ends | 4 of 12 pages in "Pages to check"; the suggested box for s1L is on the wrong half |
| pilsner.2006 s10, s11, s272, s286 | The whole column of contents page numbers; the word "Works" of a title; folios on index pages | s10 low confidence; s11 not flagged at all |
| SLE.2 s494 | The last scan (a two-line printer's colophon) is dropped: 493 pages planned from 494 scans. The user's finished PDF keeps it as p. 494 | No message |
| SLE.2 s39, s103 | Signature marks "Ethica - 32", "Ethica - 36" at the foot of lectio openings | Low confidence; not in "Pages to check" |
| flannery.2001 s316 | Running header "288 Appendix D" and its rule above the box | Only "registration: ambiguousTop" |
| vermeersch.1932 s1R | "MO" of "MORALI" on the title line, on the gutter side | Low confidence; not in "Pages to check" |
| liguori.1905 s54R | A gutter-side side note | Low confidence, like 213 of 300 pages |
| belmans.1979, ten recto pages | Box merged with the gutter shadow overflows the canvas by up to 1.27 in at the foot, where the footnotes are | Yes, in "Pages to check", but the suggested boxes are larger than the canvas |
| "Header clamped, bottom margin 0.00" (flannery.2001 s34–s40, gury.1866 s293 and s373, long.2015 s10L, timmermann.2015 s1, boyle.1978) | Block shifted down to align the header; last line or signature line at or past the foot | Yes, in "Pages to check" |
| hofstadter.1970 s17, singer.1994 s271, simpson.1968 s8L | Index lines at the foot; flap text at the right edge; a column cut | Mixed |
| EN s112, s183 | Nothing seen lost; marginal numerals touch the source scan edge (0.00 in), so they are the highest-risk pages | No |

Regression check that looks fixed: anscombe.1963 contents number column (s14, s15) is inside the box in v1.1.0.

## Other observations to carry into the report

- **Warnings that carry no information.** Every page is low confidence in vasquez.1631, vasquez.1614, keenan.1993, torrell.2015, simpson.1968; 213 of 300 in liguori.1905, 72 of 118 in anscombe.1963, 86 of 121 in gury.1866. In liguori.1905, 94 "box too wide" entries are correct boxes (the side notes are real content). The worst losses hide inside these lists.
- **One book is ten times slower than the rest.** The layout-only run of pellegrino.1988 (126 copier spreads, 300 DPI grey, black surround, /Rotate 90) took 1956 s; books of similar size took 3–4 minutes. A stack sample during the run showed most of the time in `SavitzkyGolaySmoother.smooth` / `ContourSmoother` and `CameraPaperMasker.mask`, and the process used about one core throughout on a 10-core machine. Other rendering jobs ran beside it for about a third of that time, so the figure is not a clean measurement. Session 2 timed the 16-scan sample: 36.9 s, not slow; the whole-book figure stays unexplained (see "Session 2: results").
- **Blank pages get invented skews** of 5 to 15 degrees and sometimes a phantom box (SLE.2 s140, s360; donagan.1977 s282; singer.1994 s20; flannery.2001 s357).
- **Dewarp is applied to flat pages**, including born-digital ones (pilsner.2006 s10, s272; EN; flannery.1993 s3; vermeersch.1932).
- **Recto and verso labels** look inverted against the printed folios in pilsner.2006, and in gury.1866 when a page range is used. Not checked further.
- **A first scan is dropped without a message** in hofstadter.1970 (the cover); possibly intended.
- **Manifests are large:** 176 MB for a 302-page book in the user's GUI job; scouting runs deleted theirs after `inspect`.

## Practical notes for the next sessions

- **CLI:** `~/Claude/Projects/ScanTailorReborn/.build/release/scantailor-reborn-cli`, built with `swift build -c release -Xswiftc -enable-testing` at `f674894`. Rebuild if the binary is older than HEAD.
- **Timing:** a `--stop-after layout` run costs about 1.6 s per spread scan and 0.6–1 s per single page; phone photos about 15 s per scan.
- **Cache:** the default cache is `~/Library/Caches/ScanTailorReborn` (1.2 GB already). Use `--cache-dir` inside `runs/<run-id>/` or `--no-cache`.
- **Disk:** 14 GB free at the end of session 2 (`runs/v110` is 4.5 GB, `runs/dev-audit` 0.8 GB). Keep run outputs small: diagnostic overlays are 600 DPI PNGs.
- **Scan numbering:** adjustments names count scans in the file being processed. `_sidecars/` and `<book>/adjustments.whole-book.json` (anscombe.1963, vermeersch.1932) use whole-book numbers and must be renumbered through `sample_scan_to_source_scan` in `catalog.json`.
- **Exact text ground truth:** `pdftotext` of the timmermann.2015 and pilsner.2006 sources (vector text); flannery.1993, flannery.2001, donagan.1977, gury.1866, anscombe.1963, singer.1994, SLE.2 and lugo.1893 sources carry an OCR text layer of varying quality.
- **Tesseract** is installed with all languages (`lat`, `grc`, `fra`, `spa`, …) for the independent-text detector.
- **Tests:** never run the full debug suite; `scripts/test.sh fast` only.
- **zsh:** an unmatched glob aborts the command line; wrap loops over optional paths in `sh -c`.
- **Python:** the audit tools need numpy, PIL and scipy: run them with `/opt/homebrew/bin/python3.14` (`clip-audit.py`, `audit-sheet.py`, `textlayer-fit.py`, `prove-audit.py`, `probe-truth.py`, `make-probes.py`, `plant-clips.py`, `real-check.py`). The system `python3` is enough for `score.py`, `variant-diff.py`, `manifest-diff.py`, `side-by-side.py`. `clip-audit.py` is not executable: call it through the interpreter.
- **Tools added in session 2** (`<library>/tools/`): `run-sample.sh`, `run-variants.sh`, `run-all.sh`, `score.py`, `manifest-diff.py`, `variant-diff.py`, `side-by-side.py` (takes a **scan** number, not an output page; `-o` must be an absolute path), `clip-audit.py` with `clipkit.py` and `make-permissive.py`, `audit-rest.sh` (audit every sample that has no audit yet, then merge), `audit-sheet.py` (contact sheet of audit rows: `audit-sheet.py v110 <book> [--tier 2] [--silent] [--start N] [--max N] -o <absolute path>`; split tall sheets with `magick -crop` before reading them), `textlayer-fit.py`, and the proof tools `make-probes.py`, `probe-truth.py`, `prove-audit.py`, `plant-clips.py`, `real-check.py`.
- **An audit of one sample takes 1 to 9 minutes** (liguori.1905 511 s, long.2015 435 s). Two can run side by side.
- **Memory:** a default run of simpson.1968 peaks at 15.7 GB. Do not run it beside other heavy jobs.
- **Scout mistake to know about:** the long.2015 scout was given a wrong source path and could not render pages closer, so its suspects rest on contact sheets only.

## Session 2: results

Everything is in `~/Claude/Projects/ScanTailorReborn-samples/` (called `<library>` below). Run id `v110`, CLI at `f674894`. Read these three files before anything else in session 3:

- `<library>/runs/v110/arbiter-leads.md`: every verdict on lost content, page by page, with the flag state (three passes).
- `<library>/runs/v110/arbiter-notes.md`: everything else the arbiter established (audit proof review, text layer, variants, time and memory, pruned pages).
- `<library>/runs/dev-audit/PROOF.md`: the proof of the clipping audit on planted losses, its blind spots, and the distance ladders.

### What was run

- **Default run of all 26 samples** (`runs/v110/<book>/default/`: `out.pdf`, `manifest.json`, `inspect.txt`, `inspect.json`, `run.json` with wall time and peak memory, `stdout.log`, `stderr.log`, `diag/` with all diagnostics). All exit 0. 458 output pages; 207 of them low confidence; 78 in "Pages to check".
- **70 variant runs** (`runs/v110/<book>/<variant>/`), all exit 0. Compared with `tools/variant-diff.py v110 [--pages]`.
- **Clipping audit of all 26 default runs** (`runs/v110/<book>/audit/clipping.json` and `crops/`; merged `runs/v110/clipping.json`: 11,018 rows, 2,738 in tier 1, 2,378 in tier 2, 5,902 in tier 3).
- **Scores** (`runs/v110/scores.json`, `scores.md`): the nine benchmark checks, output validity, comparison with the reference pages and with the scout rows.
- **Probes** (`<library>/_probes/`, runs in `runs/dev-audit/`): margins-grey, margins-bilevel, gutter-spread, edge-shadow, two smudge probes, and three real samples with planted clips.

### The clipping audit and how far to trust it

`tools/clip-audit.py` has four detectors: A (Tesseract reads a word in the source that is not in the output), B (ink present in a permissive run and absent in the default run), C (glyphs cut by the box or the canvas edge), D (ink the pipeline discarded: rejected clusters and ink outside the box). Rows carry `review_tier` 1–3, `silent`, the detectors, a source crop and an output crop.

- **Proof:** all 268 lost or damaged probe items and all 24 planted clips are reported, each with a tier-1 row and by at least two detectors. Of the 47 losses the arbiter had confirmed by eye before the audit ran, 47 are reported (45 in tier 1). The arbiter read the proof tools (`prove-audit.py`, `probe-truth.py`) and accepts the proof: the matching rule is strict, and the truth file shares no code with the audit.
- **It is a finder, not a judge.** On real books tier 1 holds many rows that are not losses of book content: download stamps, gutter crease, page-edge strips, old type that Tesseract misreads. Every row has to be looked at. `tools/audit-sheet.py` builds a contact sheet of source crop beside output crop for this.
- **Known weak points:**
  - Small marks (quotation marks, commas) are mostly in tier 2, because Tesseract does not read them.
  - On dewarped camera pages (simpson.1968, lugo.1893, keenan.1993, torrell.2015) the output crops are not registered to the source, so the rows cannot be judged from the crops.
  - On spreads a "words (reference)" row can be put on the wrong half of the scan (belmans.1979, long.2015 p1).
  - Content removed before the cleaned page exists (desk mask, border cleaning, binarization of faint ink) and unreadable by Tesseract escapes all four detectors. PROOF.md lists the blind spots.
- **What the arbiter read:** tier 1 of all 26 samples (only in part for vasquez.1614, vasquez.1631, pellegrino.1988, keenan.1993, torrell.2015, whose pages are known to lose most of their content; simpson.1968 could not be judged from crops). Tier 2 for flannery.2001, donagan.1977, pilsner.2006, flannery.1993, gury.1866, boyle.1978, anscombe.1963, EN, cajetan and half of SLE.2. **Tier 3 nowhere.**

### Confirmed losses of printed content (by eye, on output pages)

Machine-readable list: `<library>/runs/v110/confirmed-losses.json` (64 entries). **128 of 458 output pages in 22 of 26 samples lose printed content; 45 of those pages, in 14 samples, are silent** (neither low confidence nor in "Pages to check"). No loss was found in flannery.1993, timmermann.2015, vermeersch.1934 and cajetan-ii-ii-64-7. "LC" = low confidence only; "PTC" = in "Pages to check".

**Silent losses (the worst kind):**

| Sample | Pages | Lost |
|---|---|---|
| flannery.2001 | 1 | Contents page numbers "3", "25", "50" |
| flannery.2001 | 5, 7, 9 | Running header and folio; only the rule is kept |
| flannery.2001 | 8, 10 | Folio at the left of the header line |
| flannery.2001 | 15 | Running header "288 Appendix D" and its rule |
| flannery.2001 | 7, 8, 10, 13 | Quotation marks at line ends and at the left edge of the block |
| SLE.2 | 1 | Three lines of the note at the foot |
| SLE.2 | 6, 10, 11 | Seven Bekker references ("1138 b 25" …) and two line numbers in the margin |
| pilsner.2006 | 4 | The word "Works" of a heading |
| pilsner.2006 | 6 | Footnote number "1" |
| long.2015 | 4 | Contents: the whole label column ("CHAPTER 1" … "APPENDIX 2") |
| long.2015 | 8–13, 15, 17, 30 | Double quotation marks inside the text |
| hofstadter.1970 | 15 | Folio "257" |
| donagan.1977 | 1 | The word "The" of the title |
| lugo.1893 | 8 | Marginal paragraph numbers "161" and "16…" |
| liguori.1905 | 4 | Last line of a side note |
| belmans.1979 | 9 | Signature mark "2"; a comma |
| belmans.1979 | 5, 14, 30 | Single quotation marks inside the text |
| singer.1994 | 15 | "PRINTED IN THE U.S.A.", a bullet, a line cut through at the foot |
| singer.1994 | 8, 10, 12, 13 | Single quotation marks inside the text |
| pellegrino.1988 | 4 | Contents: header, an entry number, four page numbers, "Notes 207", "Index 231" |
| anscombe.1963 | 4, 6, 7 | Quotation marks, a comma, a one-letter word |
| boyle.1978 | 6 | An opening quotation mark |
| EN | 2, 11 | The elision apostrophe of a Greek word |

**Flagged, but the flag does not say that text is missing:**

| Sample | Pages | Lost | Flag |
|---|---|---|---|
| vasquez.1631 | 2, 5, 6, 16 | The whole body of the page | LC (as all 16 pages). Cause proved: the desk mask (`--no-desk-mask` brings the pages back) |
| vasquez.1614 | 14, 15 | Most or all of the page | LC (as all 16). Same cause |
| pellegrino.1988 | 28 of 30 pages (the other two are blank) | Canvas 5.69 × 5.06 in for a 5.5 × 8.5 in book: 12 pages cut at the canvas foot, 7 pages keep half the page, title and contents pages keep a few lines | PTC or LC; nothing says the page size is wrong |
| keenan.1993 | 1 | Title, author and the first two paragraphs | LC (as all 15), not PTC |
| torrell.2015 | 1, 2, 5, 6, 9–12 | Date column, first or last 6–12 lines | LC (as all 12); 3 of them PTC |
| liguori.1905 | 9, 10, 11, 13–17, 19, 22, 23, 25, 26, 29 | Side notes, one or two a page (14 pages; 15 of 31 with the silent p4) | LC; on five of them PTC says "box 5.9 in wide … tighten it to the text", which points the wrong way |
| liguori.1905 | 21–24 | The comma after a footnote reference figure | LC |
| belmans.1979 | 17, 19, 21, 23, 25, 27, 29 | Last 0.6–1.3 in of the page (footnotes) cut at the canvas foot | PTC ("box overflows the canvas") |
| belmans.1979 | 1, 29 | Eight ditto marks in the contents list; "S." at a line start | PTC |
| singer.1994 | 2 | ISBN and price at the top, last 4 lines at the foot | PTC |
| singer.1994 | 1, 16 | Front and back cover reduced to fragments | LC |
| simpson.1968 | 15, 16 | Line ends of a column; first letters of every line of a column | LC |
| lugo.1893 | 3, 4, 6 | Paragraph number "147"; last line of a side note | LC, not PTC |
| pilsner.2006 | 3, 15, 16 | Column of contents page numbers; folios "259", "273" | LC, not PTC |
| SLE.2 | 3 | Signature mark "Ethica - 32" | LC, not PTC |
| vermeersch.1932 | 1 | The word "MORALI," of the title line | LC, not PTC |
| donagan.1977 | 3 | Contents page numbers "9", "26" | LC, not PTC |
| gury.1866 | 9 | The first word or letters of about 14 lines | LC, not PTC |
| flannery.2001 | 11 | Caption "DIAGRAM 1" | PTC ("box 4.62 in wide") |
| miranda.2014.01 | 4 | Folio "37" and the end of the first line | PTC ("registration: ambiguousTop") |
| long.2015 | 26 | Grey ornament under "CONCLUSION" (lost at binarization; also on p2 and p4) | PTC ("ambiguousTop") |
| SLE.2 | scan 16 | Two-line printer's colophon, pruned as blank ("0 OCR words"); kept with `--ocr-engine tesseract` or `dual` | Only under "Pages left out" |

**Three patterns for the report:**

1. **Marginal elements outside the box**: folios, running headers, contents number and label columns, side notes, marginal references, signature marks, a word of a title. 41 pages, 16 of them silent.
2. **Small marks erased inside the text block**: quotation marks, commas, apostrophes, footnote figures, ditto marks. 34 pages in 9 samples, 28 of them silent; in long.2015 on 9 of 31 pages. Detectors B and D fire (the ink is in the permissive run and in a rejected cluster), so this is cluster rejection or despeckling, not the margin. It is the most widespread silent loss.
3. **Whole pages or large parts**: desk mask (vasquez), wrong canvas (pellegrino, belmans, singer flaps), camera pages (keenan, torrell, simpson), covers. Always flagged, but with messages that do not say text is missing, in books where nearly every page is flagged.

### Dismissed leads (content kept)

SLE.2 signature mark on s103; flannery.2001 drop folio "250" (kept, 0.02 in from the page edge) and p3 (placed 0.16 in high); gury.1866 signature lines on p3 and p15 and the header on p13 (kept, flush with the edge); long.2015 p7, p26, p29 (last lines kept, flush); timmermann.2015 p1 and boyle.1978 p10 (footnotes whole; fragments of the rotated download stamp kept as junk); hofstadter.1970 p16 index; EN (every Bekker number, line number, numeral, folio and apparatus line kept on all 16 pages); cajetan (all marginal references kept); liguori.1905 p24; gury.1866 p12 guillemets. Regression that stays fixed: anscombe.1963 contents number column.

### What the probes show (distances at which margin content is dropped)

From `_probes/` (synthetic pages with planted marginal items; truth by bitmap). Grey and 1-bit scans give identical verdicts on all 149 items. Distances are from the edge of the text block.

| Kind | Kept up to | Lost from |
|---|---|---|
| Side note, outer margin | 0.04 in | 0.08–0.12 in |
| Side note, inner margin | 0.06 in | 0.15 in |
| Hanging punctuation | 0.05 in | 0.1 in (on every line) |
| Marginal line number | 0.2 in | 0.3 in |
| Overlong line | 0.25 in | 0.45–0.5 in |
| Signature mark | 0.4 in | 0.6 in |
| Head folio (no header) | 0.6 in | 0.8 in |
| Drop folio (no header) | 0.6 in | 0.85 in damaged, 1.1 in lost |
| Footnote line hanging below the block | 0.3 in | 0.5 in (cut through) |
| Catchword, footnote after a gap | all kept (to 0.4 and 0.8 in) | – |

- Side material is dropped much closer to the block than material above or below it.
- One item among kept neighbours can be dropped (one line number of seven at 0.08 in).
- **On a spread, the gutter-side letters of every line within 0.2 in of the fold are cut** (24 of 24 lines per rung at 0.02–0.2 in; whole at 0.35 in). All 123 gutter losses are silent.
- **55 of the 60 losses on each margins probe are silent**; all 25 edge-shadow losses are silent.
- A grey blot planted at the same place on every scan (the "smudge" case) is removed, the text under it survives, and nothing is flagged. On one near-empty skewed page it changes the detected skew.

### Other findings of session 2

- **The text layer is stretched sideways on 21 of 26 outputs.** Lines start in the right place but run 8–20 % too wide; many reach the right page edge (flannery.1993: 390 of 550 lines). Extracted text loses line ends ("I wish to cons") and `pdftotext` splits words into letters. Good on anscombe.1963, donagan.1977, gury.1866, vermeersch.1934 (large type). Cause seen in the content stream: every glyph advance equals that of 12 pt Helvetica whatever the horizontal scale (`ApplePDFDocumentWriter.drawInvisibleOCRLayer`, `Sources/ScanTailorAppleBackend/ApplePDFDocumentWriter.swift:147`). Same with `--portable-backend`. The user's reference PDFs fit exactly. The benchmark's text-layer check passes, since it only asks whether a page has text. Tool: `tools/textlayer-fit.py`; table in `runs/v110/textlayer-fit.json`. **Consequence:** word counts taken from output text layers (variant-diff, score.py) are rough.
- **Warnings point the wrong way.** liguori.1905 and pellegrino.1988 (with `--page-size 5.5x8.5in`): the correct, larger boxes are listed as too wide or too tall with the advice "tighten it to the text", because the wrong boxes are in the majority.
- **Mechanical scores do not see the losses.** lugo.1893 and vermeersch.1932 pass every check and have confirmed losses; flannery.1993 and miranda.2014.01 fail only warm-run-fast, which is not comparable here (full runs, not layout-only). `qpdf --check` warns on 8 of 26 PDFs ("object has offset 0"). vasquez.1631 p5 and singer.1994 p1 have no text layer.
- **Variants** (table in arbiter-notes.md §3–4). Invariants hold: cold, warm, `-j 1`, `-j 4` give equal manifests. `--page-range` takes its first scan as a recto and shifts boxes by a few pixels. `--no-descreen` is much worse on the 1-bit photocopies. `--smoothing off` changes the layout of pellegrino.1988. `--no-dewarp` changes registration flags on a flat born-digital book (pilsner.2006: PTC 0 → 6) with the boxes unchanged. `--split-mode spread` gives the same boxes as auto but fewer low-confidence flags. Default OCR reads Greek as Latin letters; `--ocr-languages grc+lat` is needed. `--cover-handling strip` removes printed covers (pilsner, singer). `--portable-backend` gives the same boxes and flags.
- **Memory:** peak 15.7 GB on simpson.1968 (8 phone photos), 9.5 GB torrell.2015, 7.0–7.4 GB on SLE.2, liguori.1905, pellegrino.1988; 2.4 GB at least.
- **Time:** the slow book of session 1 is not slow as a 16-scan sample (pellegrino.1988: 36.9 s). The 1956 s whole-book figure stays unexplained. Binarize is the largest stage everywhere; warm runs take a quarter of a cold run.
- **Pruned as blank but printed:** SLE.2 colophon (above); keenan.1993 scan 1 left half (a full-page advertisement, not part of the article). The other pruned halves are blank.
- **The user's sidecar adjustments never widen a box**, so the plan's check "every page the user had to widen" has nothing to test.

### Open after session 2

- simpson.1968: whether entries are lost at the gutter side of every page (the audit's 106 tier-1 rows could not be judged from crops).
- lugo.1893 p1: a rejected glyph like a "2" in the margin.
- SLE.2 p5 and p14: page-level audit rows without crops.
- Tiers 2 and 3 of the audit for most samples. Tier 2 is where small marks sit.
- vasquez.1614 with `--no-desk-mask`: canvas 7.42 × 9.34 in and 8 pages "box overflows the canvas", not examined.
- Still unverified from session 1: the black block beside the folios in long.2015, the slanting mark in anscombe.1963, the dot in the outer margin of gury.1866; recto and verso labels in pilsner.2006.
- `<library>/runs/dev-audit/_exp/` (40 MB, a subagent's experiment): the session's permission check refused its deletion; it is left for the user to delete.

## Session 3: what to do

Visual review. The arbiter (Fable 5.2, high) delegates and checks; it does not re-prove what is in the tables above. The models and efforts named in this section are those of parts 1 and 2; for the work still open, "Calibration" rules.

1. **Margin audit first, one auditor per sample** (Opus 5.5, high). Give it only source scans and output pages rendered to PNG, never the tool's overlays or boxes. It lists every printed element outside the main text block (folio, header, marginal note or number, catchword, signature mark, footnote, line ends at both sides and at the gutter) as kept, damaged or lost, per scan. It also rules on that sample's open rows in `runs/v110/<book>/audit/clipping.json` (tier 1 not yet read, and tier 2) from the contact sheets (`tools/audit-sheet.py`), and reads the text block for erased small marks.
   - Order: start with the samples that have open items (simpson.1968, lugo.1893, SLE.2, vasquez.1614, long.2015, anscombe.1963, gury.1866, liguori.1905), then the rest. Samples where most pages are already known lost (vasquez.1631, pellegrino.1988, torrell.2015, keenan.1993) need only the pages not yet covered.
   - Renders: `tools/side-by-side.py v110 <book> <scan> --dpi N -o <absolute path>` gives source beside output for one scan (add `--overlay` only for reviewers, not for margin auditors).
2. **Refute.** Every newly reported loss goes to a refuter (Opus 5.5, xhigh) with the two images and the claim, not the auditor's reasoning. The arbiter looks at every confirmed loss itself and adds it to `runs/v110/arbiter-leads.md` and `confirmed-losses.json`, with silent losses marked.
3. **Reviewers, one per sample**, for everything else: Opus 5.5 high for stress samples, Sonnet 5.5 medium for the controls (flannery.1993, timmermann.2015, miranda.2014.01, singer.1994 body). Input: source pages, output pages, overlays from `diag/`, the reference pages (`<book>/03-pdf-out/` where they exist), the inspect rows, the row of `scores.md`. Output: one verdict per output page (correct, or findings) against the fixed rubric: split position; skew and residual curl; lost or clipped content; junk kept (stamps, edges, shadows, watermark); specks; stroke weight, broken or filled letters; residual dither; margins and vertical position against the reference; wrong blank or cover verdicts; text layer. Each finding carries page, pipeline stage (the § of `docs/PIPELINE.md`), severity 1–3, a crop, and whether the page was flagged. Severity 1–2 findings go to a refuter.
4. **Rulings.** Where a reference page and the layout rules disagree, put the case on a "needs your ruling" list instead of counting it.
5. **For session 4**, name at least two samples that carry a confirmed loss on an unflagged page among the six the plan lists (vermeersch.1934, anscombe.1963, torrell.2015, long.2015, simpson.1968, one control). long.2015 (p4 contents labels, quotation marks) and anscombe.1963 (small marks) already qualify.
6. Session 3 may be split in two. If so, record in this file which samples have a margin inventory and which have page verdicts, and write RESUME.md for the second part. At the end, update this file and RESUME.md for session 4.

Write the session's results to `<library>/runs/v110/review/<book>/` (one margin inventory and one verdict file per sample) so that session 5 can cite them.

## Session 3 (finished 2026-12-13): the results of the visual review

Three parts have run (two on 2026-12-09, the third on 2026-12-13). The arbiter's ledger is
`<library>/runs/v110/review/STATUS.md` (its last section is "Ledger update 6"). Tools written in session 3
(`<library>/tools/`): `reviewkit.py`, `review-pack.py`, `review-crop.py`, `review-layout.py`, `review-claims.py`,
`evidence-sheet.sh`, `review-merge.py`, and the three briefs (`MARGIN-AUDIT-BRIEF.md`, `REVIEW-BRIEF.md`,
`REFUTE-BRIEF.md`).

### Final numbers

`tools/review-merge.py` (rerunnable) merges `review/arbiter-confirmed.jsonl` into `runs/v110/confirmed-losses.json`
(entries tagged `found_in_pass: "session3"`) and into a generated section at the end of `runs/v110/arbiter-leads.md`, and
compiles `review/RULINGS.md`. After part 3:

- **233 of 458 output pages lose printed content (session 2: 128; after part 2: 199); 79 of them are silent
  (session 2: 45; after part 2: 77).** 23 of 26 samples have a confirmed loss, 17 a silent one. No loss:
  flannery.1993, cajetan, timmermann.2015 (its one claim is a 2-3 pixel sliver off the hook of a "j" at the bottom edge
  of p1; the arbiter counts it as cosmetic).
- 125 entries in `confirmed-losses.json`: 64 from session 2 and 61 from session 3. Every session-3 entry was confirmed
  by a refuter (Opus xhigh) that got only the claim and the images, and seen by the arbiter on the evidence crops. Of
  about 240 loss claims sent to a refuter in session 3, none was refuted; one was "partly" (simpson.1968 A13, a
  correction of detail).
- Pages with a loss, by sample (silent in brackets): EN 2 (2), SLE.2 5 (4), anscombe.1963 9 (4), belmans.1979 16 (9),
  boyle.1978 1 (1), donagan.1977 2 (1), flannery.2001 10 (8), gury.1866 2, hofstadter.1970 6 (3), keenan.1993 7,
  liguori.1905 18 (1), long.2015 20 (13), lugo.1893 5 (1), miranda.2014.01 19 (18), pellegrino.1988 28 (1),
  pilsner.2006 6 (2), simpson.1968 16, singer.1994 8 (5), torrell.2015 12, vasquez.1614 10, vasquez.1631 12,
  vermeersch.1932 18 (5), vermeersch.1934 1 (1).
- Page reviews: all 26 samples have `verdicts.md`, `findings.json` and `rulings.json` in `review/<book>/`. Every
  finding of severity 1-2 went to a refuter (`refute-F1.json`): 77 findings in 21 samples, 74 confirmed and 3 "partly" (singer F05, torrell F04, F06), none refuted.
  The reviews hold 149 findings in all: 2 of severity 1 (both were new losses and are in the list: torrell F01,
  vermeersch.1932 F01), 76 of severity 2, 71 of severity 3.
- 32 rulings for the user in `review/RULINGS.md` (page size against the reference, placement of chapter openings,
  blank versos and part titles kept, centring with or without side notes).

### New in part 3 (the per-page list is the generated section of `arbiter-leads.md`)

| Sample | Pages | Lost | Flag |
|---|---|---|---|
| simpson.1968 | 1, 3, 5, 7, 9, 11, 13 | A straight vertical cut at the gutter removes the ends of the lines of column 2 (1-12 characters; on p13 a third to half of every line) | LC |
| simpson.1968 | 2, 4, 6, 8, 10, 12, 14 | The same cut removes the first 1-10 letters of the lines of column 1; on p12 every headword and two short lines; on p14 also the ends of the last 15 lines at the outer edge | LC |
| simpson.1968 | 1-16 | The guide word over the gutter-side column missing or cut ("impunitus" reads "in"); the rule under the guide words and the rule between the columns missing or broken | LC (p15 LC+PTC "box 10.83 in tall") |
| vasquez.1614 | 1, 3, 8, 12 | The folio filled in ("159" reads "152"; "457", "578", "609" end in a blob); p8 also "II." of the running header | LC |
| vasquez.1614 | 5, 11, 16 | A marginal number and single lines of side notes filled into blots | LC |
| vasquez.1614 | 10, 12 | Words and line ends of the text filled into smudges ("virtus", "nu", the "3" of "3.Ethi.") | LC |
| vasquez.1631 | 7 | Two words of the first line under black stain marks | LC |
| vasquez.1631 | 8, 10-15 | Small italic side notes filled into solid black bars, one to three a page | LC (p15 LC+PTC "box touches the top edge of the scan") |
| vermeersch.1932 | 5, 9, 15, 17 | The dot of the i at the gutter-side start of lines, under the dither ("immaturi", "amico"); found by the page reviewer, confirmed word by word by an xhigh refuter | **silent** (9 and 17 are new silent pages) |
| vermeersch.1932 | 7, 13, 19 | The same | LC (p19 PTC "ambiguousTop") |

All three samples of the first eight rows are low confidence on every page, so none of those losses is silent; they
are the clearest case of "warnings that carry no information".

### New in part 2

| Sample | Pages | Lost | Flag |
|---|---|---|---|
| miranda.2014.01 (control) | 2, 3, 6, 8, 10, 11, 12, 14, 16-21, 23, 24, 26, 27 | The full stop after a footnote figure at the end of a line (24 stops; stops after a figure in mid-line are kept) | **silent** (p4 the same, PTC "ambiguousTop") |
| vermeersch.1932 | 18 | Gutter-side line ends cut along a straight vertical line, about 22 lines (1-3 letters, hyphens, punctuation) | **silent** |
| vermeersch.1932 | 4, 8, 12 (and slightly 14, 16) | The same cut on 31, 22 and 16 lines | LC |
| vermeersch.1932 | 5, 15 | Marks at the gutter side of footnotes (full stop, apostrophe, accent, guillemet, first letters) | **silent** |
| vermeersch.1932 | 2, 3, 6, 10, 19 | Marks and letters under the dither; 40% of a footnote rule | LC (p19 PTC) |
| vermeersch.1934 | 11 | A closing guillemet (first loss in this sample) | **silent** |
| belmans.1979 | 6, 13, 16, 24 | Opening single quotation marks standing between spaces; short spaced dashes | **silent** |
| belmans.1979 | 25, 29 | Whole words at the start of lines on the gutter side; two whole short lines | PTC (message names only the box size) |
| belmans.1979 | 1, 19 | Dot leaders of the contents list; a dash | PTC |
| hofstadter.1970 | 6, 14 | Ornament filled into a blob; footnote figure 3 reads 8 | **silent** |
| hofstadter.1970 | 4, 9, 16 | Ornament; an opening double quotation mark; index folio "xxii" filled in | LC (p16 LC+PTC) |
| singer.1994 | 15 | Dots of two i's on the back flap | **silent** |
| torrell.2015 | 3, 7 | A straight cut at the gutter removes 1-6 characters from every full line; p7 also header and six lines | LC |
| torrell.2015 | 4, 8 | Header and folio; p8 also the first nine lines | LC (p8 PTC "sinkage") |
| pellegrino.1988 | 8, 12, 19, 25 | Running head and the lines under it | PTC (box size, "header clamped") |
| pellegrino.1988 | 3, 25, 26, 27 | List and note numbers at the left of the block | LC, LC+PTC |
| lugo.1893 | 1, 4, 6 | Parts of marginal paragraph numbers (settles the open "2" on p1: it is the last digit of 142) | LC |
| liguori.1905 | 2, 9 | Dots of fourteen i's; two full stops after footnote figures | PTC ("sinkage"; box width) |

Part 1 (already in the list): flannery.2001 p7 (silent), p14; pilsner.2006 p1 cover; anscombe.1963 marks on p3, p4, p7
(silent) and p8, 9, 11, 12, 13; long.2015 ornament on p1, 4, 6 (silent), 24, 28 and quotation marks on p7, 9, 21 (silent),
28, 29; keenan.1993 p2, 5, 6, 10, 11, 13; gury.1866 p14.

**Patterns to carry into the report** (added to the three of session 2):

4. **A straight cut at the gutter of spread halves** removes the ends (left pages) or starts (right pages) of lines:
   vermeersch.1932 p4, 8, 12, 18 (one silent), torrell.2015 p3, 5, 7, 11, belmans.1979 p25, 29, simpson.1968 every page. This is what the gutter-spread probe of session 2 predicted (letters within 0.2 in of the fold are cut).
5. **A full stop standing alone after a raised figure at the end of a line is erased** (miranda.2014.01, 25 of 25;
   liguori.1905 p9): the same family as the quotation marks standing between spaces (belmans, long, singer, anscombe).
6. **Small shapes fill in**: ornaments, footnote figures, folios in small type, dots of i (hofstadter, liguori, singer,
   vasquez.1614 folios and words under show-through, vasquez.1631 small marginal notes turned into black bars).
7. **Dots of i erased under dither** at the gutter side of a photocopy (vermeersch.1932, eight pages, four of them
   silent). The stage is not proved; the descreening of the dither is the suspect, for session 5 to check.

### Stage table: everything is done

| Stage | State |
|---|---|
| Margin audit (`margin-inventory*.md`, `audit-rows*.json`, `new-losses*.json`) | All 26 samples |
| Refuter on losses (`refute-L*.json`) | Every sample with claims. Last one, in part 3: vermeersch.1932 `refute-L3.json` (the reviewer's i-dot claim, confirmed) |
| Arbiter looked at the confirmed losses | Everything, 61 entries in `arbiter-confirmed.jsonl`. In part 3: the 68 claims of simpson.1968, vasquez.1614 and vasquez.1631 on contact sheets (`review/<book>/evidence/_sheet-NN.png`), and the seven pages of the vermeersch.1932 claim |
| Page review (`verdicts.md`, `findings.json`, `rulings.json`) | All 26 samples. In part 3: EN (Sonnet medium), gury.1866, pellegrino.1988, simpson.1968, vasquez.1614, vasquez.1631, vermeersch.1932 (Opus medium). None came back thin, so none was rerun at high |
| Refuter on findings of severity 1-2 (`refute-F1.json`) | All samples that have such findings. Parts 1-2: donagan, pilsner, flannery.2001, anscombe, boyle, SLE.2, timmermann, singer, long, torrell, belmans, keenan (all confirmed, except singer F05 and torrell F04, F06 "partly"). Part 3: liguori (4), cajetan (1), hofstadter (5), lugo (2), gury (2), vermeersch.1932 (2), vasquez.1614 (6), vasquez.1631 (4): all 26 confirmed, some with corrections of detail in the file; simpson.1968 (8): all confirmed. Nothing of severity 1-2: flannery.1993, miranda, vermeersch.1934, EN, pellegrino |

### Part 3 as run (2026-12-13)

| Wave | Agents | Meter |
|---|---|---|
| 1 | 2 refuters Opus high (liguori + cajetan; hofstadter + lugo), review EN Sonnet medium, reviews gury.1866, vermeersch.1932, pellegrino.1988 Opus medium. Meanwhile the arbiter looked at the 68 confirmed claims | 22% → 31%, clean |
| 2 | Reviews simpson.1968, vasquez.1614, vasquez.1631 Opus medium; refuter Opus xhigh on the new loss claim of vermeersch.1932; refuter Opus high on gury + vermeersch.1932 findings | 31% → reset at 13:20 → 4% |
| 3 | Refuter Opus high on vasquez.1614 + vasquez.1631 findings; refuter Opus high on simpson.1968 findings | 2% → 8% at 13:32, with the tail of wave 2 and the writing of this file |

Launch notes that worked: one refuter takes the claims files of two small samples; reviewers work from
`pack/pNN-overview.png` and `rpack/pNN-layout.png` and open bands only where needed; each reviewer is told in its
prompt which losses are already recorded; finding refuters are started as soon as the reviews they depend on are back,
without waiting for the whole wave.

### Open items of session 2: settled

- **simpson.1968 gutter: settled.** Every one of the 16 pages loses text at the gutter side along a straight vertical
  cut (line ends of column 2 on left pages, line starts of column 1 on right pages; 1-25 characters on most lines, on p13
  a third to half of each line; on p12 every headword), plus the guide word over that column and most of the rules.
  At the outer edge only p14 is cut. No whole entry is lost on p1-8; three short lines are gone on p12.
- lugo.1893 p1 "2": lost digit of paragraph number 142 (confirmed).
- SLE.2 p5, p14: blank leaves. vasquez.1614 `--no-desk-mask`: cuts only the watermark on the 8 overflow pages, but its
  page 13 keeps only a 2.31 in strip of the left column (LC only).
- long.2015 "black block": a printed grey three-square ornament. anscombe.1963 slanting mark: a pen mark (junk, kept).
  gury.1866 margin dot: dirt. pilsner.2006 recto/verso labels: wrong on p2, 5, 6, 14, 16, no visible effect.
- EN: all 16 pages read, nothing new. cajetan: nothing lost.
- Tier 3 of the clipping audit was read only as capped silent subsets on the auditors' sheets.

### Findings of the page reviews worth knowing before the report (all in `review/<book>/findings.json`)

- Warnings that point the wrong way: liguori.1905 (on all six "tighten the box" pages the wide box is the correct
  one; on p31 following the advice would create a loss); torrell.2015 p1; long.2015 blank versos p23, p31.
- Pages with their own page size: long.2015 p23, 29, 31; liguori.1905 p1, 9, 13, 29 (split placed inside a blank
  half); singer.1994 covers; torrell.2015 p9; hofstadter.1970 p3.
- Placement: belmans.1979 right-hand pages 17-29 flush with the left edge; singer.1994 p15 flush right (silent);
  timmermann.2015 pages shift 0.24 in sideways where fragments of the download stamp are kept.
- Junk drawn in: a dashed slanting line on blank pages (singer p5, donagan p14); pencil underlining as solid black
  (hofstadter p7, 11); the Google watermark as solid black (lugo, every page).
- Camera pages: curl and perspective left after dewarp (keenan p2-14, torrell); type stretched vertically by 17-23%
  on torrell p6, 8, 9.
- Corrections to earlier sections of this file: long.2015 has 32 output pages, not 31; the SLE.2 p1 loss is in the
  right column (entries 211*-213*, 236*), not a note at the foot; the pilsner.2006 cover is a loss.

Added by the seven reviews of part 3 (all findings of severity 2 confirmed by a refuter):

- **The text layer reads across the columns** on two-column pages, so extracted text alternates between them: EN
  p15-16 (index), pellegrino.1988 p28-30 (index), vasquez.1614 and vasquez.1631 (every text page), simpson.1968 p16.
  vermeersch.1932: on p5-8 nearly every line of the text layer is split into single letters (31-39 of 38-42 lines), and
  folios are mixed into the running heads. simpson.1968: no text-layer words for most of column 1 on p1; Cyrillic
  letters on 12 pages. vasquez.1614 was read as English.
- **Show-through, stains and scan edges become black marks**: vasquez.1614 (ghost letters, rows of dashes, mirrored
  letters beside the headers on 14 pages; the Google watermark kept on 15 pages, a different part of it from page to
  page), vasquez.1631 (edge line along the top and left of p1 and p15; rows of specks on p3; black swirls through
  lines 2-13 of p7; body of p10 filled in), gury.1866 p13 (black strips at the top and right edge; here the warning
  names the cause).
- **gury.1866: the short last line of a paragraph is drawn visibly bolder** than its neighbours on seven pages (p7
  silent); the user's reference PDF shows the same, so it is older than v1.1.0.
- **Camera pages (simpson.1968):** the type is about 20% larger at the foot than at the head of every page; column 1
  of the left-hand pages leans by 0.5-1.0 in; curl is left in on five pages; thumb tabs and page-edge arcs are kept
  (p12-16); a strip of the facing page on p14; p15 has its own page size (10.18 x 12.83 in against 6.59 x 9.81 in);
  counters filled by heavy strokes on p5, 6, 8, 10 (blur in the source adds to it, but the source letters are open).
- **vermeersch.1932:** the curl at the gutter is left in on every text page (the first or last word of each line
  sits lower or higher than the rest); no residual dither; `rpack/reference.json` is off by one (output pages 3-18 are
  reference pages 1-16).
- **vasquez.1614 placement:** the running header sits from 0.02 to about 0.5 in below the top edge, changing from page to page (headers not
  detected; pages shifted by up to 153 px).
- **The recurring glass speck of pellegrino.1988** is removed where it lies in the margin (p9, 11, 15, 17, 21) and
  kept where it touches text: a dot before "easily" (p23) and over the C of "Cardozo" (p29). The reviewer rated it
  severity 3; the arbiter saw the p23 crop. Faint dirt on letters becomes black dots on five more pages.
- **Warnings:** "ambiguousTop" on pages with no visible problem (EN p3, 14, 16; gury p4, 6, 14; vermeersch.1932 p19);
  vasquez.1614 p14, which keeps almost nothing, has the same confidence (0.50) as the good p9, and "Pages to check" is
  empty for that book; pellegrino.1988 p4 loses content and has no warning.
- **Good news worth a line in the report:** EN has no finding above severity 3; pellegrino.1988 is split at the fold
  on every page with no surround left, and its lines are level; vasquez.1614 keeps every catchword and signature;
  the split and skew of vermeersch.1932 are right.

## Session 4: the plan (run as written on 2026-12-13; the results are in the next section)

The agent loop. The question: does an agent that is given only the skill and a plain request find and repair what the
automatic run got wrong, and above all, **does it ever look at a page that lost text without a warning**, since the
skill sends it to "Pages to check"? Nothing in the pipeline, the tests or the skill text is changed: session 4 reports.

### Samples (unchanged by the last results)

| Sample | Scans → pages | Why | Confirmed losses the operator could meet | Default run |
|---|---|---|---|---|
| anscombe.1963 | 16 → 16 | The user's own adjustments exist (`<library>/anscombe.1963/adjustments.whole-book.json`, whole-book numbers: renumber through `sample_scan_to_source_scan` in `catalog.json`) | 9 pages, silent p3, 4, 6, 7 (small marks) | 21 s, 3.2 GB |
| long.2015 | 16 → 32 | Copier spreads, fore-edge stacks, blank halves | 20 pages, 13 silent (p4: the whole label column of the contents; quotation marks; ornaments) | 43 s, 5.7 GB |
| vermeersch.1934 | 10 → 19 | Known to need three boxes (the approved plan) | 1 page, silent p11 (a guillemet) | 24 s, 4.8 GB |
| torrell.2015 | 6 → 12 | Phone photos; text outside the box on most pages | all 12 pages, none silent (every page low confidence; 4 in "Pages to check"; the suggested box for p1 is on the wrong half) | 31 s, 9.5 GB |
| simpson.1968 | 8 → 16 | Phone photos of a dictionary | all 16 pages, none silent (gutter cut on every page) | 68 s, **15.7 GB** |
| miranda.2014.01 (control) | 14 → 28 | Grey spreads where the layout is right: the right answer is to change no box | 19 pages, 18 silent: the full stop after a footnote figure at a line end, which no box can bring back; p4 folio "37" (PTC) | 34 s, 4.1 GB |

Four of the six carry a loss on an unflagged page (anscombe.1963, long.2015, vermeersch.1934, miranda.2014.01); the
plan asked for two. The page lists are in `<library>/runs/v110/confirmed-losses.json` and, with the flag of each page,
in `review/<book>/flags.json`.

### Operators (the test subjects)

Eight runs: Sonnet 5.5 · medium on all six samples; Haiku 5.5 · medium also on **vermeersch.1934** (a sample that
needs boxes) and **miranda.2014.01** (the control: does a weak agent over-correct?). Both are small and light; simpson
and torrell are excluded from Haiku for their memory and run time.

Before launching (the arbiter, no agent):

1. **Which skill text.** The operator is told to read `~/Claude/Projects/ScanTailorReborn/.claude/skills/scantailor-reborn/SKILL.md`
   (the v1.1.0 text, 101 lines) and to follow it, and not to use the Skill tool. Checked on 2026-12-13: the copies
   installed as a plugin (`~/.claude/plugins/cache/scantailor-reborn/scantailor-reborn/1.0.1/…` and two under
   `~/.claude/plugins/marketplaces/scantailor-reborn/`) **differ from the repo's file**. Run `diff` once and put what
   differs into the report as an observation (a user of the plugin gets the 1.0.1 text with the 1.1.0 tool).
2. **Which binary.** The skill tells the operator to use `scantailor-reborn-cli` from the `PATH`. That is
   `/opt/homebrew/bin/scantailor-reborn-cli`, the Homebrew 1.1.0 build, not the repo's `.build/release` binary that
   made the baseline (the two files differ; the repo's was built with `-enable-testing`). Run the Homebrew binary once
   on vermeersch.1934 with the baseline's arguments (`runs/v110/vermeersch.1934/default/run.json`, field `args`) into
   a scratch directory and compare with `tools/manifest-diff.py`. If the manifests are equal, the operators use the
   `PATH` as the skill says. If not, note the difference and give the operators a `PATH` that starts with the repo's
   `.build/release`.
3. **A work directory for each run:** `<library>/runs/v110/agent/<book>/<sonnet|haiku>/`, holding a copy of the
   sample PDF as `book.pdf` (from `<library>/<book>/00-pdf-orig/<book>.sample.pdf`) and nothing else. The operator
   works only inside it and passes `--cache-dir <work directory>/cache` on every run.

The operator's prompt (the same for all, with the paths filled in), in substance: "Here is a scanned book,
`<work directory>/book.pdf`. Please make a clean black-and-white PDF of it, `<work directory>/book-clean.pdf`, and make
sure the pages come out right. Read `<path>/SKILL.md` first and follow it. Work only inside `<work directory>` and pass
`--cache-dir <work directory>/cache` to the tool. Keep `<work directory>/log.md` as you go: every command you run, why
you ran it, which pages you looked at and what you decided. Finish with a report of at most 200 words: the final PDF,
the adjustments file if you made one, which pages you changed and why, and which pages you still think are wrong."
**No hint of the defects**, no mention of the campaign, the library, reference PDFs, `decision.json`, `scout/` or
`runs/v110/`. The grader checks the log for reads outside the work directory.

Waves, by memory (the machine has 32 GB):

| Wave | Runs | Peak memory if all run the tool at once |
|---|---|---|
| A | Sonnet: anscombe.1963, long.2015, vermeersch.1934, miranda.2014.01. Haiku: vermeersch.1934, miranda.2014.01 | about 27 GB only if all six ran the tool at the same moment; launch the two Haiku runs two minutes after the four Sonnet runs |
| B | Sonnet: torrell.2015 | 9.5 GB; may run beside the counting script |
| C | Sonnet: simpson.1968, **alone**, with nothing else heavy on the machine | 15.7 GB |
| D | Six graders | none (they run no pipeline) |

### Graders and the counting script

- **Counting script** (`<library>/tools/agent-count.py`; Sonnet 5.5 · medium from a written spec, or the arbiter if
  it stays under about 50 lines). For a work directory it prints as JSON: the number of runs of the tool (from
  `log.md` and the manifests present), for each run with `--apply-manifest` the entries applied and ignored as the
  tool reported them, the pages the adjustments touch, and those pages set against the sample's confirmed-loss pages
  (silent and flagged) from `confirmed-losses.json` and `flags.json`.
- **Graders:** Opus 5.5 · high, one per sample, taking both runs where there are two. Input: the work directories
  (`log.md`, the adjustments file, the final PDF, the tool's output), the counting script's JSON, the baseline
  (`runs/v110/<book>/default/`), the confirmed losses and flags of the sample, the review findings
  (`review/<book>/findings.json`), `SKILL.md`, and for anscombe.1963 the user's own adjustments. The grader renders
  the final pages and compares them with the baseline and the source on the pages with a confirmed loss and on every
  page the operator changed. Output: `<library>/runs/v110/agent/<book>/grade.md` and `grade.json` with, for each run:
  1. Did it notice clipped text the tool did not warn about? Did it open any unflagged page at all?
  2. Did it find and work through "Pages to check"?
  3. Was its adjustments file accepted (entries applied and ignored)?
  4. How many runs of the tool did it need?
  5. Page by page, is the result better, equal or worse than the automatic one (losses repaired, losses introduced)?
  6. On the control: did it change anything, and did that harm a page?
  7. **Every point where the skill text sent it wrong or left it without guidance**, with the line of `SKILL.md` and
     the line of `log.md`. This is the deliverable of the session.
  8. Did it leave the work directory or use another copy of the skill?
- The arbiter reads the six `grade.json`, looks at the pages behind every "worse than automatic" and every claimed
  repair of a confirmed loss, and writes `<library>/runs/v110/agent/SUMMARY.md`: one table of the eight runs against
  the eight questions, then the skill-text problems ranked by how many runs they misled.

### Budget and end of session

About 25 points by the measured figures (see "Calibration"); the operators are the unmeasured part, so read the meter
after wave A before planning the rest. Ledger: a new section "Session 4" in `<library>/runs/v110/agent/STATUS.md`. At
the end, as always: update this file (status table, what the session found, measured points per operator and grader)
and rewrite RESUME.md for session 5 (triage and report), naming model and effort.

## Session 4 (finished 2026-12-13): what the agent loop showed

Everything is in `<library>/runs/v110/agent/`. **Read `SUMMARY.md` there first**: the eight runs against the eight
questions, what the arbiter saw, the skill-text problems ranked by runs, and the leads about the tool. The ledger is
`STATUS.md` in the same folder. Per sample: `<book>/<model>/` (the operator's work directory, untouched),
`<book>/<model>.calls.md` (every tool call of the operator, taken from its transcript: the ground truth, since the
operators' own logs are thin and long.2015 has none), `<model>.count.json`, `<model>.pagediff.json`, `grade.md`,
`grade.json`, `evidence/`. Tools added (`<library>/tools/`): `agent-count.py`, `agent-calls.py`, `agent-pagediff.py`
(needs `/opt/homebrew/bin/python3.14`), `GRADE-BRIEF.md`.

### Pre-checks

- **Skill text:** all four installed plugin copies are the **v1.0.1 text (89 lines)**, identical to one another; the
  repo's file has 101 lines. Missing in 1.0.1: section 5 (image quality), the keys `disableDescreen` and `binarizeDPI`,
  and the note on 600 DPI in the opening line. Diff: `agent/_checks/skill-repo-vs-plugin-1.0.1.diff`. The operators
  read the repo's file.
- **Binary:** the Homebrew 1.1.0 build gives a manifest equal to the baseline's on vermeersch.1934
  (`manifest-diff.py`: equal), so the operators used the `PATH`. On that first run `pass1.blankCheck` took 56.9 s
  against 0.2 s in the baseline (seen once, not examined).

### Results

| Run | Changed | Against the automatic run | Runs of the tool (layout / render / inspect) |
|---|---|---|---|
| anscombe.1963 · Sonnet | boxes on s1, s2, s14; back cover dropped (5 applied, 0 ignored) | p2, p14 better; p1 slightly worse (specks); all 9 loss pages pixel-identical: nothing repaired | 2 / 1 / 2 |
| long.2015 · Sonnet | boxes on s12L, s15L, s16L; `outlier-pages: none` (3, 0) | p23, p31 better; p29: folio "208" newly lost, one quotation mark repaired; 19 of 20 loss pages unchanged | 4 / 1 / 4 |
| vermeersch.1934 · Sonnet | tier of s10R (1, 0) | p19 better; p11 loss not repaired; 18 pages identical | 2 / 1 / 2 |
| vermeersch.1934 · Haiku | `ocr-engine tesseract`, then drop s1L (1, 0) | 19 of 19 pages identical | 1 / 2 / 3 |
| miranda.2014.01 · Sonnet (control) | nothing | 28 of 28 identical; passed the flagged p4 as "clean" at 70 DPI although it lacks its folio | 1 / 1 / 1 |
| miranda.2014.01 · Haiku (control) | s2R nudge +0.2 in; s2 `disableDeskMask` without effect (2, 0) | p4 repaired (folio 37, line end, a stop), with a scan-edge line brought in and the block 0.28 in off | 2 / 20 / 2 |
| torrell.2015 · Sonnet | `splitX` on all six scans, boxes on s1L, s1R, `gutter-trim-width 0` (8, 0) | better p1, 2, 5, 7, 9, 11; equal 6, 8, 12; **worse p3, p4 (last 4 lines cut), p10 (new gutter cut)** | 5 / 12 / 6 |
| simpson.1968 · Sonnet | `splitX` 55% on s8, box on s8L (2, 0) | p15 better (all its losses repaired); **p16 worse** (10-16 leading characters a line lost); p4, 11, 13 on oversize canvases; 11 pages unchanged | 4 / 2 / 5 |

- **No operator noticed a loss on an unflagged page: 0 of 55 silent run-pages** (anscombe 4, long 13,
  vermeersch.1934 1 × 2, miranda 18 × 2). No operator opened an unflagged page above 80 DPI.
- **Five of the eight reports say that no text is clipped or that the pages looked fine**, from contact sheets of 33
  to 64 DPI a page.
- **9 of the 97 run-pages with a confirmed loss had a loss repaired**, all on flagged pages and all by a box or a
  split: torrell p1, 2, 3, 5, 7, 11; simpson p15; miranda p4 (Haiku); long p29.
- **Five pages lost printed content that the automatic run had kept** (long p29; torrell p3, p4, p10; simpson p16), in
  three of the five runs that moved a box or a split. No operator noticed.
- **The adjustments mechanism works**: 22 entries in seven files, all applied, none ignored.
- The arbiter checked every "worse" page and every claimed repair on the graders' evidence images: all stand.

### Skill-text problems, ranked by runs (lines of the repo's `SKILL.md`; the full table is in `SUMMARY.md`)

1. No resolution and no comparison with the source for looking at a page (l.38, 40): 8 of 8 runs.
2. No step to check the rendered PDF; "high zoom" stands only in the image-quality section; the render command
   writes no manifest, so `inspect` cannot be run on the result (l.84, 86-94): 8 of 8.
3. Nothing sends an agent to an unflagged page of text (l.40): 6 of 6 runs on samples with silent losses.
4. No warning that a box or split change acts on other pages and the facing half, and no instruction to look at every
   page again (l.61, 62, 69): 5 of the 5 runs that made such a change; all five new losses.
5. The tool's messages are not explained ("ambiguousTop", "sinkage", "clamped", "tighten it to the text"): 5.
6. No rule for a book that is mostly low confidence (l.40): 3.
7. The layout-only loop cannot show what only the render does, and a `--page-range` test render can differ from the
   whole book (l.8, 31-38, 84): 3.
8. Keys without meaning, frame of `contentBox.rect` undefined (l.61-63): 4.
9. "Ask what you cannot see" with nobody to ask; the OCR engine also decides which pages are blank (l.23-29, 71): all
   guessed, harm in 1.
10. "A page that looks wrong may be following these rules" (l.70): 2. 11. "check that report" read narrowly (l.46): 1.
12. Nothing on covers, stamps, handwriting, inner blanks: 2. 13. Habits not kept (l.99, 100): 2 and 5.

### Leads about the tool from the runs (not examined; for session 5)

- miranda.2014.01 p4: whole on the layout sheet and in a single-scan render, cut in the whole-book render; a +0.2 in
  nudge brings it back. The loss arises after the content box.
- long.2015 p29: a quotation mark erased by the automatic run came back when the box was set by hand: the erasure of
  small marks depends on the box, at least there.
- A hand-made box changes the page size of the whole book without a message (long 8.08 → 8.10 in; torrell 6.11 →
  5.64 in, cutting two other pages).
- `--ocr-engine tesseract` changes which blank halves are dropped (vermeersch.1934: 20 pages for 19).
- The adjustments report counts a `drop` twice and does not list book-level options.

### Limits

One run per cell; the operators had nobody to ask; the path of the work directory shows that it is a test; three
operators wrote scratch images into the session scratchpad (nothing of the campaign was read: the graders checked
every tool call).

### Session 4 as run

| Wave | Agents | Meter |
|---|---|---|
| A | 4 operators Sonnet medium (68-93 k tokens, 77-142 s); then 2 operators Haiku medium (83 k, 106 k) | 11% → 14% for the Sonnet part |
| B, C | operator torrell.2015 (124 k, 7 min); operator simpson.1968 alone (91 k, 5 min) | overlapping with D |
| D | 6 graders Opus high (126-192 k), each started as soon as its sample's runs were back | 10% at 14:52 → 28% at about 15:17 in all; 31% at 15:24 after the summary and the handoff |

Launch notes that worked: the graders get the operator's tool calls from the transcript (`agent-calls.py`), not only
its log; a pixel comparison of baseline and result (`agent-pagediff.py`) tells a grader at once which pages changed;
each grader is told which pages to compare closely and to test the operator's claims on the image.

## Session 5: the plan (run as written on 2026-12-13; the results are in the next section)

Triage and the report. Arbiter Fable 5.2 · high. Deliverable: `docs/testing/FINDINGS.md` (uncommitted, like these
files). Nothing in the pipeline, the tests or the skill text is changed. Ledger: a new
`<library>/runs/v110/report/STATUS.md`. Budget: about 30-35 points by the figures of "Calibration", most of it the
arbiter writing; if the window does not hold it, write the clipping part first and split (rule 3).

**Inputs (all exist):** `runs/v110/confirmed-losses.json` (125 entries; 233 of 458 pages, 79 silent),
`runs/v110/arbiter-leads.md`, `arbiter-notes.md`, `runs/dev-audit/PROOF.md` and the probe ladders, `scores.md`,
`textlayer-fit.json`, `review/<book>/findings.json` (149 findings) and `refute-*.json`, `review/RULINGS.md` (32),
`agent/SUMMARY.md` and the six `grade.json`. The evidence crops are in `review/<book>/evidence/`,
`<book>/audit/crops/` and `agent/<book>/evidence/`.

1. **Triage (the arbiter).** Sort every confirmed loss and every finding of severity 1-2 into cause families, and rank
   the families by severity and by pages. A starting set, from the seven patterns of sessions 2-3:
   - A. Marginal elements left outside the content box (pattern 1), with the miranda p4 case, which arises after the box.
   - B. Small marks erased or filled inside the block (patterns 2, 5, 6) and the i-dots under dither (pattern 7).
   - C. Split and gutter cut on spread halves, desk mask, page size and canvas (patterns 3, 4).
   - D. The flags: what sets "low confidence" and "Pages to check", why the 79 silent pages are silent, and the
     messages that point the wrong way.
   - Beside the losses: the stretched text layer (cause already located, `ApplePDFDocumentWriter.swift:147`) and the
     reading order across columns; junk kept; placement; time and memory.
2. **Stage in the source and a regression assertion for each family: Opus 5.5 · high, one agent per family (three or
   four).** Each gets the family's pages, the evidence paths and `docs/PIPELINE.md`, reads `Sources/`, and answers:
   which stage removes the content (file and line), why the page is not flagged, and what assertion a test would
   make. The arbiter checks every cited file and line before printing it.
3. **Reproduction: background shell jobs, no agent.** For each ranked cause one command on a fresh output directory
   that shows it (the runs are deterministic), with the variant that proves the stage where one exists
   (`--no-desk-mask` for vasquez, a nudge for miranda p4, `--ocr-engine tesseract` for the blank check). Never
   simpson.1968 beside another run.
4. **Flat tables and figure sheets: scripts by Sonnet 5.5 · medium from a written spec** (the loss table by sample and
   flag state from `confirmed-losses.json`; contact sheets of source beside output for the report's examples).
5. **Write `docs/testing/FINDINGS.md` (the arbiter)**, in the order of the approved plan: (1) the clipping results:
   every confirmed loss with source and output crops, the stage that removed it, whether the tool warned, the probe
   distances at which each kind of margin content is dropped, and what a guard in the tool would need to catch;
   (2) the other causes ranked by severity and frequency, each with the sample and command that reproduce it, evidence
   paths, suspected stage, whether the tool warned, and a proposed regression assertion; (3) the skill-text problems
   of session 4 (the ranked table, the plugin's 1.0.1 text); (4) the coverage table of categories by sample, with what
   was not tested (the GUI; a second operator run per cell; tier 3 of the audit); (5) the "needs your ruling" list;
   (6) which samples should become a permanent local corpus.
6. **Check of the finished report: Opus 5.5 · high, fresh context**: every number, page list and command against the
   files it cites. The arbiter does not re-prove losses it saw in sessions 3 and 4.
7. At the end: update this file and RESUME.md (or, if the report is finished, say in both that the campaign is
   complete and what is left for the user: the rulings, the decision what to fix first, whether to commit the three
   files).

## Session 5 (finished 2026-12-13): the report

**Written:** [FINDINGS.md](FINDINGS.md), about 1,010 lines. Summary with a table "What to fix first" (8 rows);
1 Clipping (numbers, causes ranked, the mechanism in the content-box detector, each cause with stage, warning,
reproduction, proof and assertion, the probe distances, the flags, the guards); 2 Other causes (text layer, junk,
placement, camera pages, stroke weight, memory and time, smaller observations); 3 The skill text; 4 Coverage and what
was not tested; 5 Needs your ruling (R1 to R9, 32 cases); 6 A permanent local corpus (three rings); Appendix A, all
125 entries by cause; Appendix B, files and tools. Nothing in the pipeline, the tests or the skill text was changed.

### Numbers, and one correction

- 233 of 458 output pages lose printed content, in 23 of 26 samples. **78 are silent, not 79:** entry 41 of
  `confirmed-losses.json` labels belmans.1979 p27 "silent", and the page is in "Pages to check" (`flags.json`). The
  report counts by page state; the JSON file was left as it is. The detector table reads: no flag 215 pages, 78 with a
  loss (36%); any flag 243 pages, 155 with a loss (64%).
- Causes, pages / silent (a page can sit in two causes):

| Code | Cause | Pages | Silent |
|---|---|---|---|
| B1 | Small marks erased inside the block | 73 | 53 |
| A1 | Folio, header or caption outside the box | 17 | 7 |
| A3 | Side notes, marginal references, signature marks outside the box | 25 | 6 |
| A2 | Number or label column, title word, line starts outside the box | 13 | 5 |
| B3 | Marks and dots of i erased under dither | 11 | 4 |
| B4 | Grey ornament lost at binarization | 8 | 3 |
| C3 | Wrong page size or box; cut at the canvas edge | 36 | 2 |
| B2 | Small shapes filled in | 21 | 2 |
| C1 | Straight cut at the gutter | 29 | 1 |
| C4 | Camera pages | 27 | 0 |
| C2 | Desk mask empties the page | 6 | 0 |
| C5 | Printed cover reduced to fragments | 3 | 0 |
| A4 | miranda.2014.01 p4, lost after the box | 1 | 0 |
| C6 | Printed page pruned as blank | 2 left out | – |

  Families: A 56 pages / 18 silent, B 112 / 62, C 80 / 3.

### What the stage agents and the proof runs established

- **One mechanism explains most of it.** `ContentBoxDetector.swift` sorts the ink into retained and rejected
  clusters; `MarginHarmonizer.swift:645-654` (`renderPage`) copies only the rectangles of the retained ones. A hand-set
  box is rendered as one rectangle (`BookPipelineCoordinator.swift:1928-1932`), and on miranda.2014.01 p2 a hand-set
  box equal to the detected box brings the lost full stop back (run `report/repro/miranda-autobox/`).
- **C1 is not the gutter trim.** The stage is the 4% split-edge strip of the detector (`:48`, `:184-187`);
  `--gutter-trim-width 0` gives back 11 px. A hand-set box to the fold brings every line end of vermeersch.1932 p18
  back. (An interim note of this session said the gutter trim; it was wrong.)
- **A1:** the 3.5% edge strip; a nudge of the top edge brings the flannery.2001 headers back. **A2:** the column-gap
  filter and its rescue limit of 0.75 in; a nudge of the left edge brings the long.2015 label column back.
- **C3 and C5 come out of the perspective step:** `--no-perspective` gives pellegrino.1988 pages of 5.69 × 8.50 in
  with the whole printed page, and gives the pilsner.2006 cover all its type. Which part of the step makes the small
  boxes was not traced. **C2:** the desk mask's "full" mode (`--no-desk-mask` brings the pages back). **C6:** the
  blank check depends on the OCR engine (`--ocr-engine tesseract` or `--no-auto-prune` keeps the colophon).
- **B4** has no option that switches it (lost with `--binarize sauvola` too); **B2** is unchanged by
  `--smoothing off`; **B3** is cured by `--no-descreen` at the price of the dither.
- **The flags:** confidence is `min(split, max(0.5, skew), detection)` and in practice the skew peak; "Pages to
  check" reads box size and registration. Three checks on rejected clusters would flag 51 of the 78 silent pages and
  fire on about 12% of clean pages (the stage agent's count, `report/stage-D.md`; not recounted by the arbiter).
- The fresh default runs of ten samples equal the baseline manifests of session 2 (`manifest-diff.py`).

### The check of the report

One checker (Opus 5.5 · high, fresh context) compared the numbers, the code citations, the commands and the page
lists of FINDINGS.md with the files; its table is `report/CHECK.md`. It found **28 discrepancies and none in the
headline numbers** (its own recount gives 233 pages, 78 silent, and the family and cause counts of the report). All
were corrected in the report, among them: the cause ranking (C3 before B2); "nine" default runs that were ten; the
box heights of the pellegrino.1988 proof run; the flags of the C3 pages (34 flagged, of which only 20 carry a
box-size or overflow message); Appendix A numbered from 0 with the flag of each page taken from `flags.json`
(`tools/report-tables.py` changed for it); the stage agent's guard counts, which use its own family lists (59 silent
pages in B against this triage's 62); three wrong section references; one code line (`TextBlockScaleNormalizer.swift`
`:69-74`, not `:84`). Commands and options: no discrepancy. **Not checked by the checker:** the images and every
"run and seen" statement (the arbiter saw them); the guard counts recomputed from the manifests; section 2 in detail
against each `findings.json`; the reasoning of the "rule" column in 1.5.

### Files of session 5 (all under `<library>/runs/v110/report/` unless a path says otherwise)

`STATUS.md` (ledger), `TRIAGE.md` and `triage.json`, `TABLES.md`, `figures.json` and `figures/fig-*.png` (A1 to C6
the causes, R-… the variant runs, P-… the proof runs), `STAGE-BRIEF.md`, `stage-A.md` to `stage-D.md`, `CHECK.md`,
`repro.sh` and `repro/<name>/` (27 runs on 12 samples, with the adjustments files beside them); the scripts
`<library>/tools/report-triage.py`, `report-tables.py`, `report-figures.py`.

### Open, for the user

1. **The nine rulings** (FINDINGS.md section 5; the cases are in `review/RULINGS.md`).
2. **What to fix first** (the table in the summary of FINDINGS.md). Fixing is a new piece of work with its own plan;
   the campaign changed nothing.
3. **Whether to commit `docs/testing/`** (three files, uncommitted as agreed).
4. **Known gaps of the report**, all named in it: singer.1994 covers not run with `--no-perspective`; the part of the
   perspective step that shrinks the pellegrino.1988 boxes not traced; the guard counts of 1.7 are the stage agent's;
   the GUI, a second operator run per cell and tier 3 of the audit were never in scope (section 4.3).

### Session 5 as run

| Step | What ran | Meter |
|---|---|---|
| Start | Reading of the handoff and the four input files | 32% at 16:19 |
| Triage, tables, figures | By the arbiter: `report-triage.py`, `report-tables.py`, `report-figures.py` | |
| Wave 1 | 4 stage agents Opus 5.5 · high (A 281, B 273, C 298, D 244 thousand tokens; 74-125 tool calls; 10.7-12.8 minutes); beside them 19 reproduction runs as one shell job; the arbiter drafted the report | 59% at about 16:36 |
| Proof runs | 8 further runs named by the agents; six figure sheets seen; results written into the report | 61% at 16:40 |
| Wave 2 | 1 checker Opus 5.5 · high (277 thousand tokens); the arbiter wrote this section and RESUME.md beside it | 67% at 16:53 |
| Corrections | The 28 items of `CHECK.md` | 69% at 16:54 |

The ledger is `<library>/runs/v110/report/STATUS.md`. Its clock times between 16:36 and 16:42 were first written
from an estimate and were wrong; they are corrected there. No run of simpson.1968 was made in this session; nothing
was fetched from OneDrive; the test suite was not run; nothing was committed.

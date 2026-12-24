# Development

## Setup

- macOS 14 or later, Xcode 16 or later (Swift 6).
- `brew install tesseract` (which pulls in Leptonica); `brew install tesseract-lang` for Greek, Latin and Fraktur.
- `swift build -c release -Xswiftc -enable-testing`. Use these flags for CLI runs too, so the tests and the CLI share one build.

## Conventions

- Swift 6 language mode with strict concurrency. Value types first; `Sendable` across tasks.
- Swift Testing (`@Suite`, `@Test`, `#expect`), not XCTest.
- DocC comments on public API.
- New manifest and configuration fields decode with `decodeIfPresent`, so existing manifests keep loading.
- Manual overrides beat automatic detection (see [ARCHITECTURE.md](ARCHITECTURE.md#design-rules)).
- When adding a CLI flag in `parseProcessOptions`, every `case` must advance `i`, or the parser loops forever.

## Tests

Release builds run the image loops about 80 times faster than debug builds. Use [`scripts/test.sh`](../scripts/test.sh):

| Command | What it runs |
| :--- | :--- |
| `scripts/test.sh fast [filter]` | The whole suite in release: about a minute including the build. |
| `scripts/test.sh corpus [filter]` | The same, plus the real-book tests (`SCANTAILOR_CORPUS_DIR`, defaulting to the OneDrive library below). |
| `scripts/test.sh debug [filter]` | The debug suite: slow (10–30 min), but it keeps the `assert` bounds checks in the `BinaryBitmap` and `GrayscaleBuffer` subscripts. Run it occasionally in the background before a release. |

The unit tests make their own PDFs and bitmaps and need no files. Opt-in suites read real scans:

- **`RealCorpusTests`** (`SCANTAILOR_CORPUS_DIR`): short excerpts from flannery.1993, gury.1866, vermeersch.1934, vermeersch.1932, long.2015, SLE.2 and pilsner.2006.
- **`CameraGutterCorpusTests`** (`SCANTAILOR_CORPUS_DIR`): the Simpson 1968 phone photos.
- **`BenchmarkTests`** (`SCANTAILOR_BENCHMARK=1` plus `SCANTAILOR_CORPUS_DIR`): end-to-end runs of Flannery 1993, Vermeersch 1934 and Simpson 1968, scored against the layout checks. `SCANTAILOR_BENCHMARK_OUT` names the folder for the JSON scorecards. Vermeersch is also scored with its small adjustments file.

  ```bash
  SCANTAILOR_CORPUS_DIR="$HOME/Library/CloudStorage/OneDrive-MRC/PDFs-in-the-making" \
    SCANTAILOR_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter BenchmarkTests
  ```

## Corpus

The real books are kept outside the repository, in `~/Library/CloudStorage/OneDrive-MRC/PDFs-in-the-making/<book>/`:

- `00-pdf-orig/` (occasionally `00-jpeg-orig/`) holds the source scans.
- `03-pdf-out/` holds the user's finished PDFs, which serve as layout ground truth.

A reference PDF can itself be wrong. SLE.2's lectio openings hang from the top there, but they should sit on the bottom. When a reference and the layout rules disagree, ask.

| Book | What it tests |
| :--- | :--- |
| flannery.1993 | Clean journal scan: JSTOR cover, tracking footers, blank pages. |
| vermeersch.1934 | Photocopied spreads: dark crease, binding warp, title page beside a blank half. |
| vermeersch.1932 | 200 DPI 1-bit spreads whose gutter and edge shadows are error-diffusion dither. |
| simpson.1968 | Hand-held phone photos at 72 DPI: perspective, curl, desk, uneven light. |
| long.2015 | Fore-edge page stacks, running headers. |
| SLE.2 | Landscape table scan, narrow lectio openings. |
| gury.1866, pilsner.2006 | Headers with a large gap; a thumbnail cover. |

When a stage misbehaves on a book, run `process … --diagnostics-dir d/ --all-diagnostics`. Then read `d/<stem>-lines.json` for the detected lines and anchors.

### The local corpus and its three rings

The stress test of v1.1.0 ([testing/FINDINGS.md](testing/FINDINGS.md)) left a sample library outside the repository, because its samples are cut from copyrighted or licensed scans: `~/Claude/Projects/ScanTailorReborn-samples/` (set `SCANTAILOR_CORPUS` to move it). It holds 26 samples, the baseline run of v1.1.0 (`runs/v110/`, never changed), the synthetic probes (`_probes/`, built by `tools/make-probes.py`) and the tools that run a sample (`tools/run-sample.sh`). The repository holds what checks a run:

| File | What it does |
| :--- | :--- |
| `Tests/Corpus/confirmed-losses.v110.json` | The 125 losses of printed content confirmed by eye in v1.1.0, each with its cause (A1 to C6, as in the findings), its pages and, where the lost ink can be located on the cleaned page, the boxes to look in. Page references and coordinates only, no scans. |
| `Tests/Corpus/claim-boxes.*.json` | Boxes drawn by eye on the cleaned page of v1.1.0 (cleaned px) for the losses whose review claim had no box or a box full of junk: `s3` for causes A1, A4, C1, C3, `s4` for A2, A3. `build-targets` reads every such file and takes the lost components wholly inside them instead of the claim's. Above 60 targets the check is a region (line ends, the foot of a page): it passes when the recovered targets hold 90 % of the ink and are 80 % of the targets. A record without boxes says why the check stays manual. |
| `Tests/Corpus/mark-boxes.*.json` | Print that is not on the cleaned page of v1.1.0 because it was lost earlier (`s9`: small marks of vermeersch.1932 under the dither, the line starts of gury.1866 p9), named by hand: boxes `[x0, y0, x1, y1, inkPx, name]` on the cleaned page of a run (`ref`, default v1.1.0; the check needs that run's cache). `build-targets` gives the page a `mark` check: each place is found by the print around it, the output must hold at least half of the ink there (with `inkPx` 0, the white inside a letter: half of the box white), and every mark must pass; `check` names the missing ones. `entries` holds the note on what was re-anchored, copied into the entry. |
| `scripts/corpus/ring.sh 1\|2\|3 <run-id>` | Runs one ring through the release CLI into `<corpus>/runs/<run-id>/` and checks it. |
| `scripts/corpus/check-losses.py` | `check <run-id>`: every known loss as pass, fail, manual or stale on a run, and the controls (marks that v1.1.0 kept) that must still pass. `page-ink <run-id> --against v110`: for every page, how much of the cleaned page's ink inside the content box is drawn, the pages where that fraction dropped, and the components newly drawn (near a text line, or isolated: the dust to look at). `sheet`: a contact sheet of one entry's targets. `build-targets`: rebuilds the list from the baseline. `check` writes `runs/<run-id>/check-losses.json` and `page-ink` writes `runs/<run-id>/page-ink.json` unless `-o` names another file; the detection and placement checks write only with `-o`. |
| `scripts/corpus/probe-diff.py` | Compares the verdicts of `tools/probe-truth.py` (kept, damaged, lost for every planted item) with the baseline's; no item may get worse. |
| `scripts/corpus/flags-diff.py` | Page counts, low-confidence pages and "Pages to check" against the baseline; pages whose box, placement or page size changed. A control sample must not gain a flag. |
| `scripts/corpus/warned.py` | `warned.py <run-id>`: crosses the list of confirmed losses with the flags of a run. For every page of the list whose loss is not shown to be fixed: is it flagged (low confidence, or listed in "Pages to check")? Prints the pages still silent, the pages that were flagged in the baseline and are silent now (exit 1), and the flags on the controls. `ring.sh` runs it after rings 2 and 3 and writes `warned.json`. |
| `scripts/corpus/check-placement.py` | `check <run-id> [--cases <file>] [--samples a,b] [-o <result>]` asserts, from the manifests of a run (no pixels), where the text block sits on the output page: centred, same left edge on facing pages, distance from the top or foot edge, page size, outlier page fitted to its content, `bodyCentred` (the body's measure, found by the line ends shared by two wide lines, centred) and `boxCentred` (the content box centred, for a title page). The cases (52) are in `Tests/Corpus/placement-cases.s5.json` (rulings R8, R3, R4, R7 and the rules F1, F2, N1 to N4); a page whose plan records a fit shift passes when its box stands at an edge. `table <run-id> <book>` prints the placement of every page in inches. Exit status 1 when a case fails. |
| `scripts/corpus/runscale.py` | Not a command: how much larger one run drew a sample than another. Where the scale is judged from the type, a change of the aimed size makes every page of the sample larger by one factor; the three checks (`check-losses.py`, `check-detection.py`, `check-placement.py`) find it per scan from the two manifests, multiply their boxes, rectangles and inch thresholds by it (not the margins of the output page) and say "scaled by 1.102". A cleaned page of another size that is no such scale stays `stale` ("frame size changed"). |

| Ring | Samples | When | Time |
| :--- | :--- | :--- | :--- |
| 1 | The probes `margins-grey`, `margins-bilevel`, `gutter-spread`, `edge-shadow`: items planted at known distances from the text block | After every change to the content box, the split or the render | 3 minutes |
| 2 | Eleven samples that show the ranked causes (miranda.2014.01, flannery.2001, long.2015, vermeersch.1932, SLE.2, liguori.1905, vasquez.1631, pellegrino.1988, belmans.1979, hofstadter.1970, torrell.2015) and four controls that must stay clean (flannery.1993, timmermann.2015, EN, cajetan-ii-ii-64-7) | Before every commit of a fix | 7 minutes, up to 9.5 GB |
| 3 | The other eleven samples; simpson.1968 last, alone (15.7 GB) | Before a release | 8 minutes |

```sh
swift build -c release -Xswiftc -enable-testing
scripts/corpus/ring.sh 1 fix-s2 && scripts/corpus/ring.sh 2 fix-s2
```

A check that is `manual` cannot be decided from the cleaned page (the loss happens before the content box: binarization, the desk mask, the page size, pruning) and needs an eye; `stale` means the cleaned page itself changed, so the stored boxes no longer apply and the list must be rebuilt for that page. Neither counts as a pass. When a change of deskew or dewarp only moved the ink, `check` relocates the targets: a target whose component is no longer at its place is looked for on the run's cleaned page within 240 px, by matching it and 48 px of the page around it on the cleaned page of the run the list was built from (v110), allowing a vertical shear of the columns; it is accepted only when the match is strong and unique and the component found has the target's shape (bounding box within 3 px, IoU >= 0.75), and the target is then checked where it was found. The result records `relocated` and `moves` ([target, dx, dy, shear]) per page, and `not_relocated` with the reasons; the table prints how many targets moved and how far. Ink that changed shape (a merged or broken component) is not relocated and stays stale. On a run whose cleaned pages did not change nothing is relocated and the results are unchanged. The audit tools need `/opt/homebrew/bin/python3.14` with numpy, PIL and scipy, and `pdftoppm`.

## Agent skill and plugin

The canonical skill is [plugins/scantailor-reborn/skills/scantailor-reborn/SKILL.md](../plugins/scantailor-reborn/skills/scantailor-reborn/SKILL.md). After editing it, run [`scripts/sync-skill.sh`](../scripts/sync-skill.sh) to mirror it into `.claude/skills/` and `.agents/skills/`. `.claude/skills/` is for Claude Code and `.agents/skills/` is for Antigravity. Both mirrors are tracked, but everything else in those folders is git-ignored. `scripts/test.sh` runs `scripts/sync-skill.sh --check` first and fails if a mirror differs from the canonical file. The plugin marketplace is [.claude-plugin/marketplace.json](../.claude-plugin/marketplace.json).

When the CLI's options change, update `usageText`, the README's option tables and the skill together. Every flag in `--help` must appear in the README.

The skill ships in this repository, not a separate one, so that the tool and its documentation of the tool are tagged together. Its plugin version (`version` in [plugin.json](../plugins/scantailor-reborn/.claude-plugin/plugin.json)) always equals the release version.

## Releasing

1. Update [CHANGELOG.md](../CHANGELOG.md), noting any change to the skill. Set `version` in [plugin.json](../plugins/scantailor-reborn/.claude-plugin/plugin.json) to the new version, and run `scripts/sync-skill.sh` if the skill changed. Then commit and push.
2. Tag the release and push the tag: `git tag vX.Y.Z && git push origin vX.Y.Z`.
3. In the tap repository [`AthanasiusOfAlex/homebrew-scantailor-reborn`](https://github.com/AthanasiusOfAlex/homebrew-scantailor-reborn), update `Formula/scantailor-reborn.rb`:
   - Set `url` to the new tag's tarball.
   - Set `sha256` to the output of `curl -sfL <url> | shasum -a 256`. The repository must be public, or the hash will be that of a 404 page.
4. Verify the formula:
   ```bash
   brew trust AthanasiusOfAlex/scantailor-reborn      # once; recent Homebrew refuses untrusted taps
   brew install --build-from-source scantailor-reborn  # about a minute
   brew test scantailor-reborn
   brew audit --strict scantailor-reborn
   ```
   The formula deletes `CC` from the environment (`ENV.delete("CC")`) and then builds with `swift build --disable-sandbox -c release`. Since Swift 6.4 (Xcode 27.3) the build system runs the C compiler with an empty environment, in which Homebrew's `clang` shim refuses to start, so the C target `CTesseract` failed without a compiler message; without `CC`, SwiftPM uses the toolchain's own clang. It depends on `tesseract`, Xcode 16 at build time and macOS Sonoma.
5. Push the tap.
6. Update the installed plugin. It does not update itself, so without this step an agent reads the old skill text beside the new tool. First see whether the marketplace is still registered:
   ```bash
   claude plugin marketplace list
   ```
   - If `scantailor-reborn` is listed:
     ```bash
     claude plugin marketplace update scantailor-reborn
     claude plugin update scantailor-reborn@scantailor-reborn
     ```
   - If it is not listed (the update then fails):
     ```bash
     claude plugin marketplace add AthanasiusOfAlex/ScanTailorReborn
     claude plugin install scantailor-reborn@scantailor-reborn
     ```
   Then check that the installed copy is the new text: `diff ~/.claude/plugins/cache/scantailor-reborn/scantailor-reborn/X.Y.Z/skills/scantailor-reborn/SKILL.md plugins/scantailor-reborn/skills/scantailor-reborn/SKILL.md` prints nothing. A running session keeps the text it loaded: start a new one.

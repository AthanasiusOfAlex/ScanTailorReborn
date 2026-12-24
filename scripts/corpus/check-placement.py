#!/usr/bin/env python3
"""check-placement.py: where the text block sits on the output page, from a run's manifests (no pixels).

  check-placement.py table <run-id> <book> [...]
  check-placement.py check <run-id> [--cases Tests/Corpus/placement-cases.s5.json] [--samples a,b] [-o <result>]

`table` prints, per page, the tier, the canvas and the white left and right of the text block (`textBlockBox`,
the box without marginal print) and above and below the content box, in inches.

`check` asserts the cases of the list. Kinds:
  centred     the text block is centred on its canvas: the white left and right of it differ by at most 2 x tol
              (default tol 0.03 in). A page whose plan records a fit shift (`marginalFitShiftPixels`: marginal
              print outside the side margin pushed the page) passes when the box then stands at an edge of the
              canvas within 0.12 in, and is reported as "fit".
  pageSize    every page of the sample (or the listed pages) has the book's canvas.
  sameLeft    the listed pages have the text block at the same distance from the left edge, within tol.
  top, foot   the content box stands `inches` from the top (foot) edge, within tol (default 0.06 in).
  left, right the text block stands `inches` from that edge, within tol.
  canvas      the page's canvas is `width` x `height` inches, within tol.
  clear       the content box stands at least `inches` (default 0.08) from the page edges named in `edges`
              (`boxLeft`, `boxRight`, `top`, `foot`; default all four): it does not touch an edge.
  fitted      the page's canvas is its content box plus `marginX` on each side and `marginY` at head and foot
              (defaults 0.5 and 0.25 in), within tol, and the box is centred on it.
  bodyCentred the body's measure is centred on its canvas (as `centred`, tol 0.03 in): its columns are the
              outermost left and right line ends each shared by at least 2 wide lines of line height (at least
              max(0.8 in, a quarter of the body's width) wide, at most 0.35 in tall, level with the text block),
              within 0.03 in. It does not read `textBlockBox`, which an indented passage can narrow.
  boxCentred  the content box is centred on its canvas: the white left and right of it differ by at most
              2 x tol (default tol 0.03 in). For a page whose text block has no column edges (a title page).
A run may draw a sample larger or smaller than the run the cases were measured on (`ref` of the list, default fix-s5d) by
one factor, because the scale is judged from the type (runscale.py). The wanted inches of top, foot, left, right
and canvas then grow with the print beyond the margins of the output page (0.25 in at head and foot, 0.5 in at the
sides, which do not grow), so do the line sizes by which bodyCentred knows a line, and the case's text ends with
"[scaled by 1.102]". Tolerances and the distances of `clear` and `fitted` stay as they are.
The corpus root is $SCANTAILOR_CORPUS (default ~/Claude/Projects/ScanTailorReborn-samples). Exit status 1 when a
case fails or its page is missing. `check` writes only the file of -o; without it nothing is written.
"""
import argparse, json, os, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import runscale  # noqa: E402

CORPUS = os.path.expanduser(os.environ.get('SCANTAILOR_CORPUS') or '~/Claude/Projects/ScanTailorReborn-samples')
REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DEFAULT_CASES = os.path.join(REPO, 'Tests', 'Corpus', 'placement-cases.s5.json')
MARGIN = {'top': 0.25, 'foot': 0.25, 'left': 0.5, 'right': 0.5}   # margins of the output page, in inches
TIERS = {'fullBody': 'T1', 'edgeAnchoredPartial': 'T2', 'standaloneFloating': 'T3'}


def load(run, book):
    path = os.path.join(CORPUS, 'runs', run, book, 'default', 'manifest.json')
    return json.load(open(path)) if os.path.exists(path) else None


def body_columns(plan, dpi, k=1.0):
    """The body's measure in source pixels, (left, right), or None: the outermost left and right ends each shared by
    at least 2 wide lines of line height within 0.03 in (the measuring stick of the narrow-block diagnosis)."""
    block = plan.get('textBlockBox')
    if not block:
        return None
    rect = lambda b: (b['x'], b['y'], b['x'] + b['width'], b['y'] + b['height'])
    marginal = {rect(b) for b in plan.get('marginaliaBoxes') or []}
    retained = [rect(b) for b in plan.get('retainedClusterBoxes') or []]
    body = [r for r in retained if r not in marginal]
    if not body:
        return None
    width = max(r[2] for r in body) - min(r[0] for r in body)
    top, foot = block['y'], block['y'] + block['height']
    min_wide, line, win = max(0.8 * k * dpi, 0.25 * width), 0.35 * k * dpi, round(0.03 * k * dpi)
    wide = [r for r in retained if r[2] - r[0] >= min_wide and r[3] - r[1] <= line and r[3] > top and r[1] < foot]
    if len(wide) < 3:
        return None

    def shared(values, low):
        ordered = sorted(values, reverse=not low)
        for v in ordered:
            if sum(1 for u in ordered if abs(u - v) <= win and (u >= v if low else u <= v)) >= 2:
                return v
        return None
    left, right = shared([r[0] for r in wide], True), shared([r[2] for r in wide], False)
    return (left, right) if left is not None and right is not None and right > left else None


def measure(manifest, k=1.0):
    """Per output page number: the placement in inches (None for a blank page). k: how many times larger the run drew
    the sample than the run the cases were measured on."""
    dpi = float(manifest['processingDPI'])
    book = manifest['canonicalCanvasSizeAtProcessingDPI']
    out = {}
    for page in manifest['pages']:
        plan = page['layoutPlan']
        box = plan.get('sourceContentBox')
        n = page['outputPageIndex'] + 1
        if not box:
            out[n] = None
            continue
        block = plan.get('textBlockBox') or box
        canvas, origin = plan['canvasSize'], plan['destinationOrigin']
        block_x = origin['x'] + block['x'] - box['x']
        columns = body_columns(plan, dpi, k)
        body = None if columns is None else (
            (origin['x'] + columns[0] - box['x']) / dpi, (canvas['width'] - origin['x'] - (columns[1] - box['x'])) / dpi)
        out[n] = dict(
            tier=TIERS.get(plan['tier'], '?'), anchor=plan.get('verticalAnchorEdge') or '-', side=plan['side'],
            canvas=(canvas['width'] / dpi, canvas['height'] / dpi),
            bookCanvas=(canvas['width'] == book['width'] and canvas['height'] == book['height']),
            boxW=box['width'] / dpi, boxH=box['height'] / dpi, blockW=block['width'] / dpi,
            left=block_x / dpi, right=(canvas['width'] - block_x - block['width']) / dpi,
            boxLeft=origin['x'] / dpi, boxRight=(canvas['width'] - origin['x'] - box['width']) / dpi,
            top=origin['y'] / dpi, foot=(canvas['height'] - origin['y'] - box['height']) / dpi,
            notesL=(block['x'] - box['x']) / dpi, notesR=(box['x'] + box['width'] - block['x'] - block['width']) / dpi,
            fit=(plan.get('marginalFitShiftPixels') or 0) / dpi, body=body,
            own=plan.get('ownCanvasReason') or ('outlier' if plan.get('proposedCanvasSize') else ''))
    return out


def table(run, books):
    for name in books:
        manifest = load(run, name)
        if manifest is None:
            print('%s: no manifest in run %s' % (name, run))
            continue
        dpi = float(manifest['processingDPI'])
        canvas, frame = manifest['canonicalCanvasSizeAtProcessingDPI'], manifest['rectoCanonicalFrame']
        zones = manifest.get('marginaliaModel') or {}
        zone = ' '.join('%s %.2f-%.2f/%d' % (s[0].upper(), zones[s]['fromInches'], zones[s]['toInches'], zones[s]['pageCount'])
                        for s in ('left', 'right') if zones.get(s)) or 'none'
        print('== %s: canvas %.2f x %.2f, frame %.2f x %.2f at (%.2f, %.2f), zones %s' % (
            name, canvas['width'] / dpi, canvas['height'] / dpi, frame['width'] / dpi, frame['height'] / dpi,
            frame['x'] / dpi, frame['y'] / dpi, zone))
        print(' pg side  tier anch   canvas        boxW  blkW   left  right   top   foot  notesL notesR  fit   own')
        for n, m in sorted(measure(manifest).items()):
            if m is None:
                print('%3d blank' % n)
                continue
            print('%3d %-5s %-3s  %-5s %5.2fx%5.2f  %5.2f %5.2f  %5.2f %5.2f  %5.2f %5.2f  %5.2f  %5.2f  %4.2f  %s' % (
                n, m['side'][:5], m['tier'], m['anchor'][:5], m['canvas'][0], m['canvas'][1], m['boxW'], m['blockW'],
                m['left'], m['right'], m['top'], m['foot'], m['notesL'], m['notesR'], m['fit'], m['own']))


def check_case(case, pages, k=1.0):
    """(status, text) of one case on the measured pages of its sample, drawn k times as large as in the list."""
    kind, tol = case['kind'], case.get('tol')
    wanted = case.get('pages') or sorted(n for n, m in pages.items() if m is not None)
    missing = [n for n in wanted if pages.get(n) is None]
    if missing:
        return 'fail', 'no content on page(s) %s' % missing
    ms = [(n, pages[n]) for n in wanted]
    if kind == 'centred':
        tol = 0.03 if tol is None else tol
        bad, fit = [], []
        for n, m in ms:
            off = (m['left'] - m['right']) / 2
            if abs(off) <= tol:
                continue
            if m['fit'] and min(m['boxLeft'], m['boxRight']) <= 0.12:
                fit.append('p%d fit %+.2f' % (n, off))
            else:
                bad.append('p%d %+.2f (left %.2f, right %.2f)' % (n, off, m['left'], m['right']))
        if bad:
            return 'fail', 'text block off centre: ' + '; '.join(bad)
        return 'pass', ('; '.join(fit) if fit else 'centred')
    if kind in ('bodyCentred', 'boxCentred'):
        tol = 0.03 if tol is None else tol
        bad, got = [], []
        for n, m in ms:
            if kind == 'bodyCentred' and m['body'] is None:
                bad.append('p%d no body measure (fewer than 3 wide lines, or no shared line ends)' % n)
                continue
            left, right = m['body'] if kind == 'bodyCentred' else (m['boxLeft'], m['boxRight'])
            got.append('p%d %.2f/%.2f' % (n, left, right))
            if abs(left - right) / 2 > tol:
                bad.append('p%d %+.2f (left %.2f, right %.2f)' % (n, (left - right) / 2, left, right))
        what = 'body' if kind == 'bodyCentred' else 'box'
        return ('fail', '%s off centre: %s' % (what, '; '.join(bad))) if bad else ('pass', '%s left/right %s' % (what, ', '.join(got)))
    if kind == 'pageSize':
        bad = ['p%d %.2f x %.2f' % (n, m['canvas'][0], m['canvas'][1]) for n, m in ms if not m['bookCanvas']]
        return ('fail', 'own page size: ' + '; '.join(bad)) if bad else ('pass', 'one page size')
    if kind == 'sameLeft':
        tol = 0.05 if tol is None else tol
        lefts = [m['left'] for _, m in ms]
        spread = max(lefts) - min(lefts)
        text = 'left edge of the text block %.2f to %.2f in' % (min(lefts), max(lefts))
        return ('pass' if spread <= tol else 'fail'), text
    if kind in ('top', 'foot', 'left', 'right'):
        tol = 0.06 if tol is None else tol
        inches = runscale.beyond_margin(case['inches'], MARGIN[kind], k)
        bad = ['p%d %.2f' % (n, m[kind]) for n, m in ms if abs(m[kind] - inches) > tol]
        got = ', '.join('p%d %.2f' % (n, m[kind]) for n, m in ms)
        return ('fail' if bad else 'pass'), '%s %s (wanted %.2f +- %.2f)' % (kind, got, inches, tol)
    if kind == 'clear':
        least = case.get('inches', 0.08)
        edges = case.get('edges') or ['boxLeft', 'boxRight', 'top', 'foot']
        bad = ['p%d %s %.2f' % (n, e, m[e]) for n, m in ms for e in edges if m[e] < least - 0.005]
        got = ', '.join('p%d %s' % (n, '/'.join('%.2f' % m[e] for e in edges)) for n, m in ms)
        return ('fail' if bad else 'pass'), '%s of the box: %s (wanted at least %.2f)' % ('/'.join(edges), got, least)
    if kind == 'canvas':
        tol = 0.06 if tol is None else tol
        width = runscale.beyond_margin(case['width'], 2 * MARGIN['left'], k)
        height = runscale.beyond_margin(case['height'], 2 * MARGIN['top'], k)
        bad = [n for n, m in ms if abs(m['canvas'][0] - width) > tol or abs(m['canvas'][1] - height) > tol]
        got = ', '.join('p%d %.2f x %.2f' % (n, m['canvas'][0], m['canvas'][1]) for n, m in ms)
        return ('fail' if bad else 'pass'), '%s (wanted %.2f x %.2f +- %.2f)' % (got, width, height, tol)
    if kind == 'fitted':
        tol = 0.06 if tol is None else tol
        mx, my = case.get('marginX', 0.5), case.get('marginY', 0.25)
        bad, got = [], []
        for n, m in ms:
            got.append('p%d %.2f x %.2f, box %.2f x %.2f at left %.2f top %.2f' % (
                n, m['canvas'][0], m['canvas'][1], m['boxW'], m['boxH'], m['boxLeft'], m['top']))
            if (abs(m['canvas'][0] - m['boxW'] - 2 * mx) > tol or abs(m['canvas'][1] - m['boxH'] - 2 * my) > tol
                    or abs(m['boxLeft'] - m['boxRight']) > tol or abs(m['top'] - m['foot']) > tol):
                bad.append(n)
        return ('fail' if bad else 'pass'), '; '.join(got)
    return 'fail', 'unknown kind %s' % kind


def check(run, cases_path, samples, out):
    doc = json.load(open(cases_path))
    cases, ref = doc['cases'], doc.get('ref', 'fix-s5d')
    results, failed, cache, scales = [], 0, {}, {}
    for case in cases:
        name = case['sample']
        if samples and name not in samples:
            continue
        if name not in cache:
            manifest = load(run, name)
            base = load(ref, name) if manifest else None
            scales[name] = (runscale.factor(base, manifest) if base else None) or 1.0
            cache[name] = measure(manifest, scales[name]) if manifest else None
        if cache[name] is None:
            status, text = 'missing', 'no manifest'
        else:
            status, text = check_case(case, cache[name], scales[name])
            if scales[name] != 1.0:
                text += ' [scaled by %.3f]' % scales[name]
        failed += status != 'pass'
        results.append(dict(case, status=status, text=text))
        pages = ','.join(str(n) for n in case.get('pages') or []) or 'all'
        print('%-7s %-3s %-9s %-18s p%-14s %s' % (status, case.get('ruling', ''), case['kind'], name, pages, text))
    print('%d cases: %d pass, %d fail or missing' % (len(results), len(results) - failed, failed))
    if out:
        with open(out, 'w') as f:
            json.dump(dict(run=run, results=results), f, indent=1)
            f.write('\n')
    return 1 if failed else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='cmd', required=True)
    t = sub.add_parser('table')
    t.add_argument('run')
    t.add_argument('books', nargs='+')
    c = sub.add_parser('check')
    c.add_argument('run')
    c.add_argument('--cases', default=DEFAULT_CASES)
    c.add_argument('--samples')
    c.add_argument('-o', dest='out')
    args = parser.parse_args()
    if args.cmd == 'table':
        table(args.run, args.books)
        return 0
    return check(args.run, args.cases, set(args.samples.split(',')) if args.samples else None, args.out)


if __name__ == '__main__':
    sys.exit(main())

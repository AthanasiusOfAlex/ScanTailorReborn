#!/opt/homebrew/bin/python3.14
"""textlayer-fit.py <pdf> [<pdf> ...] [--pages a-b] [--json out.json] [--verbose]
   textlayer-fit.py --run <run-id> [--variant default] [...]

Does the invisible text layer of an output PDF lie on the printed lines?  Every line of the text layer
(pdftotext -bbox-layout) is compared with the printed line under it, found in a 144 dpi render of the page.

The printed line of a text line:
  * the ink of the central rows of the text line's box, without specks and without vertical rules (ink running down
    a pixel column for more than two line heights: column rules);
  * cut into runs at blank stretches wider than --gap (default 0.8) line heights: word spaces stay inside a run,
    a gutter separates two runs;
  * the run that shares the most width with the text line, plus every run that lies at least half inside it;
  * ended before a neighbour that starts past the middle of this line: a text line on the same rows, or a column
    (three or more lines near it that start together; not for a line running far past that start).  The left
    edges of the released layer are right even where its widths are not, so they can bound the print.

Per line: right-edge error (text layer end - printed end) as a share of the printed width, left-edge error in
points, and whether the text reaches within 1 pt of the right page edge (pdftotext and PDFKit drop what lies
beyond it).  Per gap between two neighbouring words: does its centre fall inside the printed line on a column
without ink ("gap hits")?  "white" is the share of blank columns in the printed lines, the chance level.

Verdict per PDF: good when at least --share (95) % of the measured lines have a right-edge error within --tol
(2) % and no measured line reaches the page edge unless its printed line does; else bad.  Exit 1 if any PDF is bad.

"twice" is the number of words pdftotext gives in content order (-raw) over the number it gives in layout order.
Layout order drops text that lies on other text, content order keeps it, so a layer that holds lines twice (two
OCR engines merged wrongly) shows as a ratio well above 1; the outputs of the corpus lie between 0.98 and 1.00.
A PDF above --twice (1.03) is named at the end and the exit status is 1.
"""
import argparse, html, json, os, re, subprocess, sys, tempfile
from concurrent.futures import ProcessPoolExecutor
import numpy as np
from PIL import Image
from scipy import ndimage

S = os.path.expanduser('~/Claude/Projects/ScanTailorReborn-samples')
DPI = 144
SC = DPI / 72.0
SPECK = 5  # ink components under this many pixels do not count

NUM = r'"(-?[\d.]+)"'
BOX = r'xMin=%s yMin=%s xMax=%s yMax=%s' % (NUM, NUM, NUM, NUM)


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True, errors='replace')
    if r.returncode and not r.stdout:
        sys.exit('%s failed: %s' % (cmd[0], r.stderr.strip()[:300]))
    return r.stdout


def npages(pdf):
    m = re.search(r'^Pages:\s+(\d+)', run(['pdfinfo', pdf]), re.M)
    return int(m.group(1)) if m else 0


def layer(pdf, first, last):
    """[(page number, width, height, [ {box, words: [(x0, x1, text)]} ])]"""
    t = run(['pdftotext', '-f', str(first), '-l', str(last), '-bbox-layout', pdf, '-'])
    pages = []
    for i, m in enumerate(re.finditer(r'<page width="([\d.]+)" height="([\d.]+)">(.*?)</page>', t, re.S)):
        lines = []
        for lm in re.finditer(r'<line %s>(.*?)</line>' % BOX, m.group(3), re.S):
            words = [(float(a), float(c), html.unescape(w)) for a, b, c, d, w in
                     re.findall(r'<word %s>(.*?)</word>' % BOX, lm.group(5), re.S)]
            if words:
                lines.append(dict(box=tuple(float(v) for v in lm.groups()[:4]), words=sorted(words)))
        pages.append((first + i, float(m.group(1)), float(m.group(2)), lines))
    return pages


def render(pdf, page, tmp):
    subprocess.run(['pdftoppm', '-r', str(DPI), '-gray', '-f', str(page), '-l', str(page), '-singlefile',
                    pdf, os.path.join(tmp, 'p')], check=True, capture_output=True)
    a = np.asarray(Image.open(os.path.join(tmp, 'p.pgm'))) < 128
    lab, n = ndimage.label(a, structure=np.ones((3, 3)))
    if n:
        size = np.bincount(lab.ravel())
        a = a & (size[lab] >= SPECK)
    return a


def rules_removed(a, line_px):
    """The page without vertical rules: ink that runs down one pixel column for more than two line heights (no
    letter of the line does), breaks of up to 0.3 line bridged, together with the pixels beside it.  A rule that
    touches a letter or a horizontal rule, or leans by a few degrees, is still found."""
    bridge = max(3, int(0.3 * line_px))
    pad = np.pad(a, ((bridge, bridge), (0, 0)))
    closed = ndimage.binary_closing(pad, structure=np.ones((bridge, 1)))[bridge:-bridge, :]
    strokes = ndimage.binary_opening(closed, structure=np.ones((max(8, int(2.0 * line_px)), 1)))
    if not strokes.any():
        return a
    return a & ~ndimage.binary_dilation(strokes, structure=np.ones((1, 5)))


def runs_of(cols, gap):
    """Ink columns (sorted indices) -> [(first, last)] split at blank stretches wider than gap."""
    if not len(cols):
        return []
    cut = np.nonzero(np.diff(cols) - 1 > gap)[0]
    starts = np.r_[cols[0], cols[cut + 1]]
    ends = np.r_[cols[cut], cols[-1]]
    return [(int(s), int(e) + 1) for s, e in zip(starts, ends)]  # end exclusive


def gutter(page, x, y, h):
    """Is there a pixel column without ink just left of x, three lines up and down from y?"""
    strip = page[max(0, int(y - 3 * h)):int(y + 3 * h), max(0, int(x - h)):max(0, int(x))]
    return bool(strip.size) and bool((~strip.any(axis=0)).any())


def printed_line(page, band, line, lines, gap_factor):
    """(x start, x end) in pixels of the printed line under a text line, or None."""
    x0, y0, x1, y1 = line['box']
    h = y1 - y0
    cols = np.nonzero(band.any(axis=0))[0]
    runs = runs_of(cols, gap_factor * h * SC)
    a, b = x0 * SC, x1 * SC
    over = [max(0.0, min(e, b) - max(s, a)) for s, e in runs]
    if not over or max(over) <= 0:
        return None
    best = int(np.argmax(over))
    keep = [r for i, r in enumerate(runs) if i == best or over[i] >= 0.5 * (r[1] - r[0])]
    start, end = keep[0][0], keep[-1][1]
    # A neighbour to the right bounds the printed line: a text line on the same rows that starts past the middle
    # of this one, or a column (three or more lines within six line heights that start there together).  Columns
    # are looked for only where this line does not run far past them, so that a full-width line stays whole.
    yc = (y0 + y1) / 2
    others = [o['box'] for o in lines if o is not line and o['box'][0] > x0 + 0.5 * (x1 - x0)]
    bounds = [o[0] for o in others if o[1] <= yc <= o[3]]
    near = sorted(o[0] for o in others if abs((o[1] + o[3]) / 2 - yc) <= 6 * h)
    for i in range(len(near) - 2):
        if near[i + 2] - near[i] <= h:
            if x1 - near[i] <= 0.25 * (near[i] - x0) and gutter(page, near[i] * SC, yc * SC, h * SC):
                bounds.append(near[i])
            break
    if bounds:
        s = min(bounds) * SC
        if s < end:
            # the widest blank stretch around the neighbour's start, else the start itself
            inside = cols[(cols >= start) & (cols < end)]
            holes = [(inside[i + 1] - inside[i], inside[i]) for i in np.nonzero(np.diff(inside) > 2)[0]
                     if s - 0.6 * h * SC <= inside[i + 1] <= s + 0.4 * h * SC]
            left = inside[inside < s - 1]
            if holes:
                end = int(max(holes)[1]) + 1
            elif len(left):
                end = int(left[-1]) + 1
    return start, end


def measure_page(args):
    pdf, page, pw, ph, lines, opt = args
    rows, hits, gaps, white = [], 0, 0, []
    if not lines:
        return rows, hits, gaps, white
    with tempfile.TemporaryDirectory() as tmp:
        a = render(pdf, page, tmp)
    heights = [l['box'][3] - l['box'][1] for l in lines]
    clean = rules_removed(a, float(np.median(heights)) * SC)
    for line in lines:
        x0, y0, x1, y1 = line['box']
        h, w = y1 - y0, x1 - x0
        if len(line['words']) < opt['min_words'] or h <= 0 or w < h:
            continue
        r0 = max(0, int((y0 + 0.2 * h) * SC))
        r1 = min(clean.shape[0], int(np.ceil((y1 - 0.15 * h) * SC)))
        if r1 <= r0:
            continue
        band = clean[r0:r1, :]
        found = printed_line(clean, band, line, lines, opt['gap'])
        text = ' '.join(wd[2] for wd in line['words'])
        edge = x1 > pw - 1
        if found is None:
            rows.append(dict(page=page, text=text, err=1.0, right=w, left=0.0, width=w, edge=edge, ink_edge=False,
                             noink=True))
            continue
        ix0, ix1 = found[0] / SC, found[1] / SC
        if ix1 - ix0 < opt['min_width']:
            continue
        rows.append(dict(page=page, text=text, err=(x1 - ix1) / (ix1 - ix0), right=x1 - ix1, left=x0 - ix0,
                         width=ix1 - ix0, edge=edge, ink_edge=ix1 > pw - 1, noink=False))
        ink = band.any(axis=0)
        white.append(1 - ink[found[0]:found[1]].mean())
        ws = line['words']
        for p, q in zip(ws, ws[1:]):
            c = int((p[1] + q[0]) / 2 * SC)
            gaps += 1
            hits += bool(found[0] <= c < found[1] and c < len(ink) and not ink[c])
    return rows, hits, gaps, white


def word_stats(pdf, first, last, mode):
    t = run(['pdftotext', '-f', str(first), '-l', str(last), mode, pdf, '-'])
    toks = t.split()
    if not toks:
        return 0, None, None
    one = sum(1 for w in toks if len(w) == 1 and w.isalpha())
    return len(toks), round(one / len(toks), 3), round(sum(map(len, toks)) / len(toks), 2)


def measure(name, pdf, opt, pool):
    n = npages(pdf)
    first, last = opt['pages'] or (1, n)
    last = min(last, n)
    pages = layer(pdf, first, last)
    rows, hits, gaps, white = [], 0, 0, []
    for r, h, g, wh in pool.map(measure_page, [(pdf, p, pw, ph, ls, opt) for p, pw, ph, ls in pages]):
        rows += r; hits += h; gaps += g; white += wh
    res = dict(name=name, pdf=pdf, pages=last - first + 1, lines=len(rows))
    res['words'], res['one_letter'], res['mean_word_len'] = word_stats(pdf, first, last, '-layout')
    res['words_raw'], res['one_letter_raw'], res['mean_word_len_raw'] = word_stats(pdf, first, last, '-raw')
    res['twice'] = round(res['words_raw'] / res['words'], 3) if res['words'] else None
    if not rows:
        res['verdict'] = 'n/a'
        return res
    tol = opt['tol'] / 100.0
    within = [abs(r['err']) <= tol for r in rows]
    edge = [r for r in rows if r['edge'] and not r['ink_edge']]
    share = sum(within) / len(rows)
    res.update(
        share_within=round(share, 4), lines_off=len(rows) - sum(within),
        lines_long=sum(1 for r in rows if r['err'] > tol), lines_short=sum(1 for r in rows if r['err'] < -tol),
        lines_at_edge=len(edge), lines_no_ink=sum(1 for r in rows if r['noink']),
        right_err_median=round(float(np.median([r['err'] for r in rows])), 4),
        right_abs_err_p95=round(float(np.percentile([abs(r['err']) for r in rows], 95)), 4),
        right_pt_median=round(float(np.median([r['right'] for r in rows])), 2),
        left_pt_median=round(float(np.median([r['left'] for r in rows])), 2),
        left_abs_pt_p95=round(float(np.percentile([abs(r['left']) for r in rows], 95)), 2),
        gaps=gaps, gap_hits=round(hits / gaps, 4) if gaps else None,
        white=round(float(np.mean(white)), 4) if white else None,
        verdict='good' if share * 100 >= opt['share'] - 1e-9 and not edge else 'bad',
        worst=[dict(page=r['page'], error=round(r['err'], 3), right_pt=round(r['right'], 1), text=r['text'])
               for r in sorted(rows, key=lambda r: -abs(r['err']))[:5]])
    return res


def main():
    ap = argparse.ArgumentParser(usage=__doc__)
    ap.add_argument('pdf', nargs='*')
    ap.add_argument('--run')
    ap.add_argument('--variant', default='default')
    ap.add_argument('--pages')
    ap.add_argument('--json')
    ap.add_argument('--verbose', action='store_true')
    ap.add_argument('--tol', type=float, default=2.0, help='right-edge tolerance, %% of the printed width')
    ap.add_argument('--share', type=float, default=95.0, help='%% of lines that must be within --tol')
    ap.add_argument('--gap', type=float, default=0.8, help='blank stretch that ends a printed line, in line heights')
    ap.add_argument('--twice', type=float, default=1.03, help='words in content order over words in layout order')
    ap.add_argument('--min-words', type=int, default=3)
    ap.add_argument('--min-width', type=float, default=72.0, help='shortest printed line measured, pt')
    ap.add_argument('--jobs', type=int, default=4)
    a = ap.parse_args()
    opt = dict(tol=a.tol, share=a.share, gap=a.gap, min_words=a.min_words, min_width=a.min_width,
               pages=tuple(map(int, a.pages.split('-'))) if a.pages else None)
    if a.run:
        base = os.path.join(S, 'runs', a.run)
        pdfs = [(b, os.path.join(base, b, a.variant, 'out.pdf')) for b in sorted(os.listdir(base))
                if os.path.exists(os.path.join(base, b, a.variant, 'out.pdf'))]
    else:
        pdfs = [(os.path.splitext(os.path.basename(p))[0] if os.path.basename(p) != 'out.pdf'
                 else os.path.basename(os.path.dirname(os.path.dirname(os.path.abspath(p)))), p) for p in a.pdf]
    if not pdfs:
        ap.error('no PDF to measure')
    fmt = '%-24s %-4s %5s %7s %5s %5s %5s %8s %7s %7s %5s %5s %6s %5s %6s %5s %5s'
    print(fmt % ('pdf', 'verd', 'lines', 'within', 'long', 'short', 'edge', 'err med', 'right', 'left',
                 'gaps', 'white', '1-let', 'len', '1-raw', 'len', 'twice'))
    res = []
    with ProcessPoolExecutor(a.jobs) as pool:
        for name, pdf in pdfs:
            m = measure(name, pdf, opt, pool)
            res.append(m)
            if m['verdict'] == 'n/a':
                print('%-24s n/a  no measurable text line (%d words)' % (name, m['words']))
                continue
            print(fmt % (name, m['verdict'], m['lines'], '%.1f%%' % (100 * m['share_within']), m['lines_long'],
                         m['lines_short'], m['lines_at_edge'], '%+.1f%%' % (100 * m['right_err_median']),
                         '%+.1fpt' % m['right_pt_median'], '%+.1fpt' % m['left_pt_median'],
                         '-' if m['gap_hits'] is None else '%.2f' % m['gap_hits'],
                         '%.2f' % (m['white'] or 0), '%.2f' % m['one_letter'], '%.1f' % m['mean_word_len'],
                         '%.2f' % m['one_letter_raw'], '%.1f' % m['mean_word_len_raw'], '%.2f' % m['twice']))
            if a.verbose and m['verdict'] == 'bad':
                for w in m['worst']:
                    print('    p%-3d %+7.1f%% (%+.1f pt)  %s' % (w['page'], 100 * w['error'], w['right_pt'],
                                                                  w['text'][:90]))
            sys.stdout.flush()
    bad = [m['name'] for m in res if m['verdict'] == 'bad']
    print('\n%d good, %d bad, %d n/a (tolerance %g %% of the line, %g %% of lines required)%s' % (
        sum(m['verdict'] == 'good' for m in res), len(bad), sum(m['verdict'] == 'n/a' for m in res),
        a.tol, a.share, ': bad: ' + ' '.join(bad) if bad else ''))
    twice = [m['name'] for m in res if m.get('twice') and m['twice'] > a.twice]
    print('lines written twice (content order has more than %g times the words of layout order): %s' % (
        a.twice, ' '.join(twice) if twice else 'none'))
    if a.json:
        with open(a.json, 'w') as f:
            json.dump(res, f, indent=1)
    sys.exit(1 if bad or twice else 0)


if __name__ == '__main__':
    main()

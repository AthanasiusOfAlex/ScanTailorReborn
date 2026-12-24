#!/opt/homebrew/bin/python3.14
"""check-detection.py: what the detection kept, left out or drew on a page, from a run's manifests, its cache of
cleaned pages and its out.pdf (session 6: causes C2 to C6 and rulings R5, R6 of docs/testing/FINDINGS.md).

  check-detection.py table <run-id> <book> [--variant default]
  check-detection.py check <run-id> [--cases Tests/Corpus/detection-cases.s6.json] [--samples a,b]
                       [--variant-missing-ok] [--dir book/variant=<dir>] [-o <result>]
  check-detection.py probe <run-id> <book> <page> x0,y0,x1,y1 [--variant default]

Pages are named by scan and side (`s14`, `s3L`, `s3R`), the scan counted in the sample PDF, so that a change in
the page count does not move them. Inches are those of the cleaned page at the processing DPI (layout px divided
by the page's `textBlockScale` and by `processingDPI`), or of the output page where a kind says so.

`table` prints, per page of the book (kept or left out): the output page, why it was left out, the desk mask's
mode, whether the scan counts as a camera photo, the content box and text block in inches, the canvas, the top of
the box on the canvas, and the retained clusters that touch the border of the cleaned bitmap.

`check` asserts the cases of the list. Every case names a `sample`, a `variant` (default `default`) and usually
`pages`. Kinds:
  deskMask     the desk mask of the scans of `pages` is not in a mode of `modes` (default ["full"]).
  boxAtLeast   the content box of each page is at least `width` x `height` inches (cleaned page).
  holds        the print in each rectangle of `rects` ([x0, y0, x1, y1, name], px of the cleaned page of the run
               `ref`, default fix-s5d) is drawn on the output: at least `frac` (default 0.9) of its black pixels are
               black on the rendered output page (1 output px of tolerance). When the run is not `ref`, the
               rectangle is first found again on the run's cleaned page (normalized correlation of the
               neighbourhood, within 0.6 in), so a cleaned page that moved by a few pixels does not fail it.
  printTop     the rectangle of `rect` (as in holds) stands `inches` from the top of the output page, within tol
               (default 0.06 in); the position comes from the layout plan.
  oneCanvas    every kept page (or the listed pages) has the book's canvas.
  canvasFits   every kept page's canvas is at least `minHeight` inches high (the tallest full text block measured on
               the book plus 0.25 in head and foot), and the content box of each page of `pages` lies on its canvas
               from head to foot (not cut at the canvas edge). Output inches.
  kept         the page is among the output pages and not in `prunedPages`.
  pruned       the page is in `prunedPages`, with `word` (if given) in its kind or reason.
  coversOnly   the pages left out with "cover" in their kind or reason are exactly `pages` (a cover sheet of a
               digital library counts), give or take the pages of `allow` (a judgment left to the arbiter).
  noneLeftOut  `prunedPages` is empty.
  samePruned   `prunedPages` of `variant` and of `against` name the same pages.
  blank        the page is judged blank: left out as blank, or kept and laid out without a content box.
  trulyBlank   the page has no black pixel on the output rendered at the output DPI (a page left out passes as
               "pruned").
  drawnWhole   the cover is drawn whole: the output page, rendered at 30 dpi, is registered to the source scan
               (the distance of its grey from the local mean, either polarity, at 30 px per inch of the PDF
               page; scales 0.5 to 1.5, normalized correlation at least `minScore`, default 0.35), and each region of
               `regions` ([x0, y0, x1, y1, name], fractions of the source scan) holds ink on the output: between
               `minInk` (default 0.02) and 0.97 of its pixels. Ink in every named region, near all four edges of
               the cover, is what "the page shows the whole scan" means for its print; the upper bound refuses a
               region drawn solid black.
  offBorder    no retained cluster of the page touches the border of the cleaned bitmap (within 3 px; top and left
               from the manifest, right and foot when the cache gives the bitmap's size).
  sameBlockWidth the text blocks (`textBlockBox`) of the listed pages have one width within `tol` (default 0.15 in).
A case with `"listed": "<reason>"` is not evaluated: the print it is about is not on the cleaned page, and the tool
can only warn about it. Statuses: pass, fail, missing (the variant run, its cache or the page is not there), listed.
A run may draw a sample larger or smaller than `ref` (the run the cases were measured on, default fix-s5d) by one factor,
because the scale is judged from the type (runscale.py). Rectangles, the page they are found again on, the inches of
boxAtLeast, sameBlockWidth, canvasFits and printTop and the 3 px of offBorder are then multiplied by it (not the
margins of the output page, which do not grow), and the case's text ends with "[scaled by 1.102]". Without such a
factor the numbers of the list are used as they stand.
The corpus root is $SCANTAILOR_CORPUS (default ~/Claude/Projects/ScanTailorReborn-samples). Exit status 1 when a
case fails, or is missing unless --variant-missing-ok is given. `check` writes only the file of -o; without it, and
in the other commands, nothing is written.
"""
import argparse, functools, importlib.util, json, os, subprocess, sys, tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import runscale  # noqa: E402

import numpy as np
from PIL import Image
from scipy import ndimage, signal

CORPUS = os.path.expanduser(os.environ.get('SCANTAILOR_CORPUS') or '~/Claude/Projects/ScanTailorReborn-samples')
REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DEFAULT_CASES = os.path.join(REPO, 'Tests', 'Corpus', 'detection-cases.s6.json')
SIDES = {'leftVerso': 'L', 'rightRecto': 'R'}
DIRS = {}   # (book, variant) -> directory, from --dir
REF = 'fix-s5d'   # the run the cases were measured on, unless a case names another
MARGIN_Y = 0.25   # head and foot margin of the output page in inches; it does not grow with the print


class Missing(Exception):
    pass


@functools.lru_cache(None)
def losses():
    """check-losses.py as a module, for its cache matching and page mapping (loaded only when pixels are needed)."""
    spec = importlib.util.spec_from_file_location('check_losses', os.path.join(REPO, 'scripts', 'corpus', 'check-losses.py'))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


# ================================================================================================ runs

class Run:
    """One variant of one book in a run: manifest, pages by label, cache and out.pdf."""

    def __init__(self, run, book, variant='default'):
        vdir = DIRS.get((book, variant)) or os.path.join(CORPUS, 'runs', run, book, variant)
        path = os.path.join(vdir, 'manifest.json')
        if not os.path.exists(path):
            raise Missing('no manifest %s' % os.path.relpath(path, CORPUS))
        self.run, self.book, self.variant, self.dir = run, book, variant, vdir
        self.m = json.load(open(path))
        self.dpi = float(self.m['processingDPI'])
        self.odpi = float(self.m.get('outputDPI', 300))
        nums = self.m.get('sourceScanNumbers') or []
        self.scan = lambda i: nums[i] if i < len(nums) else i + 1
        self.pages = {self.label(p): p for p in self.m['pages']}
        self.pruned = {self.label(p): p for p in self.m.get('prunedPages') or []}
        self.geom = {g['sourcePageIndex']: g for g in self.m.get('sourcePageGeometry') or []}
        cache = os.path.join(os.path.dirname(vdir), 'cache')
        self.cache = cache if os.path.isdir(os.path.join(cache, 'slice')) else None
        self.pdf = os.path.join(vdir, 'out.pdf')

    def label(self, p):
        return 's%d%s' % (self.scan(p['sourcePageIndex']), SIDES.get(p.get('splitSide'), ''))

    def page(self, label):
        if label not in self.pages:
            raise Missing('page %s not among the output pages%s' % (
                label, ' (left out: %s)' % self.pruned[label].get('kind') if label in self.pruned else ''))
        return self.pages[label]

    def scale(self, p):
        t = p.get('textBlockScale') or {}
        return float(t.get('width', 1.0)), float(t.get('height', 1.0))

    def box_in(self, p, key='sourceContentBox'):
        """(x0, y0, x1, y1) of a layout box in inches of the cleaned page, or None."""
        b = p['layoutPlan'].get(key)
        if not b:
            return None
        tw, th = self.scale(p)
        return (b['x'] / tw / self.dpi, b['y'] / th / self.dpi, (b['x'] + b['width']) / tw / self.dpi,
                (b['y'] + b['height']) / th / self.dpi)

    def slice(self, p):
        if self.cache is None:
            raise Missing('no cache for %s/%s' % (self.run, self.book))
        cl = losses()
        s = cl.match_slice(p, cl.slices_of(self.cache))
        if s is None:
            raise Missing('no cached slice for %s' % self.label(p))
        return s

    def cleaned(self, p):
        return losses().ck.unpack_bitmap(self.slice(p)['cleaned'])

    def render(self, p, dpi=None, tmp=None):
        """The output page as grey levels in [0, 1] (1 white), at the output DPI unless given."""
        if not os.path.exists(self.pdf):
            raise Missing('no out.pdf')
        return render_pdf(self.pdf, p['outputPageIndex'] + 1, dpi or self.odpi)


def render_pdf(pdf, n, dpi):
    with tempfile.TemporaryDirectory() as t:
        subprocess.run(['pdftoppm', '-q', '-cropbox', '-f', str(n), '-l', str(n), '-r', '%g' % dpi, '-gray',
                        '-singlefile', pdf, os.path.join(t, 'p')], check=True)
        return np.asarray(Image.open(os.path.join(t, 'p.pgm')), float) / 255.0


@functools.lru_cache(None)
def get_run(run, book, variant):
    return Run(run, book, variant)


def scale_of(case, R, p=None):
    """How many times larger the run drew the sample than the run the case was measured on (one page, or the median
    of the book): 1.0 when the scale is the same, or when the change is not one uniform factor."""
    ref = case.get('ref', REF)
    if R.run == ref:
        return 1.0
    try:
        base = get_run(ref, R.book, 'default')
    except Missing:
        return 1.0
    k = runscale.factor(base.m, R.m, p['sourcePageIndex'] if p is not None else None) or 1.0
    if k != 1.0:
        R.used_scale = k
    return k


@functools.lru_cache(4)
def reference_page(ref, book, label, k, shape):
    """The cleaned page of the reference run, brought to a run's scale k and frame when k is not 1. A frame that is
    not the reference scaled by k is refused."""
    R0 = get_run(ref, book, 'default')
    bm = R0.cleaned(R0.page(label))
    if k == 1.0:
        return bm
    if not runscale.fits(bm.shape[::-1], shape[::-1], k):
        raise ValueError('the cleaned page is not the reference page scaled by %.3f' % k)
    return losses().scale_bitmap(bm, k, shape)


# ================================================================================================ pixels

def locate(rect, ref_bitmap, bitmap, dpi):
    """The rectangle found again on another cleaned page: (dx, dy, score). Normalized correlation of the
    rectangle and 0.3 in around it, searched within 0.6 in, at a quarter of the resolution."""
    k, pad, reach = 4, int(0.3 * dpi), int(0.6 * dpi)
    x0, y0, x1, y1 = [int(v) for v in rect[:4]]
    H, W = ref_bitmap.shape
    a0, b0, a1, b1 = max(0, x0 - pad), max(0, y0 - pad), min(W, x1 + pad), min(H, y1 + pad)
    tpl = ref_bitmap[b0:b1, a0:a1]
    H2, W2 = bitmap.shape
    c0, d0, c1, d1 = max(0, a0 - reach), max(0, b0 - reach), min(W2, a1 + reach), min(H2, b1 + reach)
    win = bitmap[d0:d1, c0:c1]

    def pool(a):
        h, w = a.shape[0] // k * k, a.shape[1] // k * k
        return a[:h, :w].reshape(h // k, k, w // k, k).mean((1, 3))
    T, Wn = pool(tpl.astype(float)), pool(win.astype(float))
    if T.shape[0] > Wn.shape[0] or T.shape[1] > Wn.shape[1] or T.std() == 0:
        return 0, 0, 0.0
    T = T - T.mean()
    num = signal.fftconvolve(Wn, T[::-1, ::-1], mode='valid')
    ones = np.ones(T.shape)
    s1 = signal.fftconvolve(Wn, ones, mode='valid')
    s2 = signal.fftconvolve(Wn * Wn, ones, mode='valid')
    var = np.maximum(s2 - s1 * s1 / T.size, 1e-9)
    ncc = num / np.sqrt(var * (T * T).sum())
    i = np.unravel_index(np.argmax(ncc), ncc.shape)
    dy, dx = (d0 + i[0] * k) - b0, (c0 + i[1] * k) - a0
    return int(dx), int(dy), float(ncc[i])


def relocated(rect, R, p, case):
    """rect in px of the run's cleaned page, and a note: found again on the run's cleaned page when it is not ref."""
    ref = case.get('ref', REF)
    if R.run == ref:
        return list(rect[:4]), ''
    bitmap, k = R.cleaned(p), scale_of(case, R, p)
    if k != 1.0:
        rect = [v * k for v in rect[:4]]
    dx, dy, score = locate(rect, reference_page(ref, R.book, R.label(p), k, bitmap.shape), bitmap, R.dpi)
    if score < 0.5:
        raise ValueError('not found again on the cleaned page (best correlation %.2f)' % score)
    return [rect[0] + dx, rect[1] + dy, rect[2] + dx, rect[3] + dy], (' moved %+d,%+d px' % (dx, dy) if dx or dy else '')


def black_fraction(R, p, rect):
    """Fraction of the cleaned page's black pixels inside rect that are black on the output (1 px tolerance)."""
    cl = losses()
    bm = R.cleaned(p)
    x0, y0, x1, y1 = [int(round(v)) for v in rect[:4]]
    sub = bm[max(0, y0):y1, max(0, x0):x1]
    ys, xs = np.nonzero(sub)
    if len(xs) == 0:
        return None, 0
    xs, ys = xs + max(0, x0), ys + max(0, y0)
    out = R.render(p) < 0.5
    geo = cl.Geo(p, out.shape, scale=R.odpi / R.dpi)
    if not geo.has_box:
        return 0.0, len(xs)
    X, Y = geo.f2o(xs, ys)
    blk, _ = cl.black_at(ndimage.binary_dilation(out, np.ones((3, 3), bool)), X, Y)
    return float(blk.mean()), len(xs)


def features(g, dpi):
    """Print against its local background, either polarity (white type on a dark cover counts): the distance of
    the grey level from its mean over 0.8 in. At 30 px per inch the weave of a cloth cover is averaged away."""
    return np.abs(g - ndimage.uniform_filter(g, size=int(dpi * 0.8)))


def pool(a, k):
    h, w = a.shape[0] // k * k, a.shape[1] // k * k
    return a[:h, :w].reshape(h // k, k, w // k, k).mean((1, 3))


def register(src, out):
    """Best (score, scale, dx, dy) placing the source map on the output map (normalized correlation)."""
    best = None
    for s in np.arange(0.5, 1.501, 0.02):
        S = ndimage.zoom(src, s, order=1)
        if S.size < 16:
            continue
        A = S - S.mean()
        B = out - out.mean()
        padded = np.pad(B, ((S.shape[0], S.shape[0]), (S.shape[1], S.shape[1])))
        c = signal.fftconvolve(padded, A[::-1, ::-1], mode='valid')
        i = np.unravel_index(np.argmax(c), c.shape)
        dy, dx = i[0] - S.shape[0], i[1] - S.shape[1]
        y0, x0 = max(dy, 0), max(dx, 0)
        y1, x1 = min(dy + S.shape[0], out.shape[0]), min(dx + S.shape[1], out.shape[1])
        if y1 - y0 < 4 or x1 - x0 < 4:
            continue
        a = S[y0 - dy:y1 - dy, x0 - dx:x1 - dx]
        b = out[y0:y1, x0:x1]
        a, b = a - a.mean(), b - b.mean()
        ncc = float((a * b).sum() / np.sqrt((a * a).sum() * (b * b).sum() + 1e-9))
        if best is None or ncc > best[0]:
            best = (ncc, float(s), int(dx), int(dy))
    return best


# ================================================================================================ kinds

def labels(case):
    return case.get('pages') or []


def kind_deskMask(case, R):
    modes = case.get('modes') or ['full']
    got, bad = [], []
    for l in labels(case):
        p = R.page(l) if l in R.pages else None
        idx = p['sourcePageIndex'] if p else next((q['sourcePageIndex'] for k, q in R.pruned.items() if k == l), None)
        if idx is None:
            raise Missing('page %s not in the run' % l)
        mode = (R.geom.get(idx, {}).get('deskMask') or {}).get('mode', 'none')
        got.append('%s %s' % (l, mode))
        if mode in modes:
            bad.append(l)
    return ('fail' if bad else 'pass'), 'desk mask ' + ', '.join(got)


def kind_boxAtLeast(case, R):
    got, bad = [], []
    k = scale_of(case, R)
    width, height = case['width'] * k, case['height'] * k
    for l in labels(case):
        b = R.box_in(R.page(l))
        if b is None:
            got.append('%s no box' % l)
            bad.append(l)
            continue
        w, h = b[2] - b[0], b[3] - b[1]
        got.append('%s %.2fx%.2f' % (l, w, h))
        if w < width or h < height:
            bad.append(l)
    return ('fail' if bad else 'pass'), 'box %s (wanted at least %.2fx%.2f in)' % (', '.join(got), width, height)


def kind_holds(case, R):
    need = case.get('frac', 0.9)
    got, bad = [], []
    for l in labels(case):
        p = R.page(l)
        for rect in case['rects']:
            name = rect[4] if len(rect) > 4 else 'rect'
            try:
                r, note = relocated(rect, R, p, case)
            except ValueError as e:
                got.append('%s %s: %s' % (l, name, e))
                bad.append(name)
                continue
            f, n = black_fraction(R, p, r)
            if f is None:
                got.append('%s %s: no ink on the cleaned page%s' % (l, name, note))
                bad.append(name)
                continue
            got.append('%s %s %.2f%s' % (l, name, f, note))
            if f < need:
                bad.append(name)
    return ('fail' if bad else 'pass'), 'drawn: ' + '; '.join(got) + ' (wanted %.2f)' % need


def kind_printTop(case, R):
    tol = case.get('tol', 0.06)
    got, bad = [], []
    inches = runscale.beyond_margin(case['inches'], MARGIN_Y, scale_of(case, R))
    for l in labels(case):
        p = R.page(l)
        try:
            r, note = relocated(case['rect'], R, p, case)
        except ValueError as e:
            return 'fail', '%s: %s' % (l, e)
        lp = p['layoutPlan']
        box = lp.get('sourceContentBox')
        if not box:
            got.append('%s no box' % l)
            bad.append(l)
            continue
        tw, th = R.scale(p)
        top = (lp['destinationOrigin']['y'] + r[1] * th - box['y']) / R.dpi
        got.append('%s %.2f%s' % (l, top, note))
        if abs(top - inches) > tol:
            bad.append(l)
    return ('fail' if bad else 'pass'), 'print top %s (wanted %.2f +- %.2f in)' % (', '.join(got), inches, tol)


def kind_oneCanvas(case, R):
    book = R.m['canonicalCanvasSizeAtProcessingDPI']
    want = labels(case) or sorted(R.pages)
    bad = []
    for l in want:
        c = R.page(l)['layoutPlan']['canvasSize']
        if c['width'] != book['width'] or c['height'] != book['height']:
            bad.append('%s %.2fx%.2f' % (l, c['width'] / R.dpi, c['height'] / R.dpi))
    text = 'book canvas %.2fx%.2f' % (book['width'] / R.dpi, book['height'] / R.dpi)
    return ('fail', text + '; own canvas: ' + ', '.join(bad)) if bad else ('pass', text + ' on every page')


def kind_canvasFits(case, R):
    least = runscale.beyond_margin(case['minHeight'], 2 * MARGIN_Y, scale_of(case, R))
    heights = {l: p['layoutPlan']['canvasSize']['height'] / R.dpi for l, p in R.pages.items()}
    short = sorted((l for l, h in heights.items() if h < least - 0.005), key=lambda l: R.pages[l]['outputPageIndex'])
    cut = []
    for l in labels(case):
        lp = R.page(l)['layoutPlan']
        b = lp.get('sourceContentBox')
        if not b:
            cut.append('%s no box' % l)
            continue
        top = lp['destinationOrigin']['y']
        if top < 0 or top + b['height'] > lp['canvasSize']['height']:
            cut.append('%s box %.2f in from %.2f on a %.2f in canvas' % (
                l, b['height'] / R.dpi, top / R.dpi, lp['canvasSize']['height'] / R.dpi))
    text = 'canvas %.2f to %.2f in (wanted at least %.2f)' % (min(heights.values()), max(heights.values()), least)
    if short:
        text += '; short: ' + ', '.join('%s %.2f' % (l, heights[l]) for l in short)
    if cut:
        text += '; cut at the canvas: ' + ', '.join(cut)
    return ('fail' if short or cut else 'pass'), text


def kind_kept(case, R):
    bad = ['%s %s' % (l, ('left out: %s' % R.pruned[l].get('kind')) if l in R.pruned else 'absent')
           for l in labels(case) if l not in R.pages]
    return ('fail', '; '.join(bad)) if bad else ('pass', 'kept: ' + ', '.join(labels(case)))


def pruned_with(R, word):
    word = (word or '').lower()
    return {l for l, q in R.pruned.items() if word in ((q.get('kind') or '') + ' ' + (q.get('reason') or '')).lower()}


def kind_pruned(case, R):
    hit = pruned_with(R, case.get('word'))
    got = ', '.join('%s %s' % (l, R.pruned[l].get('kind')) for l in labels(case) if l in R.pruned) or 'none'
    bad = [l for l in labels(case) if l not in hit]
    return ('fail' if bad else 'pass'), 'left out: %s%s' % (got, ('; not left out%s: %s' % (
        ' as "%s"' % case['word'] if case.get('word') else '', ', '.join(bad))) if bad else '')


def kind_coversOnly(case, R):
    hit, want, allow = pruned_with(R, 'cover'), set(labels(case)), set(case.get('allow') or [])
    text = 'left out as cover: %s (wanted %s%s)' % (', '.join(sorted(hit)) or 'none', ', '.join(sorted(want)) or 'none',
                                                   '; allowed %s' % ', '.join(sorted(allow)) if allow else '')
    return ('pass' if want <= hit <= want | allow else 'fail'), text


def kind_noneLeftOut(case, R):
    return ('pass', 'nothing left out') if not R.pruned else (
        'fail', 'left out: ' + ', '.join('%s %s' % (l, q.get('kind')) for l, q in sorted(R.pruned.items())))


def kind_samePruned(case, R):
    O = get_run(R.run, R.book, case['against'])
    a, b = sorted(R.pruned), sorted(O.pruned)
    return ('pass' if a == b else 'fail'), '%s left out %s, %s left out %s' % (
        R.variant, ', '.join(a) or 'none', O.variant, ', '.join(b) or 'none')


def kind_blank(case, R):
    got, bad = [], []
    for l in labels(case):
        if l in R.pruned:
            k = R.pruned[l].get('kind') or ''
            got.append('%s left out (%s)' % (l, k))
            if 'blank' not in k.lower():
                bad.append(l)
        elif l in R.pages:
            b = R.box_in(R.page(l))
            if b is None:
                got.append('%s kept, laid out blank' % l)
            else:
                got.append('%s kept with a box %.2fx%.2f in' % (l, b[2] - b[0], b[3] - b[1]))
                bad.append(l)
        else:
            raise Missing('page %s not in the run' % l)
    return ('fail' if bad else 'pass'), '; '.join(got)


def kind_trulyBlank(case, R):
    got, bad = [], []
    for l in labels(case):
        if l in R.pruned:
            got.append('%s pruned' % l)
            continue
        n = int((R.render(R.page(l)) < 0.5).sum())
        got.append('%s %d black px' % (l, n))
        if n:
            bad.append(l)
    return ('fail' if bad else 'pass'), '; '.join(got)


def kind_drawnWhole(case, R):
    min_score, min_ink = case.get('minScore', 0.35), case.get('minInk', 0.02)
    src_pdf = os.path.join(CORPUS, R.book, '00-pdf-orig', R.book + '.sample.pdf')
    got, bad = [], []
    for l in labels(case):
        p = R.page(l)
        D = 30
        src = features(render_pdf(src_pdf, R.scan(p['sourcePageIndex']), D), D)
        out = 1 - R.render(p, dpi=D)
        reg = register(src, out)
        if reg is None:
            got.append('%s not registered' % l)
            bad.append(l)
            continue
        score, s, dx, dy = reg
        H, W = src.shape
        inks = []
        for x0, y0, x1, y1, name in case['regions']:
            X0, Y0 = int(round(dx + x0 * W * s)) - 2, int(round(dy + y0 * H * s)) - 2
            X1, Y1 = int(round(dx + x1 * W * s)) + 2, int(round(dy + y1 * H * s)) + 2
            sub = out[max(0, Y0):max(0, Y1), max(0, X0):max(0, X1)]
            ink = float(sub.mean()) if sub.size else 0.0
            inks.append('%s %.2f' % (name, ink))
            if not (min_ink <= ink <= 0.97):
                bad.append('%s %s' % (l, name))
        if score < min_score:
            bad.append('%s score' % l)
        got.append('%s registered %.2f at scale %.2f; ink %s' % (l, score, s, ', '.join(inks)))
    return ('fail' if bad else 'pass'), '; '.join(got) + (' (failing: %s)' % ', '.join(bad) if bad else '')


def kind_offBorder(case, R):
    got, bad = [], []
    near = 3 * scale_of(case, R)
    for l in labels(case):
        p = R.page(l)
        tw, th = R.scale(p)
        size = None
        try:
            s = R.slice(p)
            size = (s['cleaned']['width'] * tw, s['cleaned']['height'] * th)
        except Missing:
            pass
        touch = []
        for r in p['layoutPlan'].get('retainedClusterBoxes') or []:
            edges = [e for e, hit in (('left', r['x'] <= near), ('top', r['y'] <= near),
                                      ('right', size is not None and r['x'] + r['width'] >= size[0] - near),
                                      ('foot', size is not None and r['y'] + r['height'] >= size[1] - near)) if hit]
            if edges:
                touch.append('%dx%d at %d,%d %s' % (r['width'], r['height'], r['x'], r['y'], '/'.join(edges)))
        got.append('%s %s' % (l, '; '.join(touch) if touch else 'none') + ('' if size else ' (top, left only)'))
        if touch:
            bad.append(l)
    return ('fail' if bad else 'pass'), 'clusters on the border: ' + ', '.join(got)


def kind_sameBlockWidth(case, R):
    tol = case.get('tol', 0.15) * scale_of(case, R)
    widths = []
    for l in labels(case):
        b = R.box_in(R.page(l), 'textBlockBox') or R.box_in(R.page(l))
        if b is None:
            return 'fail', '%s has no text block' % l
        widths.append((b[2] - b[0], l))
    lo, hi = min(widths), max(widths)
    return ('pass' if hi[0] - lo[0] <= tol else 'fail'), 'text block width %.2f (%s) to %.2f (%s) in, wanted within %.2f' % (
        lo[0], lo[1], hi[0], hi[1], tol)


KINDS = {k[5:]: v for k, v in globals().items() if k.startswith('kind_')}


def check_case(case, run):
    if case.get('listed'):
        return 'listed', case['listed']
    if case['kind'] not in KINDS:
        return 'fail', 'unknown kind %s' % case['kind']
    try:
        R = get_run(run, case['sample'], case.get('variant', 'default'))
        R.used_scale = None
        status, text = KINDS[case['kind']](case, R)
        return status, text + (' [scaled by %.3f]' % R.used_scale if R.used_scale else '')
    except Missing as e:
        return 'missing', str(e)


# ================================================================================================ commands

def table(run, book, variant):
    R = Run(run, book, variant)
    c = R.m['canonicalCanvasSizeAtProcessingDPI']
    print('== %s/%s: %d pages, %d left out, canvas %.2f x %.2f, dpi %d, ocr %s' % (
        book, variant, len(R.pages), len(R.pruned), c['width'] / R.dpi, c['height'] / R.dpi, R.dpi, R.m.get('ocrEngine')))
    print(' page  out  left-out        mask      cam  box (w x h in)  block w  canvas       top   border')
    rows = [(p['sourcePageIndex'], p.get('splitSide'), l) for l, p in list(R.pages.items()) + list(R.pruned.items())]
    for idx, side, l in sorted(rows, key=lambda r: (r[0], {'leftVerso': 0, 'single': 1, 'rightRecto': 2}.get(r[1], 1))):
        g = R.geom.get(idx, {})
        mode = (g.get('deskMask') or {}).get('mode', '-')
        cam = 'cam' if g.get('cameraPaperMask') else '-'
        if l in R.pruned:
            print(' %-5s  -   %-15s %-9s %-4s' % (l, R.pruned[l].get('kind'), mode, cam))
            continue
        p = R.pages[l]
        lp = p['layoutPlan']
        b, t = R.box_in(p), R.box_in(p, 'textBlockBox')
        cv = lp['canvasSize']
        border = sum(1 for r in lp.get('retainedClusterBoxes') or [] if r['x'] <= 3 or r['y'] <= 3)
        print(' %-5s %3d  %-15s %-9s %-4s %-15s %-8s %5.2fx%5.2f %5s %s' % (
            l, p['outputPageIndex'] + 1, '-', mode, cam,
            '%.2f x %.2f' % (b[2] - b[0], b[3] - b[1]) if b else 'blank', '%.2f' % (t[2] - t[0]) if t else '-',
            cv['width'] / R.dpi, cv['height'] / R.dpi,
            '%.2f' % (lp['destinationOrigin']['y'] / R.dpi) if b else '-', border or ''))


def probe(run, book, label, region, variant):
    """The ink of the cleaned page inside a region given in inches: its exact box in px, and how much is drawn."""
    R = Run(run, book, variant)
    p = R.page(label)
    bm = R.cleaned(p)
    x0, y0, x1, y1 = [float(v) * R.dpi for v in region.split(',')]
    lab, n = ndimage.label(bm, structure=np.ones((3, 3)))
    ids = set(np.unique(lab[int(y0):int(y1), int(x0):int(x1)])) - {0}
    boxes = ndimage.find_objects(lab)
    sel = [boxes[i - 1] for i in ids if boxes[i - 1] is not None]
    if not sel:
        print('no ink')
        return 0
    cx = [((s[1].start + s[1].stop) / 2, (s[0].start + s[0].stop) / 2, s) for s in sel]
    sel = [s for x, y, s in cx if x0 <= x <= x1 and y0 <= y <= y1]
    if not sel:
        print('no component centred in the region')
        return 0
    r = [min(s[1].start for s in sel), min(s[0].start for s in sel), max(s[1].stop for s in sel), max(s[0].stop for s in sel)]
    f, npx = black_fraction(R, p, r)
    b = R.box_in(p)
    print('rect [%d, %d, %d, %d] (%.2f,%.2f-%.2f,%.2f in), %d components, %d px, drawn %s; box %s' % (
        r[0], r[1], r[2], r[3], r[0] / R.dpi, r[1] / R.dpi, r[2] / R.dpi, r[3] / R.dpi, len(sel), npx,
        'n/a' if f is None else '%.2f' % f, b and '%.2f,%.2f-%.2f,%.2f' % b))
    return 0


def check(run, cases_path, samples, missing_ok, out):
    doc = json.load(open(cases_path))
    results, failed = [], 0
    counts = {}
    for case in doc['cases']:
        if samples and case['sample'] not in samples:
            continue
        status, text = check_case(case, run)
        failed += status == 'fail' or (status == 'missing' and not missing_ok)
        results.append(dict(case, status=status, text=text))
        key = case.get('cause', '-')
        counts.setdefault(key, {}).setdefault(status, 0)
        counts[key][status] += 1
        pages = ','.join(labels(case)) or 'all'
        if len(pages) > 18:
            pages = pages[:15] + '...'
        print('%-7s %-4s %-14s %-16s %-8s %-18s %s' % (status, key, case['kind'], case['sample'],
                                                     case.get('variant', 'default')[:8], pages, text))
    n = len(results)
    tally = lambda s: sum(1 for r in results if r['status'] == s)
    print('%d cases: %d pass, %d fail, %d missing, %d listed' % (n, tally('pass'), tally('fail'), tally('missing'), tally('listed')))
    for key in sorted(counts):
        print('  %-4s %s' % (key, ', '.join('%s %d' % (s, counts[key][s]) for s in ('pass', 'fail', 'missing', 'listed') if s in counts[key])))
    if out:
        with open(out, 'w') as f:
            json.dump(dict(run=run, results=results, counts=counts), f, indent=1)
            f.write('\n')
    return 1 if failed else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='cmd', required=True)
    t = sub.add_parser('table')
    t.add_argument('run')
    t.add_argument('book')
    t.add_argument('--variant', default='default')
    t.add_argument('--dir', action='append', default=[])
    c = sub.add_parser('check')
    c.add_argument('run')
    c.add_argument('--cases', default=DEFAULT_CASES)
    c.add_argument('--samples')
    c.add_argument('--variant-missing-ok', action='store_true')
    c.add_argument('--dir', action='append', default=[], help='book/variant=<dir>: read that variant from <dir> '
                   '(a proof run outside runs/<run-id>; its cache is <dir>/../cache)')
    c.add_argument('-o', dest='out')
    p = sub.add_parser('probe')
    p.add_argument('run')
    p.add_argument('book')
    p.add_argument('page')
    p.add_argument('region')
    p.add_argument('--variant', default='default')
    args = parser.parse_args()
    for d in getattr(args, 'dir', []):
        key, path = d.split('=', 1)
        book, variant = key.split('/', 1)
        DIRS[(book, variant)] = os.path.abspath(os.path.expanduser(path))
    if args.cmd == 'table':
        table(args.run, args.book, args.variant)
        return 0
    if args.cmd == 'probe':
        return probe(args.run, args.book, args.page, args.region, args.variant)
    return check(args.run, args.cases, set(args.samples.split(',')) if args.samples else None,
                 args.variant_missing_ok, args.out)


if __name__ == '__main__':
    sys.exit(main())

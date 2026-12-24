#!/opt/homebrew/bin/python3.14
"""check-losses.py: turn the confirmed losses of printed content of v1.1.0 into pass/fail on a run of the CLI.

  check-losses.py build-targets [--run v110] [--boxes Tests/Corpus/claim-boxes.*.json ...]
                       [--marks Tests/Corpus/mark-boxes.*.json ...]
                       [--exclude Tests/Corpus/excluded-targets.v110.json] -o Tests/Corpus/confirmed-losses.v110.json
  check-losses.py check <run-id> [--variant default] [--baseline <check result>] [--only-cause B1] [--samples a,b]
                       [--targets <list>] [--dir <variant dir> --sample <book> --cache <cache dir>] [-o <result>]
  check-losses.py page-ink <run-id> [--against v110] [--samples a,b] [-o <result>]
  check-losses.py sheet <run-id> --entry <index> -o <absolute png> [--variant default]
  check-losses.py sheet-new <run-id> --against v110 --sample <book> [--kind isolated|near] [--max 60] -o <absolute png>

The corpus root is $SCANTAILOR_CORPUS (default ~/Claude/Projects/ScanTailorReborn-samples). Results of the run
v110 are written under runs/fix/baseline-v110/, never under runs/v110/.

Targets of a loss come from the claim boxes of the review (runs/v110/review/*/claims-*.json) or, where a record of
the supplementary box file names the entry and page, from its boxes (cleaned px): a 'box' check up to 60 targets,
a 'region' check above (a strip of line ends, a foot of the page), which passes on ink rather than on every target.
Targets that a look showed to be junk (gutter shadow, paper rim, desk) are listed with the reason in the exclusion
file and dropped by exact box when the list is built.

Print that was lost before the cleaned page (small marks under a dither, line starts cut with a border) has no
component to select there. The mark files name it by hand: the page then gets a 'mark' check, whose targets are boxes
[x0, y0, x1, y1, inkPx, name] around the print on the cleaned page of a run (`ref`, default the run of the list). The
place is found on the run's cleaned page by the text around it (`context` px on each side, default 150; more where a
whole block of print was lost), whether the mark is there or not, and the output must
be black there on at least half of inkPx. A target with inkPx 0 is the white inside a letter (the hole of an o) that was
filled: at least half of its box must be white on the output. Every target of a mark check must hold.

When a run's cleaned page moved the ink (a change of deskew or dewarp), check relocates a target whose component is no
longer at its place: it is found by shape on the run's cleaned page against the cleaned page of the run the list was
built from (see relocate_target), and checked there; the result records the moves. Ink that changed shape stays stale.

A run that drew a sample larger or smaller than the run the list was built from (the scale is judged from the type, see
runscale.py) is checked with the targets scaled by the factor the two manifests give, per scan: the check then
carries `scaled`, and the output says "scaled by 1.102". A cleaned page of another size that is not such a uniform
scale is stale ("frame size changed").

What is written where: check writes runs/<run-id>/check-losses.json and page-ink runs/<run-id>/page-ink.json unless
-o names another file; with --dir, check writes runs/fix/adhoc/<label>/check-losses.json; build-targets, sheet and
sheet-new write only the file of -o.
"""
import argparse, glob, hashlib, json, math, os, re, shutil, subprocess, sys, tempfile, time
from collections import Counter, defaultdict
from concurrent.futures import ProcessPoolExecutor

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

CORPUS = os.path.expanduser(os.environ.get('SCANTAILOR_CORPUS') or '~/Claude/Projects/ScanTailorReborn-samples')
sys.path.insert(0, os.path.join(CORPUS, 'tools'))
import clipkit as ck  # noqa: E402
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import runscale  # noqa: E402

RUNS = os.path.join(CORPUS, 'runs')
REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DEFAULT_TARGETS = os.path.join(REPO, 'Tests', 'Corpus', 'confirmed-losses.v110.json')
DEFAULT_BOXES = sorted(glob.glob(os.path.join(REPO, 'Tests', 'Corpus', 'claim-boxes.*.json')))
DEFAULT_MARKS = sorted(glob.glob(os.path.join(REPO, 'Tests', 'Corpus', 'mark-boxes.*.json')))
DEFAULT_EXCLUDE = os.path.join(REPO, 'Tests', 'Corpus', 'excluded-targets.v110.json')
JOBS = 4
LOST = 0.30            # a component is lost when under 30 % of its pixels are black on the output
MIN_TARGET_PX = 12    # smaller lost components (dust, dither crumbs) never become targets
MAPPING_MIN = 0.97
MAX_CLAIM_TARGETS = 60  # a claim box selecting more lost components than this is a region, not a check
MAX_REGION_TARGETS = 1000  # a supplementary box may select a region (line ends, the foot of a page) up to this
REGION_CAUSES = {'A1', 'A2', 'A3', 'A4', 'C1', 'C3'}  # causes whose loss is a region of print (lines, side notes) cut off by the box or the canvas
REGION_INK, REGION_COUNT = 0.90, 0.80  # a region passes when the recovered targets hold 90 % of the ink and 80 % of the targets
SIZE_BINS = [(0, 25), (25, 100), (100, 400), (400, None)]     # ink of the retained clusters that must be black on the output to trust a page's mapping
CONTROL_SAMPLES = ['flannery.1993', 'timmermann.2015', 'EN', 'cajetan-ii-ii-64-7']
STRUCT8 = np.ones((3, 3), bool)
RELOCATE_RADIUS = 240      # cleaned px a stale target is searched within (the dewarp of 36d45fe moved ink up to ~210 px)
RELOCATE_CONTEXT = 48      # cleaned px of the page around the target that must match with it
RELOCATE_CONTEXT_MIN = 0.85  # cosine of the context bitmaps at the match
RELOCATE_UNIQUE = 0.95     # the best other place (more than 6 px away) must match under this fraction of the best
RELOCATE_SHAPE = 0.75      # IoU of the components found with the target's component on the reference page, sheared
RELOCATE_SHEARS = np.round(np.arange(-0.40, 0.401, 0.04), 2)   # vertical shears of the columns tried (dy per px of x)
MARK_CONTEXT = 150         # cleaned px of the page around a mark by which its place is found (the mark itself may be missing)
MARK_IN_PLACE = 0.98       # the page around it is the same at the same place: taken without a search
MARK_CONTEXT_MIN = 0.70    # cosine of the context bitmaps at that place
EDGE_TOL = 2               # cleaned px each edge of a component may differ from the target's box
SCALED_EDGE_TOL = 4        # the same on a run of another scale: its page was rendered and binarized anew
SCALED_SHAPE = 0.60        # RELOCATE_SHAPE on a run of another scale, for the same reason


# ================================================================================================ paths

def result_dir(run):
    """Where results of a run are written (never under runs/v110)."""
    return os.path.join(RUNS, 'fix', 'baseline-v110') if run == 'v110' else os.path.join(RUNS, run)


def guard(path):
    p = os.path.realpath(path)
    if p.startswith(os.path.realpath(os.path.join(RUNS, 'v110')) + os.sep):
        sys.exit('refusing to write under runs/v110: %s' % path)
    return path


def dump(obj, path):
    guard(path)
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, 'w') as f:
        json.dump(obj, f, indent=1)
        f.write('\n')


# ================================================================================================ geometry

def rect_of(d):
    return [d['x'], d['y'], d['x'] + d['width'], d['y'] + d['height']]


class Geo:
    """Cleaned page px (frame of the cache bitmap) <-> output px of one output page.

    Manifest boxes live in the layout frame, which is the cleaned page scaled by textBlockScale (width, height)
    when the page carries one. Output px = (layout px - box + origin) * s, with s = outputDPI / processingDPI of
    the manifest (`scale`, normally 0.5). The rendered size is only a fallback: on an odd canvas width the page is
    rounded to whole output px (1930 px for a 3861 px canvas), and rendered / canvas is then off by up to half an
    output px at the far edge, which made the right half of such pages count as undrawn. The rendered size is used
    only when it is more than 1 px away from canvas * scale on an axis (an output that was really scaled).
    The output's pixel X covers layout px 2X-1..2X, hence the +0.5."""

    def __init__(self, page, out_shape, scale=None):
        lp = page['layoutPlan']
        tb = page.get('textBlockScale') or {}
        self.tw, self.th = float(tb.get('width', 1.0)), float(tb.get('height', 1.0))
        b = lp.get('sourceContentBox')
        self.has_box = b is not None
        self.bx, self.by = (b['x'], b['y']) if b else (0, 0)
        self.ox, self.oy = lp['destinationOrigin']['x'], lp['destinationOrigin']['y']
        c = lp['canvasSize']
        self.H, self.W = out_shape
        self.sx, self.sy = self.W / c['width'], self.H / c['height']
        if scale is not None:
            if abs(c['width'] * scale - self.W) <= 1:
                self.sx = scale
            if abs(c['height'] * scale - self.H) <= 1:
                self.sy = scale

    def f2o(self, xs, ys):
        X = np.floor((np.asarray(xs, float) * self.tw - self.bx + self.ox) * self.sx + 0.5).astype(np.int64)
        Y = np.floor((np.asarray(ys, float) * self.th - self.by + self.oy) * self.sy + 0.5).astype(np.int64)
        return X, Y

    def o2f(self, X, Y):
        return (((X / self.sx) + self.bx - self.ox) / self.tw, ((Y / self.sy) + self.by - self.oy) / self.th)

    def box_f2o(self, b):
        x0, y0 = self.f2o(b[0], b[1]); x1, y1 = self.f2o(b[2], b[3])
        return [int(x0), int(y0), int(x1), int(y1)]

    def layout_to_cleaned(self, r):
        return [r[0] / self.tw, r[1] / self.th, r[2] / self.tw, r[3] / self.th]


def black_at(out_dil, X, Y):
    H, W = out_dil.shape
    ok = (X >= 0) & (Y >= 0) & (X < W) & (Y < H)
    v = np.zeros(len(X), bool)
    v[ok] = out_dil[Y[ok], X[ok]]
    return v, ok


# ================================================================================================ cache, renders

def match_slice(page, slices):
    """The cached slice an output page was rendered from: same side, skew and dewarp, and the detection boxes of
    the manifest (scaled by textBlockScale when there is one)."""
    lp = page['layoutPlan']
    tb = page.get('textBlockScale') or {}
    tw, th = float(tb.get('width', 1.0)), float(tb.get('height', 1.0))
    rej = [rect_of(r) for r in lp.get('rejectedClusterBoxes', [])]
    ret = [rect_of(r) for r in lp.get('retainedClusterBoxes', [])]
    box = rect_of(lp['sourceContentBox']) if lp.get('sourceContentBox') else None

    def sc(r):
        return [r[0] * tw, r[1] * th, r[2] * tw, r[3] * th]

    def same(a, b, tol=3.0):
        return len(a) == len(b) and all(all(abs(u - v) <= tol for u, v in zip(p, q)) for p, q in zip(a, b))

    best, bscore = None, -1
    for s in slices:
        if s.get('side') != page.get('splitSide'):
            continue
        if abs(s.get('appliedSkewDegrees', 0) - page.get('skewAngleDegrees', 0)) > 1e-6:
            continue
        if bool(s.get('dewarpApplied')) != bool(page.get('dewarpApplied')):
            continue
        det = s['detection']
        score = 0
        if same([sc(rect_of(r)) for r in det.get('rejectedBoxes', [])], rej):
            score += 2
        if same([sc(rect_of(c['exactBounds'])) for c in det.get('retainedClusters', [])], ret):
            score += 2
        cb = det.get('contentBox')
        if cb and box and same([sc(rect_of(cb))], [box]):
            score += 1
        if score < 2 and ret:
            # the layout may change the detection after the slice (a box trimmed, a cluster dropped): accept a
            # slice of the same skew that holds at least half of the retained clusters (the mapping check decides)
            sr = [sc(rect_of(c['exactBounds'])) for c in det.get('retainedClusters', [])]
            shared = sum(1 for r in ret if any(same([r], [q]) for q in sr))
            if shared >= 0.5 * len(ret):
                score = max(score, 1 + shared / len(ret))
        if score < 2 and not ret and box is None:
            score = max(score, 1.5)   # a page left without content: same side and skew is all there is to match
        if score > bscore:
            best, bscore = s, score
    return best if bscore >= 1.5 else None


_SLICES = {}


def slices_of(cache_dir):
    key = os.path.realpath(cache_dir)
    if key not in _SLICES:
        if len(_SLICES) >= 2:   # a run and the run it is compared with
            _SLICES.pop(next(iter(_SLICES)))
        _SLICES[key] = ck.load_slices(key) if os.path.isdir(os.path.join(key, 'slice')) else []
    return _SLICES[key]


def render_page(pdf, n, dpi, tmp):
    key = hashlib.sha1(('%s|%d|%d' % (os.path.realpath(pdf), os.path.getmtime(pdf), dpi)).encode()).hexdigest()[:16]
    base = os.path.join(tmp, '%s-%04d' % (key, n))
    if not os.path.exists(base + '.pgm'):
        ck.sh(['pdftoppm', '-cropbox', '-r', '%g' % dpi, '-gray', '-f', str(n), '-l', str(n), '-singlefile', pdf, base + '.part'])
        os.replace(base + '.part.pgm', base + '.pgm')
    return np.asarray(Image.open(base + '.pgm').convert('L')) < 128


class Variant:
    def __init__(self, vdir, cache, tmp):
        self.dir, self.cache, self.tmp = vdir, cache, tmp
        self.manifest = json.load(open(os.path.join(vdir, 'manifest.json')))
        self.pdf = os.path.join(vdir, 'out.pdf')
        self.pages = {p['outputPageIndex'] + 1: p for p in self.manifest['pages']}
        self.by_scan = {(p['sourcePageIndex'], p['splitSide']): p for p in self.manifest['pages']}
        self.dpi = self.manifest.get('outputDPI', 300)
        self.pdpi = self.manifest.get('processingDPI', 600)

    def out(self, n):
        return render_page(self.pdf, n, self.dpi, self.tmp)

    def cleaned(self, page):
        s = match_slice(page, slices_of(self.cache))
        return None if s is None else ck.unpack_bitmap(s['cleaned'])

    def geo(self, page, out_shape):
        """The mapping of one output page, at the manifest's output / processing resolution."""
        return Geo(page, out_shape, scale=self.dpi / self.pdpi)

    def scale_note(self, page, out_shape):
        c = page['layoutPlan']['canvasSize']
        exp = self.dpi / self.pdpi
        sx, sy = out_shape[1] / c['width'], out_shape[0] / c['height']
        if abs(sx / exp - 1) > 0.01 or abs(sy / exp - 1) > 0.01:
            return 'output scaled: %.4f x %.4f (expected %.4f)' % (sx, sy, exp)
        return None


# ================================================================================================ page analysis

class PageInk:
    """Components of a cleaned page and how much of each is black on the output (1 output px of tolerance)."""

    def __init__(self, cl, out, geo, page):
        self.cl, self.out, self.geo, self.page = cl, out, geo, page
        self.od = ndimage.binary_dilation(out, STRUCT8)
        self.lab, n = ndimage.label(cl, structure=STRUCT8)
        ys, xs = np.nonzero(cl)
        X, Y = geo.f2o(xs, ys)
        blk, onp = black_at(self.od, X, Y)
        lbl = self.lab[ys, xs]
        self.px = np.bincount(lbl, minlength=n + 1)
        self.black = np.bincount(lbl, weights=blk, minlength=n + 1)
        self.frac = self.black / np.maximum(1, self.px)
        sl = ndimage.find_objects(self.lab)
        self.box = np.zeros((n + 1, 4), np.int64)
        for i, s in enumerate(sl, start=1):
            if s is not None:
                self.box[i] = [s[1].start, s[0].start, s[1].stop, s[0].stop]
        self.n = n
        self.cx = (self.box[:, 0] + self.box[:, 2]) / 2.0
        self.cy = (self.box[:, 1] + self.box[:, 3]) / 2.0
        lp = page['layoutPlan']
        self.content = geo.layout_to_cleaned(rect_of(lp['sourceContentBox'])) if lp.get('sourceContentBox') else None
        self.retained = [geo.layout_to_cleaned(rect_of(r)) for r in lp.get('retainedClusterBoxes', [])]
        self.junk = [geo.layout_to_cleaned(rect_of(r)) for r in lp.get('rejectedClusterBoxes', [])
                     if r['height'] > 150 and r['width'] < 20]
        self.ys, self.xs, self.blk, self.onp = ys, xs, blk, onp

    def mapping_check(self):
        """Fraction of the retained clusters' ink (inside the content box, landing on the output page) black."""
        if not self.retained or self.content is None:
            return None
        keep = np.zeros(self.cl.shape, bool)
        H, W = self.cl.shape
        c = self.content
        for r in self.retained:
            x0, y0 = int(math.floor(max(r[0], c[0], 0))), int(math.floor(max(r[1], c[1], 0)))
            x1, y1 = int(math.ceil(min(r[2], c[2], W))), int(math.ceil(min(r[3], c[3], H)))
            if x1 > x0 and y1 > y0:
                keep[y0:y1, x0:x1] = True
        sel = keep[self.ys, self.xs] & self.onp
        if sel.sum() < 200:
            return None
        return float(self.blk[sel].mean())

    def ids(self):
        return np.arange(1, self.n + 1)

    def lost(self, min_px=1):
        i = self.ids()
        return i[(self.frac[1:] < LOST) & (self.px[1:] >= min_px)]

    def inside(self, ids, r):
        return ids[(self.cx[ids] >= r[0]) & (self.cx[ids] <= r[2]) & (self.cy[ids] >= r[1]) & (self.cy[ids] <= r[3])]

    def target(self, i):
        b = self.box[i]
        return [int(b[0]), int(b[1]), int(b[2]), int(b[3]), int(self.px[i])]

    def wholly_inside(self, ids, rects):
        """The components of ids whose pixels all lie inside the union of rects (cleaned px)."""
        H, W = self.cl.shape
        m = np.zeros((H, W), bool)
        for r in rects:
            x0, y0 = max(0, int(math.floor(r[0]))), max(0, int(math.floor(r[1])))
            x1, y1 = min(W, int(math.ceil(r[2]))), min(H, int(math.ceil(r[3])))
            if x1 > x0 and y1 > y0:
                m[y0:y1, x0:x1] = True
        inm = np.bincount(self.lab[self.ys, self.xs], weights=m[self.ys, self.xs], minlength=self.n + 1)
        return ids[inm[ids] >= self.px[ids]]

    def longer(self, ids):
        b = self.box[ids]
        return np.maximum(b[:, 2] - b[:, 0], b[:, 3] - b[:, 1])


def evaluate_target(t, cl, od, geo, tol=EDGE_TOL):
    """(status, expected px, recovered fraction) of one target on a run: stale when the cleaned ink of the
    components inside the box (padded by tol px) is under half of the stored ink."""
    x0, y0, x1, y1, ink = t
    H, W = cl.shape
    p = tol + 2
    a0, b0, a1, b1 = max(0, x0 - p), max(0, y0 - p), min(W, x1 + p), min(H, y1 + p)
    if a1 <= a0 or b1 <= b0:
        return 'stale', 0, 0.0
    sub = cl[b0:b1, a0:a1]
    lab, n = ndimage.label(sub, structure=STRUCT8)
    if n == 0:
        return 'stale', 0, 0.0
    sl = ndimage.find_objects(lab)
    keep = np.zeros(n + 1, bool)
    same = np.zeros(n + 1, bool)
    for i, s in enumerate(sl, start=1):
        bx0, by0, bx1, by1 = s[1].start + a0, s[0].start + b0, s[1].stop + a0, s[0].stop + b0
        if bx0 >= x0 - tol and by0 >= y0 - tol and bx1 <= x1 + tol and by1 <= y1 + tol:
            keep[i] = True
            if abs(bx0 - x0) <= tol and abs(by0 - y0) <= tol and abs(bx1 - x1) <= tol and abs(by1 - y1) <= tol:
                same[i] = True
    # the target itself when the cleaned page still has it; otherwise whatever ink lies inside its box
    m = (same if same.any() else keep)[lab]
    exp = int(m.sum())
    if exp < 0.5 * ink:
        return 'stale', exp, 0.0
    ys, xs = np.nonzero(m)
    X, Y = geo.f2o(xs + a0, ys + b0)
    v, _ = black_at(od, X, Y)
    f = float(v.mean())
    return ('recovered' if f >= 0.5 else 'lost'), exp, f


def target_mask(t, cl, tol=EDGE_TOL):
    """The target's component(s) on a cleaned page, as a mask over its box: the components whose bounding box is the
    target's (within tol px), as in evaluate_target. None when the page has no such component."""
    x0, y0, x1, y1, ink = t
    H, W = cl.shape
    p = tol + 2
    a0, b0, a1, b1 = max(0, x0 - p), max(0, y0 - p), min(W, x1 + p), min(H, y1 + p)
    if a1 <= a0 or b1 <= b0:
        return None
    lab, n = ndimage.label(cl[b0:b1, a0:a1], structure=STRUCT8)
    keep = np.zeros(n + 1, bool)
    for i, s in enumerate(ndimage.find_objects(lab), start=1):
        bx0, by0, bx1, by1 = s[1].start + a0, s[0].start + b0, s[1].stop + a0, s[0].stop + b0
        if abs(bx0 - x0) <= tol and abs(by0 - y0) <= tol and abs(bx1 - x1) <= tol and abs(by1 - y1) <= tol:
            keep[i] = True
    m = keep[lab]
    if not m.any():
        return None
    return m, a0, b0


def _crop(img, x0, y0, x1, y1):
    """img[y0:y1, x0:x1] as float32, zero outside the page."""
    H, W = img.shape
    out = np.zeros((y1 - y0, x1 - x0), np.float32)
    sx0, sy0, sx1, sy1 = max(0, x0), max(0, y0), min(W, x1), min(H, y1)
    if sx1 > sx0 and sy1 > sy0:
        out[sy0 - y0:sy1 - y0, sx0 - x0:sx1 - x0] = img[sy0:sy1, sx0:sx1]
    return out


def _pool(a, k):
    if k == 1:
        return a
    h, w = a.shape[0] // k * k, a.shape[1] // k * k
    return a[:h, :w].reshape(h // k, k, w // k, k).mean(axis=(1, 3))


def _ncc(B, K):
    """Cosine of K against every window of B that holds it (valid positions): FFT correlation over the window's
    energy (integral image)."""
    from scipy.fft import irfft2, next_fast_len, rfft2
    kh, kw = K.shape
    if kh > B.shape[0] or kw > B.shape[1]:
        return np.zeros((0, 0))
    sh = (next_fast_len(B.shape[0] + kh), next_fast_len(B.shape[1] + kw))
    c = irfft2(rfft2(B, sh) * rfft2(K[::-1, ::-1], sh), sh)[kh - 1:B.shape[0], kw - 1:B.shape[1]]
    S = np.pad(np.cumsum(np.cumsum(B * B, 0), 1), ((1, 0), (1, 0)))
    e = S[kh:, kw:] - S[:-kh, kw:] - S[kh:, :-kw] + S[:-kh, :-kw]
    nk = float((K * K).sum())
    return np.where(e > 1e-6, c / np.sqrt(max(nk, 1e-6) * np.maximum(e, 1e-6)), 0.0)


def _shear(a, s, cx):
    """Shift column x of a down by round(s * (x - cx)), zero fill: the local form of a change of dewarp, which moves
    the columns of a page up or down by an amount that varies along the line."""
    H, W = a.shape
    out = np.zeros_like(a)
    for x, d in enumerate(np.round(s * (np.arange(W) - cx)).astype(int)):
        if 0 <= d < H:
            out[d:, x] = a[:H - d, x]
        elif -H < d < 0:
            out[:H + d, x] = a[-d:, x]
    return out


def match_context(t, ref, cl, context):
    """Where the page around a target's box (context px on each side) lies on a run's cleaned page: the match of
    relocate_target. (score, second best / best, dx, dy, shear, the patch (cx, cy, half width, half height, pad)), or
    None when there is nothing to match."""
    x0, y0, x1, y1 = t[:4]
    icx, icy = (x0 + x1) // 2, (y0 + y1) // 2
    C, R, k = context, RELOCATE_RADIUS, 2
    hw, hh = (x1 - x0) // 2 + C, (y1 - y0) // 2 + C
    pad = int(np.ceil(max(abs(RELOCATE_SHEARS[0]), abs(RELOCATE_SHEARS[-1])) * hw)) + 2
    A = _crop(ref, icx - hw, icy - hh - pad, icx + hw, icy + hh + pad)
    if A.sum() == 0:
        return None
    M = R + max(hw, hh) + 4
    B = _crop(cl, icx - M, icy - M, icx + M, icy + M)
    if B.sum() == 0:
        return None
    Bd = _pool(B, k)
    # coarse: every shear, the whole search window, half resolution
    best = None
    for s in RELOCATE_SHEARS:
        Kd = _pool(_shear(A, s, hw)[pad:pad + 2 * hh], k)
        cos = _ncc(Bd, Kd)
        if cos.size == 0:
            continue
        iy, ix = np.unravel_index(int(np.argmax(cos)), cos.shape)
        if best is None or cos[iy, ix] > best[0]:
            best = (float(cos[iy, ix]), s, int(ix), int(iy), cos)
    if best is None:
        return None
    _, s0, ix, iy, cos = best
    m = cos.copy()
    m[max(0, iy - 3):iy + 4, max(0, ix - 3):ix + 4] = -1
    second = float(m.max()) if m.size else 0.0
    # fine: shears around the coarse one, +-4 px around the coarse place, full resolution
    px, py = ix * k - M + hw, iy * k - M + hh   # the move of the patch (its top-left is icx - hw, icy - hh)
    fine = None
    for s in np.arange(s0 - 0.04, s0 + 0.0401, 0.01):
        K = _shear(A, s, hw)[pad:pad + 2 * hh]
        Bf = _crop(cl, icx - hw + px - 4, icy - hh + py - 4, icx + hw + px + 5, icy + hh + py + 5)
        c = _ncc(Bf, K)
        if c.size == 0:
            continue
        jy, jx = np.unravel_index(int(np.argmax(c)), c.shape)
        if fine is None or c[jy, jx] > fine[0]:
            fine = (float(c[jy, jx]), float(s), px + int(jx) - 4, py + int(jy) - 4)
    if fine is None:
        return None
    score, s, dx, dy = fine
    return score, second / best[0], dx, dy, s, (icx, icy, hw, hh, pad)


def relocate_target(t, ref, cl, od, geo, diag=None, scaled=False):
    """Find a target whose component is no longer at its place on a run's cleaned page (a change of deskew or dewarp
    moved the ink). The target's component on the reference cleaned page (the run the targets were built from), with
    RELOCATE_CONTEXT px of the page around it, is matched against the run's cleaned page within RELOCATE_RADIUS px,
    allowing a vertical shear of the columns (a dewarp moves the columns of a line by different amounts): normalised
    correlation at half resolution over shears of -0.4..0.4, then refined at full resolution. The match is accepted
    only when it is strict: the context matches (cosine >= RELOCATE_CONTEXT_MIN), no offset more than 6 px away
    matches nearly as well (under RELOCATE_UNIQUE of the best), and the run has at that place one or more components
    with the target's shape (the sheared reference component; bounding box within 3 px, IoU >= RELOCATE_SHAPE).
    Returns (status, expected px, recovered fraction, dx, dy, shear), with (dx, dy) the move of the target's centre,
    or None when no such match exists (the target is then evaluated in place, as before); diag, a dict, gets the
    reason and the scores. scaled: t and ref were brought to the run's scale (ScaledReference), and the component's
    edges and shape are held to the wider tolerances of a page that was binarized anew."""
    diag = {} if diag is None else diag
    box_tol, shape_min = (SCALED_EDGE_TOL, SCALED_SHAPE) if scaled else (3, RELOCATE_SHAPE)
    tm = target_mask(t, ref)
    if tm is None:
        diag['why'] = 'not on the reference page'
        return None
    m0, a0, b0 = tm
    found = match_context(t, ref, cl, RELOCATE_CONTEXT)
    if found is None:
        return None
    score, second, dx, dy, s, (icx, icy, hw, hh, pad) = found
    diag.update(context=round(score, 3), second=round(second, 3), dx=int(dx), dy=int(dy), shear=round(float(s), 2))
    if score < RELOCATE_CONTEXT_MIN:
        diag['why'] = 'context'
        return None
    if second >= RELOCATE_UNIQUE:
        diag['why'] = 'not unique'
        return None
    # the target's component, sheared, at the place found: the run's components there must have its shape
    P = _shear(_place(m0, a0, b0, icx, icy, hw, hh, pad), s, hw)[pad:pad + 2 * hh] > 0.5
    ys, xs = np.nonzero(P)
    if not len(ys):
        return None
    X0, Y0 = icx - hw + dx, icy - hh + dy           # run px of P's top-left
    px0, py0, px1, py1 = xs.min() + X0, ys.min() + Y0, xs.max() + 1 + X0, ys.max() + 1 + Y0
    Hc, Wc = cl.shape
    a1, b1 = max(0, px0 - 6), max(0, py0 - 6)
    a2, b2 = min(Wc, px1 + 6), min(Hc, py1 + 6)
    if a2 <= a1 or b2 <= b1:
        return None
    lab, n = ndimage.label(cl[b1:b2, a1:a2], structure=STRUCT8)
    Pm = np.zeros(lab.shape, bool)
    Pm[ys + Y0 - b1, xs + X0 - a1] = True
    # components that lie mostly on the predicted shape
    on = np.bincount(lab[Pm], minlength=n + 1)
    tot = np.bincount(lab.ravel(), minlength=n + 1)
    keep = (on >= 0.5 * tot) & (tot > 0)
    keep[0] = False
    Q = keep[lab]
    if not Q.any():
        diag['why'] = 'no component'
        return None
    qy, qx = np.nonzero(Q)
    iou = 0.0
    for ey in (-1, 0, 1):
        for ex in (-1, 0, 1):
            S = np.roll(np.roll(Pm, ey, 0), ex, 1)
            iou = max(iou, float((S & Q).sum()) / max(1, int((S | Q).sum())))
    diag['iou'] = round(iou, 3)
    # (a component that runs on out of the window ends more than 3 px from the predicted box: refused here)
    diag['box'] = int(max(abs(qx.min() + a1 - px0), abs(qy.min() + b1 - py0), abs(qx.max() + 1 + a1 - px1),
                          abs(qy.max() + 1 + b1 - py1)))
    if diag['box'] > box_tol:
        diag['why'] = 'box'
        return None
    if iou < shape_min:
        diag['why'] = 'shape'
        return None
    X, Y = geo.f2o(qx + a1, qy + b1)
    v, _ = black_at(od, X, Y)
    f = float(v.mean())
    return ('recovered' if f >= 0.5 else 'lost'), int(Q.sum()), f, int(dx), int(dy), round(float(s), 2)


def _place(m0, a0, b0, icx, icy, hw, hh, pad):
    """The reference mask m0 (top-left a0, b0) on the patch frame of relocate_target."""
    P = np.zeros((2 * hh + 2 * pad, 2 * hw), np.float32)
    ox, oy = a0 - (icx - hw), b0 - (icy - hh - pad)
    ys, xs = np.nonzero(m0)
    ys, xs = ys + oy, xs + ox
    ok = (ys >= 0) & (xs >= 0) & (ys < P.shape[0]) & (xs < P.shape[1])
    P[ys[ok], xs[ok]] = 1
    return P


class Reference:
    """The cleaned pages of the run the targets were built from (its cache), read only to relocate targets."""

    def __init__(self, vdir, cache, tmp):
        self.V = Variant(vdir, cache, tmp) if os.path.exists(os.path.join(vdir, 'manifest.json')) else None
        self.memo = {}

    def cleaned(self, scan, side, frame):
        key = (scan, side)
        if key not in self.memo:
            page = self.V.by_scan.get(key) if self.V else None
            self.memo[key] = self.V.cleaned(page) if page is not None else None
        cl = self.memo[key]
        return cl if cl is not None and list(cl.shape[::-1]) == list(frame) else None


def scale_target(t, k):
    """A target's box and ink on a page k times as large."""
    return [int(round(v * k)) for v in t[:4]] + [int(round(t[4] * k * k))] + list(t[5:])


def scale_bitmap(cl, k, shape):
    """A cleaned page k times as large, on a frame of the given (height, width)."""
    H, W = cl.shape
    im = Image.fromarray(np.where(cl, 255, 0).astype(np.uint8)).resize((int(round(W * k)), int(round(H * k))), Image.BILINEAR)
    a = np.asarray(im) >= 128
    out = np.zeros(shape, bool)
    h, w = min(shape[0], a.shape[0]), min(shape[1], a.shape[1])
    out[:h, :w] = a[:h, :w]
    return out


def page_scale(ref, V, rec, cl):
    """The factor by which the run's cleaned page (cl) of a check is larger than the page its targets were built on:
    1.0 when the frames are equal, None when the page changed in another way than by a uniform scale."""
    frame = [int(cl.shape[1]), int(cl.shape[0])]
    if frame == list(rec['frame']):
        return 1.0
    if ref is None or ref.V is None:
        return None
    k = runscale.factor(ref.V.manifest, V.manifest, rec['scan'])
    return k if k is not None and k != 1.0 and runscale.fits(rec['frame'], frame, k) else None


def place_target(t, cl, od, geo, ref, scaled=False):
    """evaluate_target, or relocate_target when the target's component is no longer at its place on the run's
    cleaned page and the reference page (ref, or None) is at hand. Returns (status, expected px, fraction), the
    move (dx, dy, shear) or None, and the reason a relocation was refused (or None). scaled: t and ref are at the
    run's scale, which is not the one the target was built on."""
    tol = SCALED_EDGE_TOL if scaled else EDGE_TOL
    if ref is not None and target_mask(t, cl, tol) is None:
        d = {}
        r = relocate_target(t, ref, cl, od, geo, d, scaled)
        if r is not None:
            return r[:3], r[3:], None
        return evaluate_target(t, cl, od, geo, tol), None, d.get('why')
    return evaluate_target(t, cl, od, geo, tol), None, None


def place_mark(t, ref, cl, out, geo, context=MARK_CONTEXT):
    """A target of a mark check: found by the page around it (match_context), not by its own ink, which a run may
    lack. Returns the same as place_target: recovered when the output is black there on half of the mark's ink (inkPx
    0: white on half of the box), stale when the place is not found."""
    if ref is None:
        return ('stale', 0, 0.0), None, 'no reference page'
    x0, y0, x1, y1, ink = t[:5]
    A, B = (_crop(b, x0 - context, y0 - context, x1 + context, y1 + context) for b in (ref, cl))
    if A.sum() and (A * B).sum() >= MARK_IN_PLACE * np.sqrt(float(A.sum()) * float(B.sum())):
        dx, dy, s, patch = 0, 0, 0.0, (0,)          # the page did not move here: no search
    else:
        found = match_context(t, ref, cl, context)
        if found is None or found[0] < MARK_CONTEXT_MIN:
            return ('stale', 0, 0.0), None, 'context'
        _, second, dx, dy, s, patch = found
        if second >= RELOCATE_UNIQUE:
            return ('stale', 0, 0.0), None, 'not unique'
    yy, xx = np.mgrid[y0:y1, x0:x1]
    xx, yy = xx.ravel(), yy.ravel()
    X, Y = geo.f2o(xx + dx, yy + dy + np.round(s * (xx - patch[0])))
    v, on = black_at(out, X, Y)
    n, exp = (int(v.sum()), ink) if ink else (int((on & ~v).sum()), len(v))
    f = min(1.0, n / max(1, exp))
    move = (int(dx), int(dy), round(float(s), 2)) if dx or dy else None
    return ('recovered' if f >= 0.5 else 'lost', exp, f), move, None


def check_passes(sel, n_rec, n_eval, ink_rec=None, ink_eval=None):
    """mark: all targets. claim, box: all targets when there are up to 3, else 90 % of them. page (B1): 90 %. region:
    the recovered targets hold 90 % of the evaluated ink and are 80 % of the evaluated targets (a region of line ends
    may hold a few fragments of a gutter shadow or paper edge that a fix rightly leaves out; ink keeps a crumb from
    weighing like a word)."""
    if n_eval == 0:
        return False
    if sel == 'region':
        return (ink_eval is not None and ink_eval > 0 and ink_rec >= REGION_INK * ink_eval
                and n_rec >= math.ceil(REGION_COUNT * n_eval - 1e-9))
    if sel == 'mark' or (sel in ('claim', 'box') and n_eval <= 3):
        return n_rec == n_eval
    return n_rec >= math.ceil(0.9 * n_eval - 1e-9)


# ================================================================================================ ids and claims

def load_claims():
    claims, verdicts = {}, {}
    for f in sorted(glob.glob(os.path.join(RUNS, 'v110', 'review', '*', 'claims-*.json'))):
        for c in json.load(open(f)):
            c['_file'] = os.path.relpath(f, RUNS)
            claims[c['id']] = c
    for f in sorted(glob.glob(os.path.join(RUNS, 'v110', 'review', '*', 'refute-*.json'))):
        for c in json.load(open(f)):
            verdicts[c['id']] = c.get('verdict')
    return claims, verdicts


def expand_ids(sample, ids):
    """'A02' -> '<sample>-A02'; '<sample>-N01..N03 (note)' -> N01, N02, N03."""
    out, bad = [], []
    for s in ids or []:
        m = re.match(r'^\s*(?:(.+?)-)?([A-Z])(\d+)(?:\.\.([A-Z]?)(\d+))?', s)
        if not m:
            bad.append(s); continue
        pre = m.group(1) or sample
        a = int(m.group(3)); b = int(m.group(5)) if m.group(5) else a
        w = len(m.group(3))
        for k in range(a, b + 1):
            out.append('%s-%s%0*d' % (pre, m.group(2), w, k))
    return out, bad


def claim_pages(c):
    if c.get('page') is not None:
        return [c['page']]
    return list(c.get('pages') or [])


def scan_label(manifest, page):
    nums = manifest.get('sourceScanNumbers') or []
    i = page['sourcePageIndex']
    scan = nums[i] if i < len(nums) else i + 1
    return 's%d%s' % (scan, {'leftVerso': 'L', 'rightRecto': 'R'}.get(page.get('splitSide'), ''))


def claim_box_cleaned(c, geo, cl_shape):
    """The claim's out_box (fractions of the v110 output page) in cleaned px: padded by 2 % of the page and
    extended to the frame edge where it touches a page edge (within 3 %)."""
    l, t, r, b = c['out_box']
    W, H = geo.W, geo.H
    X0, Y0, X1, Y1 = (l - 0.02) * W, (t - 0.02) * H, (r + 0.02) * W, (b + 0.02) * H
    fx0, fy0 = geo.o2f(X0, Y0)
    fx1, fy1 = geo.o2f(X1, Y1)
    Hc, Wc = cl_shape
    if l <= 0.03:
        fx0 = 0
    if t <= 0.03:
        fy0 = 0
    if r >= 0.97:
        fx1 = Wc
    if b >= 0.97:
        fy1 = Hc
    return [fx0, fy0, fx1, fy1]


# ================================================================================================ build-targets

def build_sample(job):
    sample, run, items, want_controls, refuted, tmp = job
    t0 = time.time()
    bdir = os.path.join(RUNS, run, sample)
    V = Variant(os.path.join(bdir, 'default'), os.path.join(bdir, 'cache'), tmp)
    notes = []
    cache = {}

    def analyse(n):
        if n in cache:
            return cache[n]
        page = V.pages.get(n)
        res = dict(page=page)
        if page is None:
            res['why'] = 'page absent'
        else:
            cl = V.cleaned(page)
            if cl is None:
                res['why'] = 'no cleaned page'
            else:
                out = V.out(n)
                geo = V.geo(page, out.shape)
                sn = V.scale_note(page, out.shape)
                if sn:
                    notes.append('p%d: %s' % (n, sn))
                if not geo.has_box:
                    res['why'] = 'no content box'
                else:
                    pi = PageInk(cl, out, geo, page)
                    mc = pi.mapping_check()
                    res.update(pi=pi, geo=geo, mapping=mc)
                    if mc is None or mc < MAPPING_MIN:
                        res['why'] = 'mapping'
        cache[n] = res
        return res

    checks = {}
    for (idx, cause, n, claims, supp, mark) in items:
        rec = dict(page=n, scan=None, side=None)
        if mark is not None:
            # print named by hand: it is not on the cleaned page of this run
            page = V.pages[n]
            rec.update(scan=page['sourcePageIndex'], side=page.get('splitSide'))
            if claims:
                rec['claims'] = [c['id'] for c in claims]
            rec.update(method='mark', selection='mark', frame=mark['frame'], targets=mark['marks'])
            if mark.get('ref', run) != run:
                rec['ref'] = mark['ref']
            if mark.get('context'):
                rec['context'] = mark['context']
            checks[(idx, n)] = rec; continue
        if n is None or cause == 'C6':
            rec.update(method='manual', why='pruned')
            checks[(idx, n)] = rec; continue
        a = analyse(n)
        page = a['page']
        if page is not None:
            rec.update(scan=page['sourcePageIndex'], side=page.get('splitSide'))
        if a.get('why'):
            rec.update(method='manual', why=a['why'])
            if a.get('mapping') is not None:
                rec['mapping'] = round(a['mapping'], 4)
            checks[(idx, n)] = rec; continue
        pi, geo = a['pi'], a['geo']
        lost = pi.lost(MIN_TARGET_PX)
        if supp is not None:
            # a supplementary box replaces the claim boxes of this page
            if claims:
                rec['claims'] = [c['id'] for c in claims]
            rec['boxes'] = supp['boxes']
            if not supp['boxes']:
                rec.update(method='manual', why=supp.get('why') or 'no box')
                checks[(idx, n)] = rec; continue
            if supp.get('frame') and list(supp['frame']) != [int(pi.cl.shape[1]), int(pi.cl.shape[0])]:
                rec.update(method='manual', why='frame of the box differs')
                checks[(idx, n)] = rec; continue
            ids = [int(i) for i in pi.wholly_inside(lost, supp['boxes'])]
            ids.sort(key=lambda i: (pi.box[i][1], pi.box[i][0]))
            selection = 'box' if len(ids) <= MAX_CLAIM_TARGETS else 'region'
            if selection == 'region' and (cause not in REGION_CAUSES or len(ids) > MAX_REGION_TARGETS):
                rec.update(method='manual', why='box too wide (%d targets)' % len(ids), selection=selection)
                checks[(idx, n)] = rec; continue
        elif claims:
            sel = set()
            for c in claims:
                r = claim_box_cleaned(c, geo, pi.cl.shape)
                sel |= set(int(i) for i in pi.inside(lost, r))
            ids = sorted(sel, key=lambda i: (pi.box[i][1], pi.box[i][0]))
            selection = 'claim'
            rec['claims'] = [c['id'] for c in claims]
        elif cause == 'B1':
            ids = [int(i) for i in pi.inside(lost, pi.content)]
            ids = [i for i in ids if not any(j[0] <= pi.cx[i] <= j[2] and j[1] <= pi.cy[i] <= j[3] for j in pi.junk)]
            ids.sort(key=lambda i: (pi.box[i][1], pi.box[i][0]))
            selection = 'page'
        else:
            rec.update(method='manual', why='no claim box')
            checks[(idx, n)] = rec; continue
        if not ids:
            rec.update(method='manual', why='no lost component', selection=selection)
            checks[(idx, n)] = rec; continue
        if selection == 'claim' and len(ids) > MAX_CLAIM_TARGETS and cause != 'B1':
            # the box is a whole region with junk in it, not a usable check (B1 claims are exempt: a claim of
            # small marks may list many, e.g. the dot leaders of belmans.1979 p1, 133 dots)
            rec.update(method='manual', why='claim box too wide (%d targets)' % len(ids), selection=selection)
            checks[(idx, n)] = rec; continue
        rec.update(method='ink', selection=selection, frame=[int(pi.cl.shape[1]), int(pi.cl.shape[0])],
                   mapping=round(a['mapping'], 4), targets=[pi.target(i) for i in ids])
        checks[(idx, n)] = rec

    controls = []
    # refuted claims: kept ink in the claim box must stay
    for c in refuted:
        for n in claim_pages(c):
            a = analyse(n)
            if a.get('why'):
                continue
            pi, geo = a['pi'], a['geo']
            r = claim_box_cleaned(c, geo, pi.cl.shape)
            ids = pi.ids()
            ids = pi.inside(ids[(pi.frac[1:] >= 0.95) & (pi.px[1:] >= 12)], r)
            if len(ids):
                ids = sorted(ids, key=lambda i: (pi.box[i][1], pi.box[i][0]))[:20]
                controls.append(dict(id='refuted:%s:p%d' % (c['id'], n), kind='refuted claim', sample=sample, checks=[
                    dict(page=n, scan=a['page']['sourcePageIndex'], side=a['page'].get('splitSide'), method='ink',
                         selection='control', frame=[int(pi.cl.shape[1]), int(pi.cl.shape[0])],
                         mapping=round(a['mapping'], 4), targets=[pi.target(int(i)) for i in ids])]))
    if want_controls:
        cand = {}
        for n in sorted(V.pages):
            a = analyse(n)
            if a.get('why'):
                notes.append('control p%d skipped: %s' % (n, a['why']))
                continue
            pi = a['pi']
            ids = pi.ids()
            lg = pi.longer(ids)
            ok = (pi.frac[1:] >= 0.95) & (lg < 36) & (pi.px[1:] >= 12)
            ids = ids[ok]
            if pi.content is not None:
                ids = pi.inside(ids, pi.content)
            cand[n] = sorted((int(i) for i in ids), key=lambda i: (pi.box[i][1], pi.box[i][0]))
        pages = [n for n in sorted(cand) if cand[n]]
        picks = defaultdict(list)
        if pages:
            k, want = 0, 20
            per = {n: 0 for n in pages}
            while sum(per.values()) < want and any(per[n] < len(cand[n]) for n in pages):
                n = pages[k % len(pages)]
                if per[n] < len(cand[n]):
                    per[n] += 1
                k += 1
            for n in pages:
                L = cand[n]
                m = per[n]
                for j in range(m):
                    picks[n].append(L[int((j + 0.5) * len(L) / m)])
        chk = []
        for n in sorted(picks):
            a = analyse(n); pi = a['pi']
            chk.append(dict(page=n, scan=a['page']['sourcePageIndex'], side=a['page'].get('splitSide'), method='ink',
                            selection='control', frame=[int(pi.cl.shape[1]), int(pi.cl.shape[0])],
                            mapping=round(a['mapping'], 4), targets=[pi.target(i) for i in picks[n]]))
        controls.append(dict(id='specks:%s' % sample, kind='kept specks', sample=sample, checks=chk))
    mapping = {n: (round(a['mapping'], 4) if a.get('mapping') is not None else None, a.get('why')) for n, a in cache.items()}
    return dict(sample=sample, checks={'%d:%s' % k: v for k, v in checks.items()}, controls=controls, notes=notes,
                mapping=mapping, seconds=round(time.time() - t0, 1))


def cmd_build(a):
    t0 = time.time()
    run = a.run
    cl = json.load(open(os.path.join(RUNS, run, 'confirmed-losses.json')))
    tri = json.load(open(os.path.join(RUNS, run, 'report', 'triage.json')))['losses']
    claims, verdicts = load_claims()
    problems = []
    entries = []
    per_sample = defaultdict(list)
    supp = {}
    for bp in [b for b in (a.boxes or []) if os.path.exists(b)]:
        B = json.load(open(bp))
        if B.get('run', run) != run:
            sys.exit('%s holds boxes of run %s, not %s' % (bp, B.get('run'), run))
        for r in B['records']:
            k = (r['entry'], r['page'])
            if k in supp:
                problems.append('boxes: entry %d page %d given twice' % k)
            supp[k] = r
    marks, notes_of = {}, {}
    for mp in [m for m in (a.marks or []) if os.path.exists(m)]:
        M = json.load(open(mp))
        if M.get('run', run) != run:
            sys.exit('%s holds marks for the list of run %s, not %s' % (mp, M.get('run'), run))
        marks.update({(r['entry'], r['page']): r for r in M['records']})
        notes_of.update({int(k): v for k, v in (M.get('entries') or {}).items()})
    used, marked = set(), set()
    for i, e in enumerate(cl['losses']):
        t = tri[i]
        if t['sample'] != e['sample'] or t['pages'] != e['pages'] or t.get('index', i) != i:
            problems.append('triage entry %d does not match confirmed-losses' % i)
        ids, bad = expand_ids(e['sample'], e.get('ids'))
        if bad:
            problems.append('entry %d: ids not understood: %s' % (i, bad))
        cs = []
        for cid in ids:
            c = claims.get(cid)
            if c is None:
                problems.append('entry %d: claim %s not found' % (i, cid)); continue
            if not set(claim_pages(c)) & set(e['pages']):
                problems.append('entry %d: claim %s is on pages %s, not %s' % (i, cid, claim_pages(c), e['pages']))
            cs.append(c)
        entries.append(dict(index=i, cause=t['cause'], sample=e['sample'], pages=e['pages'], lost=e['lost'], flag=e['flag'],
                            kind=e['kind'], ids=ids, _claims=cs))
        for n in e['pages']:
            sp = supp.get((i, n))
            if sp is not None:
                used.add((i, n))
                if sp['sample'] != e['sample']:
                    problems.append('boxes: entry %d is %s, not %s' % (i, e['sample'], sp['sample']))
            mk = marks.get((i, n))
            if mk is not None:
                marked.add((i, n))
                if mk['sample'] != e['sample']:
                    problems.append('marks: entry %d is %s, not %s' % (i, e['sample'], mk['sample']))
            per_sample[e['sample']].append((i, t['cause'], n, [c for c in cs if n in claim_pages(c)], sp, mk))
        if i in notes_of:
            entries[-1]['reanchored'] = notes_of[i]
    for k in sorted(set(marks) - marked):
        problems.append('marks: entry %d page %d matches no page of the list' % k)
    for k in sorted(set(supp) - used):
        problems.append('boxes: entry %d page %d matches no page of the list' % k)
    # claim/page consistency: the claim's scan label against the manifest page
    refuted = defaultdict(list)
    for cid, v in verdicts.items():
        if v == 'refuted' and cid in claims:
            refuted[cid.rsplit('-', 1)[0]].append(claims[cid])
    samples = sorted(set(per_sample) | set(CONTROL_SAMPLES) | set(refuted))
    if a.samples:
        samples = [s for s in samples if s in set(a.samples.split(','))]
    tmp = tempfile.mkdtemp(prefix='check-losses-')
    try:
        jobs = [(s, run, per_sample.get(s, []), s in CONTROL_SAMPLES, refuted.get(s, []), tmp) for s in samples
                if os.path.exists(os.path.join(RUNS, run, s, 'default', 'manifest.json'))]
        jobs.sort(key=lambda j: -len(json.load(open(os.path.join(RUNS, run, j[0], 'default', 'manifest.json')))['pages']))
        with ProcessPoolExecutor(max_workers=JOBS) as ex:
            res = {r['sample']: r for r in ex.map(build_sample, jobs)}
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    for s in samples:
        if s not in res:
            problems.append('sample %s: no run directory' % s)
    # claim scan labels
    for e in entries:
        r = res.get(e['sample'])
        if not r:
            continue
        man = json.load(open(os.path.join(RUNS, run, e['sample'], 'default', 'manifest.json')))
        pages = {p['outputPageIndex'] + 1: p for p in man['pages']}
        for c in e['_claims']:
            if c.get('scan') and c.get('page') in pages and scan_label(man, pages[c['page']]) != c['scan']:
                problems.append('entry %d: claim %s says %s, page %d is %s' % (e['index'], c['id'], c['scan'], c['page'],
                                                                              scan_label(man, pages[c['page']])))
    # targets that are not print (gutter shadow, paper rim, desk), dropped by exact box
    excl = defaultdict(list)
    if a.exclude and os.path.exists(a.exclude):
        X = json.load(open(a.exclude))
        if X.get('run', run) != run:
            sys.exit('%s holds exclusions of run %s, not %s' % (a.exclude, X.get('run'), run))
        for x in X['records']:
            excl[(x['entry'], x['page'])].append(x)
    hit = set()
    out_entries = []
    for e in entries:
        r = res.get(e['sample'], {'checks': {}})
        checks = []
        for n in e['pages']:
            rec = r['checks'].get('%d:%s' % (e['index'], n))
            if rec is None:
                rec = dict(page=n, scan=None, side=None, method='manual', why='no run directory')
            xs = excl.get((e['index'], n))
            if xs and rec.get('method') == 'ink':
                drop = {tuple(x['box'][:4]): j for j, x in enumerate(xs) if x['sample'] == e['sample']}
                keep = []
                for t in rec['targets']:
                    j = drop.get(tuple(t[:4]))
                    if j is None:
                        keep.append(t)
                    else:
                        hit.add((e['index'], n, j))
                if len(keep) < len(rec['targets']):
                    rec = dict(rec, targets=keep, excluded=len(rec['targets']) - len(keep))
                    if not keep:
                        rec = {k: v for k, v in rec.items() if k not in ('targets', 'frame', 'mapping')}
                        rec.update(method='manual', why='all targets excluded')
            checks.append(rec)
        ee = {k: v for k, v in e.items() if not k.startswith('_')}
        ee['checks'] = checks
        out_entries.append(ee)
    for (i, n), xs in sorted(excl.items()):
        if a.samples and xs[0]['sample'] not in set(a.samples.split(',')):
            continue
        for j, x in enumerate(xs):
            if (i, n, j) not in hit:
                problems.append('exclusions: entry %d page %d box %s matches no target' % (i, n, x['box'][:4]))
    controls = [c for s in samples if s in res for c in res[s]['controls']]
    notes = {s: res[s]['notes'] for s in samples if s in res and res[s]['notes']}
    doc = dict(version=1, run=run, variant='default', generated=time.strftime('%Y-%m-%d'),
               note='Targets are boxes [x0, y0, x1, y1, inkPx] in px of the cleaned page (pipeline cache bitmap, '
                    'processing resolution) of lost components (under 30 % black on the output). Written by '
                    'scripts/corpus/check-losses.py build-targets.',
               entries=out_entries, controls=controls)
    write_compact(doc, a.o)
    # report
    mp = [(s, n, v) for s in sorted(res) for n, v in sorted(res[s]['mapping'].items()) if v[1] == 'mapping']
    by = defaultdict(Counter)
    whys = Counter()
    for e in out_entries:
        for c in e['checks']:
            by[e['cause']][c['method']] += 1
            if c['method'] == 'manual':
                whys[(e['cause'], c['why'])] += 1
    print('checks by cause (ink / manual):')
    for k in sorted(by):
        print('  %-3s %3d ink %3d manual%s' % (k, by[k]['ink'], by[k]['manual'], ' %3d mark' % by[k]['mark'] if by[k]['mark'] else ''))
    print('manual checks by cause and reason:')
    for (k, w), n in sorted(whys.items()):
        print('  %-3s %-20s %d' % (k, w, n))
    print('pages that do not map (retained ink under %.0f %% black):' % (100 * MAPPING_MIN))
    for s, n, v in mp:
        print('  %s p%d: %s' % (s, n, v[0]))
    if supp:
        print('supplementary boxes: %d records from %s' % (len(supp), ', '.join(os.path.basename(b) for b in a.boxes)))
    sel = Counter(c.get('selection') for e in out_entries for c in e['checks'] if c['method'] == 'ink')
    nt = sum(len(c['targets']) for e in out_entries for c in e['checks'] if c['method'] == 'ink')
    print('ink checks by selection: %s; %d targets' % (dict(sel), nt))
    if excl:
        print('excluded targets: %d of %d records from %s' % (len(hit), sum(len(v) for v in excl.values()), a.exclude))
    print('controls: %d (%d targets)' % (len(controls), sum(len(c['targets']) for x in controls for c in x['checks'])))
    for p in problems:
        print('note: ' + p)
    for s, ns in notes.items():
        for x in ns:
            print('note: %s %s' % (s, x))
    print('wrote %s in %.0f s' % (a.o, time.time() - t0))


def write_compact(doc, path):
    """JSON with one line per check record."""
    lines = ['{']
    head = [k for k in doc if k not in ('entries', 'controls')]
    for k in head:
        lines.append(' %s: %s,' % (json.dumps(k), json.dumps(doc[k], ensure_ascii=False)))

    def block(name, items, last):
        lines.append(' %s: [' % json.dumps(name))
        for i, e in enumerate(items):
            fields = [(k, v) for k, v in e.items() if k != 'checks']
            lines.append('  {' + ', '.join('%s: %s' % (json.dumps(k), json.dumps(v, ensure_ascii=False)) for k, v in fields)
                         + ', "checks": [')
            for j, c in enumerate(e['checks']):
                lines.append('   ' + json.dumps(c, ensure_ascii=False, separators=(', ', ': ')) + (',' if j < len(e['checks']) - 1 else ''))
            lines.append('  ]}' + (',' if i < len(items) - 1 else ''))
        lines.append(' ]' + ('' if last else ','))
    block('entries', doc['entries'], False)
    block('controls', doc['controls'], True)
    lines.append('}')
    guard(path)
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, 'w') as f:
        f.write('\n'.join(lines) + '\n')
    json.load(open(path))


# ================================================================================================ check

def check_sample(job):
    sample, vdir, cache, items, tmp, ref_dirs = job
    t0 = time.time()
    if not os.path.exists(os.path.join(vdir, 'manifest.json')):
        return dict(sample=sample, missing=True)
    V = Variant(vdir, cache, tmp)
    R = Reference(*ref_dirs, tmp) if ref_dirs else None
    memo, others = {}, {}

    def reference(rec):
        """The run the targets of a record were built on: the run of the list, or the record's own (`ref`)."""
        if R is None or not rec.get('ref'):
            return R
        if rec['ref'] not in others:
            others[rec['ref']] = Reference(os.path.join(RUNS, rec['ref'], sample, 'default'),
                                           os.path.join(RUNS, rec['ref'], sample, 'cache'), tmp)
        return others[rec['ref']]

    def page_state(scan, side):
        key = (scan, side)
        if key in memo:
            return memo[key]
        page = V.by_scan.get(key)
        st = dict(page=page)
        if page is not None:
            n = page['outputPageIndex'] + 1
            cl = V.cleaned(page)
            if cl is not None:
                out = V.out(n)
                st.update(n=n, cl=cl, out=out, od=ndimage.binary_dilation(out, STRUCT8), geo=V.geo(page, out.shape))
            st['n'] = n
        memo[key] = st
        return st

    results = {}
    for key, rec in items:
        if rec['method'] not in ('ink', 'mark'):
            results[key] = dict(status='manual', why=rec.get('why'))
            continue
        st = page_state(rec['scan'], rec['side'])
        if st['page'] is None:
            results[key] = dict(status='fail', why='page absent'); continue
        if 'cl' not in st:
            results[key] = dict(status='stale', why='no cleaned page', run_page=st.get('n')); continue
        mark, base = rec['method'] == 'mark', reference(rec)
        k = page_scale(base, V, rec, st['cl'])
        if k is None:
            results[key] = dict(status='stale', why='frame size changed', run_page=st['n']); continue
        scaled = k != 1.0
        targets = [scale_target(t, k) for t in rec['targets']] if scaled else rec['targets']
        ref = None
        if base is not None and (mark or any(target_mask(t, st['cl'], SCALED_EDGE_TOL if scaled else EDGE_TOL) is None
                                             for t in targets)):
            ref = base.cleaned(rec['scan'], rec['side'], rec['frame'])
            if scaled and ref is not None:
                ref = scale_bitmap(ref, k, st['cl'].shape)
        placed = [place_mark(t, ref, st['cl'], st['out'], st['geo'], rec.get('context', MARK_CONTEXT)) if mark else
                  place_target(t, st['cl'], st['od'], st['geo'], ref, scaled) for t in targets]
        tst = [p[0] for p in placed]
        n_st = sum(1 for s in tst if s[0] == 'stale')
        n_rec = sum(1 for s in tst if s[0] == 'recovered')
        n_ev = len(tst) - n_st
        ink_ev = sum(s[1] for s in tst if s[0] != 'stale')
        ink_rec = sum(s[1] for s in tst if s[0] == 'recovered')
        r = dict(run_page=st['n'], targets=len(tst), recovered=n_rec, stale=n_st,
                 lost=[i for i, s in enumerate(tst) if s[0] == 'lost'][:50],
                 fractions=[round(s[2], 2) for s in tst][:200])
        if scaled:
            r['scaled'] = round(k, 4)
        if mark:
            r['names_lost'] = [t[5] for t, s in zip(targets, tst) if s[0] == 'lost' and len(t) > 5]
        moves = [[i] + list(p[1]) for i, p in enumerate(placed) if p[1] is not None]
        if moves:
            # targets found moved on the run's cleaned page: [target index, dx, dy, shear] (cleaned px)
            r.update(relocated=len(moves), moves=moves[:200])
        refused = Counter(p[2] for p in placed if p[2] is not None)
        if refused:
            r['not_relocated'] = dict(refused)
        if n_st > 0.5 * len(tst) or n_ev == 0:
            r['status'] = 'stale'
        else:
            r['status'] = 'pass' if check_passes(rec.get('selection'), n_rec, n_ev, ink_rec, ink_ev) else 'fail'
            if rec.get('selection') == 'region':
                r['ink'] = [int(ink_rec), int(ink_ev)]
        results[key] = r
    return dict(sample=sample, results=results, seconds=round(time.time() - t0, 1))


def entry_status(sts):
    ink = [s for s in sts if s != 'manual']
    if not ink:
        return 'manual'
    if 'fail' in ink:
        return 'fail'
    if 'stale' in ink:
        return 'stale'
    return 'pass'


def cmd_check(a):
    t0 = time.time()
    T = json.load(open(a.targets))
    entries, controls = T['entries'], T['controls']
    if a.only_cause:
        causes = set(a.only_cause.split(','))
        entries = [e for e in entries if e['cause'] in causes]
    if a.dir:
        if not (a.sample and a.cache):
            sys.exit('--dir needs --sample and --cache')
        samples = {a.sample: (os.path.abspath(a.dir), os.path.abspath(a.cache))}
        label = a.run or os.path.basename(os.path.abspath(a.dir))
    else:
        if not a.run:
            sys.exit('check needs a run id (or --dir)')
        label = a.run
        names = sorted({e['sample'] for e in entries} | {c['sample'] for c in controls})
        samples = {}
        for s in names:
            bdir = os.path.join(RUNS, a.run, s)
            samples[s] = (os.path.join(bdir, a.variant), os.path.join(bdir, 'cache'))
    if a.samples:
        want = set(a.samples.split(','))
        samples = {k: v for k, v in samples.items() if k in want}
    skipped = [s for s, (vd, _) in samples.items() if not os.path.exists(os.path.join(vd, 'manifest.json'))]
    samples = {k: v for k, v in samples.items() if k not in skipped}
    items = defaultdict(list)
    for e in entries:
        for j, c in enumerate(e['checks']):
            if e['sample'] in samples:
                items[e['sample']].append((('e', e['index'], j), c))
    for c in controls:
        for j, ch in enumerate(c['checks']):
            if c['sample'] in samples:
                items[c['sample']].append((('c', c['id'], j), ch))
    # the run the targets were built from: its cleaned pages locate targets that moved on the run's cleaned page
    ref_run = T.get('run')
    refs = {s: (os.path.join(RUNS, ref_run, s, 'default'), os.path.join(RUNS, ref_run, s, 'cache')) if ref_run else None
            for s in samples}
    tmp = tempfile.mkdtemp(prefix='check-losses-')
    try:
        jobs = [(s, samples[s][0], samples[s][1], items[s], tmp, refs[s]) for s in samples if items.get(s)]
        jobs.sort(key=lambda j: -sum(1 for _, c in j[3] if c['method'] != 'manual'))
        with ProcessPoolExecutor(max_workers=JOBS) as ex:
            res = {}
            for r in ex.map(check_sample, jobs):
                res.update(r['results'])
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    out_entries, out_controls = [], []
    for e in entries:
        if e['sample'] not in samples:
            continue
        rs = []
        for j, c in enumerate(e['checks']):
            r = dict(res.get(('e', e['index'], j), dict(status='manual', why=c.get('why'))))
            r.update(page=c['page'], method=c['method'], selection=c.get('selection'))
            rs.append(r)
        out_entries.append(dict(index=e['index'], cause=e['cause'], sample=e['sample'], pages=e['pages'], lost=e['lost'],
                                status=entry_status([r['status'] for r in rs]), checks=rs))
    for c in controls:
        if c['sample'] not in samples:
            continue
        rs = []
        for j, ch in enumerate(c['checks']):
            r = dict(res.get(('c', c['id'], j), dict(status='manual')))
            r.update(page=ch['page'])
            rs.append(r)
        out_controls.append(dict(id=c['id'], sample=c['sample'], kind=c['kind'], status=entry_status([r['status'] for r in rs]),
                                 checks=rs))
    result = dict(run=label, variant=a.variant, dir=a.dir, targets=os.path.abspath(a.targets), skipped=skipped,
                  seconds=round(time.time() - t0, 1), entries=out_entries, controls=out_controls)
    # table
    if skipped:
        print('skipped (no run directory): %s' % ', '.join(skipped))
    factors = defaultdict(list)
    for e in out_entries + out_controls:
        for c in e['checks']:
            if c.get('scaled'):
                factors[e['sample']].append(c['scaled'])
    for smp, ks in sorted(factors.items()):
        print('%s: scaled by %.3f (the run draws the sample larger or smaller than %s, on which the targets were built; '
              '%d checks)' % (smp, float(np.median(ks)), ref_run, len(ks)))
    E = defaultdict(Counter); P = defaultdict(Counter)
    for e in out_entries:
        E[e['cause']][e['status']] += 1
        for c in e['checks']:
            P[e['cause']][c['status']] += 1
    print('%-6s %25s   %25s' % ('cause', 'entries pass/fail/man/stale', 'pages pass/fail/man/stale'))
    tE, tP = Counter(), Counter()
    for k in sorted(E):
        tE.update(E[k]); tP.update(P[k])
        print('%-6s %25s   %25s' % (k, '%d / %d / %d / %d' % tuple(E[k][s] for s in ('pass', 'fail', 'manual', 'stale')),
                                     '%d / %d / %d / %d' % tuple(P[k][s] for s in ('pass', 'fail', 'manual', 'stale'))))
    print('%-6s %25s   %25s' % ('all', '%d / %d / %d / %d' % tuple(tE[s] for s in ('pass', 'fail', 'manual', 'stale')),
                                 '%d / %d / %d / %d' % tuple(tP[s] for s in ('pass', 'fail', 'manual', 'stale'))))
    fails = [e for e in out_entries if e['status'] == 'fail']
    print('failing entries (%d):' % len(fails))
    for e in fails:
        fp = [c['page'] for c in e['checks'] if c['status'] == 'fail']
        print('  %3d %-3s %-18s pages %s: %s' % (e['index'], e['cause'], e['sample'], fp, e['lost'][:70]))
        for c in e['checks']:
            if c.get('names_lost'):
                print('        p%d lacks: %s' % (c['page'], '; '.join(c['names_lost'])))
    cf = [c for c in out_controls if c['status'] not in ('pass',)]
    print('controls: %d, not passing: %d' % (len(out_controls), len(cf)))
    for c in cf:
        print('  %s %s: %s' % (c['id'], c['status'], [(x['page'], x['status'], x.get('recovered'), x.get('targets')) for x in c['checks'] if x['status'] != 'pass']))
    mv = [(e['sample'], c['page'], c) for e in out_entries for c in e['checks'] if c.get('relocated')]
    mv += [(x['sample'], c['page'], c) for x in out_controls for c in x['checks'] if c.get('relocated')]
    nr = Counter()
    for e in out_entries + out_controls:
        for c in e['checks']:
            nr.update(c.get('not_relocated', {}))
    if mv or nr:
        dist = [math.hypot(m[1], m[2]) for _, _, c in mv for m in c['moves']]
        print('relocated targets (moved on the cleaned page, found by shape): %d on %d checks, move median %.0f px, '
              'max %.0f px; not relocated: %s' % (sum(c['relocated'] for _, _, c in mv), len(mv),
                                                   float(np.median(dist)) if dist else 0, max(dist) if dist else 0,
                                                   dict(nr) or 0))
        for smp, pg, c in mv:
            d = [math.hypot(m[1], m[2]) for m in c['moves']]
            print('  %s p%d: %d of %d targets, %.0f..%.0f px, %s' % (smp, pg, c['relocated'], c['targets'], min(d), max(d),
                                                                   c['status']))
    worse = []
    if a.baseline:
        B = json.load(open(a.baseline))
        rank = {'pass': 2, 'stale': 1, 'manual': 1, 'fail': 0}
        be = {e['index']: e['status'] for e in B.get('entries', [])}
        bc = {c['id']: c['status'] for c in B.get('controls', [])}
        for e in out_entries:
            o = be.get(e['index'])
            if o is not None and rank[e['status']] < rank[o]:
                worse.append('entry %d (%s %s): %s -> %s' % (e['index'], e['cause'], e['sample'], o, e['status']))
        for c in out_controls:
            o = bc.get(c['id'])
            if o is not None and rank[c['status']] < rank[o]:
                worse.append('control %s: %s -> %s' % (c['id'], o, c['status']))
        print('worse than the baseline (%d):' % len(worse))
        for w in worse:
            print('  ' + w)
        result['worse'] = worse
    out = a.o or (os.path.join(RUNS, 'fix', 'adhoc', label, 'check-losses.json') if a.dir
                  else os.path.join(result_dir(a.run), 'check-losses.json'))
    dump(result, out)
    print('wrote %s in %.0f s' % (out, time.time() - t0))
    return 1 if (cf and any(c['status'] == 'fail' for c in cf)) or worse else 0


# ================================================================================================ page-ink

def near_retained(pi_box, retained):
    """near: inside a retained cluster box, or vertically overlapping one and within 120 px of it horizontally."""
    x0, y0, x1, y1 = pi_box
    for r in retained:
        if y0 < r[3] and r[1] < y1 and x0 < r[2] + 120 and r[0] - 120 < x1:
            return True
    return False


def ink_sample(job):
    sample, run, other, tmp = job
    t0 = time.time()
    bdir = os.path.join(RUNS, run, sample)
    V = Variant(os.path.join(bdir, 'default'), os.path.join(bdir, 'cache'), tmp)
    O = None
    if other:
        od_ = os.path.join(RUNS, other, sample)
        if os.path.exists(os.path.join(od_, 'default', 'manifest.json')):
            O = Variant(os.path.join(od_, 'default'), os.path.join(od_, 'cache'), tmp)
    pages = []
    for n in sorted(V.pages):
        page = V.pages[n]
        rec = dict(page=n, scan=page['sourcePageIndex'], side=page.get('splitSide'))
        cl = V.cleaned(page)
        if cl is None:
            rec['why'] = 'no cleaned page'; pages.append(rec); continue
        out = V.out(n)
        geo = V.geo(page, out.shape)
        if not geo.has_box:
            rec['why'] = 'no content box'; pages.append(rec); continue
        pi = PageInk(cl, out, geo, page)
        c = pi.content
        H, W = cl.shape
        x0, y0, x1, y1 = int(max(0, math.floor(c[0]))), int(max(0, math.floor(c[1]))), int(min(W, math.ceil(c[2]))), int(min(H, math.ceil(c[3])))
        inb = (pi.xs >= x0) & (pi.xs < x1) & (pi.ys >= y0) & (pi.ys < y1)
        ink = int(inb.sum())
        rec['ink'] = ink
        rec['kept'] = round(float(pi.blk[inb].mean()), 5) if ink else None
        mc = pi.mapping_check()
        rec['mapping'] = round(mc, 4) if mc is not None else None
        lost = pi.lost()
        li = pi.inside(lost, c)
        rec['lost_in'] = [int(len(li)), int(pi.px[li].sum())]
        lo = np.setdiff1d(lost, li)
        lo = lo[pi.longer(lo) >= 12]
        rec['lost_out'] = [int(len(lo)), int(pi.px[lo].sum())]
        if O is not None:
            op = O.by_scan.get((page['sourcePageIndex'], page.get('splitSide')))
            if op is None:
                rec['against'] = 'page absent'
            else:
                oout = O.out(op['outputPageIndex'] + 1)
                ogeo = O.geo(op, oout.shape)
                ocl = O.cleaned(op)
                k = 1.0
                if ocl is not None and ocl.shape != cl.shape:
                    k = runscale.factor(O.manifest, V.manifest, page['sourcePageIndex'])
                    if k is not None and (k == 1.0 or not runscale.fits(ocl.shape[::-1], cl.shape[::-1], k)):
                        k = None
                if k is None:
                    rec['against'] = 'cleaned page differs in size'
                else:
                    if k != 1.0:
                        rec['scaled'] = round(k, 4)
                    elif ocl is not None and not np.array_equal(ocl, cl):
                        rec['cleaned_differs'] = int((ocl ^ cl).sum())
                    X, Y = ogeo.f2o(pi.xs, pi.ys) if k == 1.0 else ogeo.f2o((pi.xs + 0.5) / k, (pi.ys + 0.5) / k)
                    oblk, _ = black_at(ndimage.binary_dilation(oout, STRUCT8), X, Y)
                    lbl = pi.lab[pi.ys, pi.xs]
                    ofrac = np.bincount(lbl, weights=oblk, minlength=pi.n + 1) / np.maximum(1, pi.px)
                    ids = pi.ids()
                    new = ids[(pi.frac[1:] >= LOST) & (ofrac[1:] < LOST)]
                    near = [int(i) for i in new if near_retained(pi.box[i], pi.retained)]
                    nset = set(near)
                    iso = [int(i) for i in new if int(i) not in nset]
                    rec['other_page'] = op['outputPageIndex'] + 1
                    rec['new_near'] = [len(near), int(pi.px[near].sum()) if near else 0]
                    rec['new_isolated'] = [len(iso), int(pi.px[iso].sum()) if iso else 0]
                    rec['new'] = [pi.target(i) + ['near' if i in nset else 'isolated']
                                  for i in sorted((int(i) for i in new), key=lambda i: -pi.px[i])]
        pages.append(rec)
    return dict(sample=sample, pages=pages, seconds=round(time.time() - t0, 1))


def cmd_page_ink(a):
    t0 = time.time()
    run = a.run
    base = os.path.join(RUNS, run)
    samples = sorted(s for s in os.listdir(base) if os.path.exists(os.path.join(base, s, 'default', 'manifest.json')))
    if a.samples:
        want = set(a.samples.split(','))
        samples = [s for s in samples if s in want]
    tmp = tempfile.mkdtemp(prefix='check-losses-')
    try:
        jobs = [(s, run, a.against, tmp) for s in samples]
        jobs.sort(key=lambda j: -len(json.load(open(os.path.join(base, j[0], 'default', 'manifest.json')))['pages']))
        with ProcessPoolExecutor(max_workers=JOBS) as ex:
            res = {r['sample']: r for r in ex.map(ink_sample, jobs)}
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    out = dict(run=run, against=a.against, samples={s: res[s]['pages'] for s in samples})
    tot = Counter()
    for s in samples:
        for p in res[s]['pages']:
            if 'ink' in p:
                tot['pages'] += 1; tot['ink'] += p['ink']; tot['black'] += p['ink'] * (p['kept'] or 0)
                tot['lost_in_n'] += p['lost_in'][0]; tot['lost_in_px'] += p['lost_in'][1]
                tot['lost_out_n'] += p['lost_out'][0]; tot['lost_out_px'] += p['lost_out'][1]
            else:
                tot['skipped'] += 1
    print('%d pages (%d skipped): ink in the box %d px, %.4f black on the output; lost in the box %d components (%d px); '
          'lost outside the box (>= 12 px) %d components (%d px)' % (
              tot['pages'], tot['skipped'], tot['ink'], tot['black'] / max(1, tot['ink']), tot['lost_in_n'], tot['lost_in_px'],
              tot['lost_out_n'], tot['lost_out_px']))
    out['totals'] = dict(pages=tot['pages'], skipped=tot['skipped'], ink=tot['ink'], kept=round(tot['black'] / max(1, tot['ink']), 5),
                         lost_in=[tot['lost_in_n'], tot['lost_in_px']], lost_out=[tot['lost_out_n'], tot['lost_out_px']])
    for s in samples:
        ks = [p['scaled'] for p in res[s]['pages'] if p.get('scaled')]
        if ks:
            print('%s: scaled by %.3f against %s (%d pages)' % (s, float(np.median(ks)), a.against, len(ks)))
    if a.against:
        ref_path = os.path.join(result_dir(a.against), 'page-ink.json')
        ref = json.load(open(ref_path)) if os.path.exists(ref_path) else None
        drops, per, top = [], {}, []
        for s in samples:
            rp = {}
            if ref and s in ref['samples']:
                rp = {(p['scan'], p['side']): p for p in ref['samples'][s]}
            nn = ni = 0
            bins = [0] * len(SIZE_BINS)
            for p in res[s]['pages']:
                for c in p.get('new', []):
                    if c[5] == 'isolated':
                        bins[next(k for k, (lo, hi) in enumerate(SIZE_BINS) if hi is None or c[4] < hi)] += 1
                o = rp.get((p['scan'], p['side']))
                if o and o.get('kept') is not None and p.get('kept') is not None and o['kept'] - p['kept'] > 0.002:
                    drops.append(dict(sample=s, page=p['page'], kept=p['kept'], before=o['kept']))
                if 'new_near' in p:
                    nn += p['new_near'][0]; ni += p['new_isolated'][0]
                    top.append((p['new_isolated'][0], s, p['page']))
            per[s] = dict(near=nn, isolated=ni, isolated_by_ink=bins)
        top.sort(key=lambda t: (-t[0], t[1], t[2]))
        if ref is None:
            print('no page-ink.json of %s (%s): kept-fraction drops not computed' % (a.against, ref_path))
        print('pages whose kept fraction dropped by more than 0.002 (%d):' % len(drops))
        for d in drops:
            print('  %s p%d: %.4f -> %.4f' % (d['sample'], d['page'], d['before'], d['kept']))
        print('newly drawn components (drawn here, lost in %s): near / isolated; isolated by ink px <25 / 25-99 / '
              '100-399 / >=400' % a.against)
        for s in samples:
            print('  %-20s %6d %6d   %6d %6d %6d %6d' % ((s, per[s]['near'], per[s]['isolated']) + tuple(per[s]['isolated_by_ink'])))
        print('  %-20s %6d %6d   %6d %6d %6d %6d' % (('all', sum(v['near'] for v in per.values()), sum(v['isolated'] for v in per.values()))
                                                    + tuple(sum(v['isolated_by_ink'][k] for v in per.values()) for k in range(4))))
        print('pages with the most isolated newly drawn components:')
        for k, s, n in top[:20]:
            print('  %s p%d: %d' % (s, n, k))
        out.update(drops=drops, new_components=per, top_isolated=[dict(sample=s, page=n, isolated=k) for k, s, n in top[:20]])
    path = a.o or os.path.join(result_dir(run), 'page-ink.json')
    dump(out, path)
    print('wrote %s in %.0f s' % (path, time.time() - t0))
    return 0


# ================================================================================================ sheet

def cmd_sheet(a):
    T = json.load(open(a.targets))
    e = next((x for x in T['entries'] if x['index'] == a.entry), None)
    if e is None:
        sys.exit('no entry %d' % a.entry)
    if a.dir:
        vdir, cache = a.dir, a.cache
    else:
        bdir = os.path.join(RUNS, a.run, e['sample'])
        vdir, cache = os.path.join(bdir, a.variant), os.path.join(bdir, 'cache')
    tmp = tempfile.mkdtemp(prefix='check-losses-')
    try:
        V = Variant(vdir, cache, tmp)
        R = Reference(os.path.join(RUNS, T['run'], e['sample'], 'default'), os.path.join(RUNS, T['run'], e['sample'], 'cache'),
                      tmp) if T.get('run') else None
        tiles = []
        CW, CH = 300, 120
        for c in e['checks']:
            if c['method'] not in ('ink', 'mark'):
                continue
            page = V.by_scan.get((c['scan'], c['side']))
            if page is None:
                continue
            n = page['outputPageIndex'] + 1
            cl = V.cleaned(page)
            if cl is None:
                continue
            out = V.out(n)
            geo = V.geo(page, out.shape)
            od = ndimage.binary_dilation(out, STRUCT8)
            base = R
            if c.get('ref'):
                base = Reference(os.path.join(RUNS, c['ref'], e['sample'], 'default'), os.path.join(RUNS, c['ref'], e['sample'], 'cache'), tmp)
            ref = base.cleaned(c['scan'], c['side'], c['frame']) if base is not None else None
            f = page_scale(base, V, c, cl)
            scaled = f is not None and f != 1.0
            if scaled and ref is not None:
                ref = scale_bitmap(ref, f, cl.shape)
            for k, t in enumerate(c['targets']):
                if len(tiles) >= 80:
                    break
                if scaled:
                    t = scale_target(t, f)
                st, mv, _ = place_mark(t, ref, cl, out, geo, c.get('context', MARK_CONTEXT)) if c['method'] == 'mark' else place_target(t, cl, od, geo, ref, scaled)
                x0, y0, x1, y1, ink = t[:5]
                if mv is not None:      # the target moved on this run's cleaned page: show it where it was found
                    x0, y0, x1, y1 = x0 + mv[0], y0 + mv[1], x1 + mv[0], y1 + mv[1]
                cx, cy = (x0 + x1) // 2, (y0 + y1) // 2
                w, h = max(CW, x1 - x0 + 40), max(CH, y1 - y0 + 40)
                fx0, fy0 = cx - w // 2, cy - h // 2
                crop = np.full((h, w), 255, np.uint8)
                H, W = cl.shape
                sx0, sy0, sx1, sy1 = max(0, fx0), max(0, fy0), min(W, fx0 + w), min(H, fy0 + h)
                if sx1 > sx0 and sy1 > sy0:
                    crop[sy0 - fy0:sy1 - fy0, sx0 - fx0:sx1 - fx0] = np.where(cl[sy0:sy1, sx0:sx1], 0, 255)
                # output region, resampled to cleaned px
                yy, xx = np.mgrid[fy0:fy0 + h, fx0:fx0 + w]
                X, Y = geo.f2o(xx.ravel(), yy.ravel())
                Ho, Wo = out.shape
                ok = (X >= 0) & (Y >= 0) & (X < Wo) & (Y < Ho)
                o = np.full(X.shape, 200, np.uint8)
                o[ok] = np.where(out[Y[ok], X[ok]], 0, 255)
                ocrop = o.reshape(h, w)
                im = Image.new('RGB', (2 * w + 30, h + 18), 'white')
                im.paste(Image.fromarray(crop).convert('RGB'), (0, 18))
                im.paste(Image.fromarray(ocrop).convert('RGB'), (w + 30, 18))
                d = ImageDraw.Draw(im)
                for off in (0, w + 30):
                    d.rectangle([off + x0 - fx0 - 3, 18 + y0 - fy0 - 3, off + x1 - fx0 + 2, 18 + y1 - fy0 + 2], outline=(220, 0, 0))
                d.text((2, 2), 'p%d #%d  %dx%d px, ink %d  %s %.2f%s' % (c['page'], k, x1 - x0, y1 - y0, ink, st[0], st[2],
                                                                     ('  moved %+d,%+d' % mv[:2] if mv else '')
                                                                     + ('  ' + t[5] if len(t) > 5 else '')), fill=(0, 0, 160))
                d.text((w + 32, 2), 'output (%s p%d)' % (os.path.basename(os.path.dirname(vdir)) if not a.dir else 'dir', n), fill=(0, 0, 160))
                tiles.append(im)
        if not tiles:
            sys.exit('entry %d has no ink targets' % a.entry)
        cols = 2
        tw = max(t.width for t in tiles); th = max(t.height for t in tiles)
        rows = (len(tiles) + cols - 1) // cols
        sheet = Image.new('RGB', (cols * (tw + 16), rows * (th + 10) + 24), (235, 235, 235))
        ImageDraw.Draw(sheet).text((6, 6), 'entry %d %s %s: %s' % (e['index'], e['cause'], e['sample'], e['lost'][:110]), fill=(0, 0, 0))
        for i, t in enumerate(tiles):
            sheet.paste(t, ((i % cols) * (tw + 16) + 8, (i // cols) * (th + 10) + 24))
        guard(a.o)
        os.makedirs(os.path.dirname(os.path.abspath(a.o)), exist_ok=True)
        sheet.save(a.o, optimize=True)
        print('wrote %s (%d targets)' % (a.o, len(tiles)))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return 0


def cmd_sheet_new(a):
    """Contact sheet of the components newly drawn in a run and lost in the other run (page-ink's matching)."""
    tmp = tempfile.mkdtemp(prefix='check-losses-')
    try:
        r = ink_sample((a.sample, a.run, a.against, tmp))
        comps = [(c, p) for p in r['pages'] for c in p.get('new', []) if not a.kind or c[5] == a.kind]
        comps.sort(key=lambda cp: (-cp[0][4], cp[1]['page'], cp[0][1], cp[0][0]))
        total = len(comps)
        comps = comps[:a.max]
        if not comps:
            sys.exit('no newly drawn components%s in %s against %s' % (' (%s)' % a.kind if a.kind else '', a.sample, a.against))
        bdir = os.path.join(RUNS, a.run, a.sample)
        V = Variant(os.path.join(bdir, 'default'), os.path.join(bdir, 'cache'), tmp)
        tiles, loaded = [], {}
        CW, CH = 300, 160
        for c, p in comps:
            n = p['page']
            if n not in loaded:
                loaded.clear()
                page = V.pages[n]
                out = V.out(n)
                loaded[n] = (V.cleaned(page), out, V.geo(page, out.shape))
            cl, out, geo = loaded[n]
            x0, y0, x1, y1, ink, cls = c
            w, h = max(CW, x1 - x0 + 40), max(CH, y1 - y0 + 40)
            fx0, fy0 = (x0 + x1) // 2 - w // 2, (y0 + y1) // 2 - h // 2
            crop = np.full((h, w), 255, np.uint8)
            H, W = cl.shape
            sx0, sy0, sx1, sy1 = max(0, fx0), max(0, fy0), min(W, fx0 + w), min(H, fy0 + h)
            if sx1 > sx0 and sy1 > sy0:
                crop[sy0 - fy0:sy1 - fy0, sx0 - fx0:sx1 - fx0] = np.where(cl[sy0:sy1, sx0:sx1], 0, 255)
            yy, xx = np.mgrid[fy0:fy0 + h, fx0:fx0 + w]
            X, Y = geo.f2o(xx.ravel(), yy.ravel())
            Ho, Wo = out.shape
            ok = (X >= 0) & (Y >= 0) & (X < Wo) & (Y < Ho)
            o = np.full(X.shape, 200, np.uint8)
            o[ok] = np.where(out[Y[ok], X[ok]], 0, 255)
            im = Image.new('RGB', (2 * w + 30, h + 18), 'white')
            im.paste(Image.fromarray(crop).convert('RGB'), (0, 18))
            im.paste(Image.fromarray(o.reshape(h, w)).convert('RGB'), (w + 30, 18))
            d = ImageDraw.Draw(im)
            col = (220, 0, 0) if cls == 'isolated' else (0, 140, 0)
            for off in (0, w + 30):
                d.rectangle([off + x0 - fx0 - 3, 18 + y0 - fy0 - 3, off + x1 - fx0 + 2, 18 + y1 - fy0 + 2], outline=col)
            d.text((2, 2), 'p%d  %dx%d px, ink %d  %s' % (n, x1 - x0, y1 - y0, ink, cls), fill=(0, 0, 160))
            d.text((w + 32, 2), 'output %s p%d' % (a.run, n), fill=(0, 0, 160))
            tiles.append(im)
        cols = 2
        tw = max(t.width for t in tiles); th = max(t.height for t in tiles)
        rows = (len(tiles) + cols - 1) // cols
        sheet = Image.new('RGB', (cols * (tw + 16), rows * (th + 10) + 24), (235, 235, 235))
        ImageDraw.Draw(sheet).text((6, 6), '%s: components drawn in %s and lost in %s%s, largest first (%d of %d)' % (
            a.sample, a.run, a.against, ' (%s)' % a.kind if a.kind else '', len(tiles), total), fill=(0, 0, 0))
        for i, t in enumerate(tiles):
            sheet.paste(t, ((i % cols) * (tw + 16) + 8, (i // cols) * (th + 10) + 24))
        guard(a.o)
        os.makedirs(os.path.dirname(os.path.abspath(a.o)), exist_ok=True)
        sheet.save(a.o, optimize=True)
        print('wrote %s (%d of %d components)' % (a.o, len(tiles), total))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return 0


# ================================================================================================ main

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest='cmd', required=True)
    b = sub.add_parser('build-targets')
    b.add_argument('--run', default='v110')
    b.add_argument('-o', required=True)
    b.add_argument('--samples', help='only these samples (for trials; the list is then partial)')
    b.add_argument('--boxes', nargs='*', default=DEFAULT_BOXES, help='supplementary box files (cleaned px) that replace the claim boxes of a page (default: every Tests/Corpus/claim-boxes.*.json)')
    b.add_argument('--marks', nargs='*', default=DEFAULT_MARKS, help='print named by hand that is not on the cleaned page of the run (default: every Tests/Corpus/mark-boxes.*.json)')
    b.add_argument('--exclude', default=DEFAULT_EXCLUDE, help='targets that are not print, dropped by exact box (entry, page, box, why)')
    c = sub.add_parser('check')
    c.add_argument('run', nargs='?')
    c.add_argument('--variant', default='default')
    c.add_argument('--baseline')
    c.add_argument('--only-cause')
    c.add_argument('--samples')
    c.add_argument('--targets', default=DEFAULT_TARGETS)
    c.add_argument('--dir', help='a variant directory (manifest.json, out.pdf) outside the standard layout')
    c.add_argument('--sample', help='the book of --dir')
    c.add_argument('--cache', help='the pipeline cache of --dir')
    c.add_argument('-o', help='result path (default runs/<run>/check-losses.json)')
    p = sub.add_parser('page-ink')
    p.add_argument('run')
    p.add_argument('--against')
    p.add_argument('--samples')
    p.add_argument('-o', help='result path (default runs/<run>/page-ink.json)')
    s = sub.add_parser('sheet')
    s.add_argument('run')
    s.add_argument('--entry', type=int, required=True)
    s.add_argument('-o', required=True)
    s.add_argument('--variant', default='default')
    s.add_argument('--targets', default=DEFAULT_TARGETS)
    s.add_argument('--dir'); s.add_argument('--cache')
    sn = sub.add_parser('sheet-new')
    sn.add_argument('run')
    sn.add_argument('--against', default='v110')
    sn.add_argument('--sample', required=True)
    sn.add_argument('--kind', choices=['isolated', 'near'])
    sn.add_argument('--max', type=int, default=60)
    sn.add_argument('-o', required=True)
    a = ap.parse_args()
    if a.cmd == 'build-targets':
        return cmd_build(a)
    if a.cmd == 'check':
        return cmd_check(a)
    if a.cmd == 'page-ink':
        return cmd_page_ink(a)
    if a.cmd == 'sheet-new':
        if not os.path.isabs(a.o):
            sys.exit('-o must be an absolute path')
        return cmd_sheet_new(a)
    if a.cmd == 'sheet':
        if not os.path.isabs(a.o):
            sys.exit('-o must be an absolute path')
        return cmd_sheet(a)


if __name__ == '__main__':
    sys.exit(main() or 0)

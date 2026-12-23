#!/opt/homebrew/bin/python3.14
"""textlayer-score.py --run <run-id> [--variant default] [--books a,b] [--json out.json] [--verbose] [--agreement]

Is the hidden text of an output PDF the printed text?  Scored where a truth exists:
  born-digital  samples whose source PDF holds the true text (BORN_DIGITAL below): pdftotext -raw of the source
                (on timmermann.2015 poppler's default reading order moves whole paragraphs; the content stream is right);
  probe         the synthetic scans: the strings <corpus>/tools/make-probes.py draws, rebuilt in a scratch folder
                (nothing under <corpus>/_probes is written) and checked against the planted items of truth.json.
With --agreement, samples whose source carries an OCR layer of a scanner or library are listed too, as
"source-ocr": that is agreement between two OCR engines, not accuracy.

Output pages do not map one to one to source pages, so a book is scored as a whole: word recall and precision
(bags of words) and an order score, the longest common subsequence of the two word sequences over the number of
truth words.  Both are given for `pdftotext` (poppler's reading order) and `pdftotext -raw` (the order of the
content stream).  "rec kept" is the recall over the truth of those scans only that have an output page.

Words: NFKC (ligatures), long s, ae, oe, case folded, soft hyphens removed, a word broken by a hyphen at a line
end joined, punctuation a separator.  Diacritics count.
"""
import argparse, contextlib, importlib.util, io, json, os, re, shutil, subprocess, sys, tempfile, unicodedata
from collections import Counter

S = os.path.expanduser('~/Claude/Projects/ScanTailorReborn-samples')
BORN_DIGITAL = ['pilsner.2006', 'timmermann.2015']
PROBES = ['edge-shadow', 'gutter-spread', 'margins-bilevel', 'margins-grey']


def pdftotext(pdf, *args):
    r = subprocess.run(['pdftotext', *args, pdf, '-'], capture_output=True, text=True, errors='replace', check=True)
    return r.stdout


def words(text):
    t = unicodedata.normalize('NFKC', text).replace('\u00ad', '')
    t = re.sub(r'(?<=[^\W\d_])[-\u2010\u2011\u00ac][ \t]*\n\s*(?=[a-z\u00df-\u00ff\u03ac-\u03ce\u1f00-\u1fff])', '', t)
    t = t.casefold().replace('\u017f', 's').replace('\u00e6', 'ae').replace('\u0153', 'oe')
    return re.findall(r'[^\W_]+', unicodedata.normalize('NFC', t))


def lcs(a, b):
    """Length of the longest common subsequence (bit-parallel, Hyyro)."""
    where = {}
    for i, w in enumerate(a):
        where[w] = where.get(w, 0) | (1 << i)
    full = (1 << len(a)) - 1
    v = full
    for w in b:
        u = v & where.get(w, 0)
        v = ((v + u) | (v - u)) & full
    return len(a) - bin(v).count('1')


def probe_truth(name):
    """[text of scan 1, text of scan 2, ...] of a probe, from a rebuild of the probe that keeps only the strings."""
    spec = importlib.util.spec_from_file_location('make_probes', os.path.join(S, 'tools', 'make-probes.py'))
    mp = importlib.util.module_from_spec(spec)
    sys.dont_write_bytecode = True
    spec.loader.exec_module(mp)
    sheets = []
    init, draw, item = mp.Sheet.__init__, mp.Sheet.text, mp.Sheet.item

    def new_sheet(self, w_in, h_in):
        init(self, w_in, h_in)
        self.drawn = []
        sheets.append(self)
        rectangle = self.d.rectangle

        def erase(box, *a, **k):  # a line rubbed out to make room for a planted one
            if k.get('fill') == 0:
                x0, y0, x1, y1 = box
                self.drawn = [d for d in self.drawn
                              if not (x0 <= (d[0][0] + d[0][2]) / 2 <= x1 and y0 <= (d[0][1] + d[0][3]) / 2 <= y1)]
            return rectangle(box, *a, **k)
        self.d.rectangle = erase

    def text(self, xy, s, f, anchor='ls'):
        bb = draw(self, xy, s, f, anchor)
        self.drawn.append((bb, xy[1], s))
        return bb

    def planted(self, xy, s, f, meta, anchor='ls'):
        bb = item(self, xy, s, f, meta, anchor)
        self.drawn.append((bb, xy[1], s))
        return bb

    class NoTools:
        @staticmethod
        def run(*a, **k):
            return None

    mp.Sheet.__init__, mp.Sheet.text, mp.Sheet.item = new_sheet, text, planted
    from PIL import Image
    mp.finish_grey = lambda ink, *a, **k: Image.new('L', (4, 4), 255)
    mp.to_bilevel = lambda *a, **k: Image.new('1', (4, 4), 1)
    mp.subprocess = NoTools
    tmp = tempfile.mkdtemp()
    try:
        mp.OUT = tmp
        with contextlib.redirect_stdout(io.StringIO()):
            if name == 'margins-grey' or name == 'margins-bilevel':
                mp.build_single_probe(name, lambda ink, sd: mp.finish_grey(ink, sd))
            elif name == 'edge-shadow':
                mp.build_edge_shadow()
            elif name == 'gutter-spread':
                mp.build_gutter_spread()
        rebuilt = json.load(open(os.path.join(tmp, name, 'truth.json')))['items']
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    stored = json.load(open(os.path.join(S, '_probes', name, 'truth.json')))['items']
    if [(i['scan'], i['text']) for i in rebuilt] != [(i['scan'], i['text']) for i in stored]:
        sys.exit('%s: the rebuilt probe does not plant what _probes/%s/truth.json records' % (name, name))
    out = []
    for sh in sheets:
        fold = sh.W / 2 if name == 'gutter-spread' else sh.W
        # reading order: left page before right, then by baseline, then from the left
        d = sorted(sh.drawn, key=lambda d: (d[0][0] >= fold, round(d[1] / 20), d[0][0]))
        lines, last = [], None
        for bb, y, s in d:
            key = (bb[0] >= fold, round(y / 20))
            if key != last:
                lines.append([])
                last = key
            lines[-1].append(s)
        out.append('\n'.join(' '.join(l) for l in lines))
    return out


def source(book):
    return os.path.join(S, book, '00-pdf-orig', book + '.sample.pdf')


def truth_of(book, agreement):
    """(kind, [text per source scan]) or None."""
    if book in PROBES:
        return 'probe', probe_truth(book)
    if not os.path.exists(source(book)):
        return None
    pages = pdftotext(source(book), '-raw').split('\f')
    if book in BORN_DIGITAL:
        return 'born-digital', pages
    if agreement and len(words(' '.join(pages))) > 100:
        return 'source-ocr', pages
    return None


def kept_scans(folder):
    try:
        with open(os.path.join(folder, 'manifest.json')) as f:
            return {p['sourcePageIndex'] for p in json.load(f)['pages']}
    except (OSError, ValueError, KeyError):
        return None


def score(book, folder, agreement):
    found = truth_of(book, agreement)
    if not found:
        return None
    kind, pages = found
    truth = words('\n'.join(pages))
    res = dict(name=book, truth=kind, truth_words=len(truth))
    kept = kept_scans(folder)
    for suffix, args in (('', ()), ('_raw', ('-raw',))):
        out = words(pdftotext(os.path.join(folder, 'out.pdf'), *args))
        have, want = Counter(out), Counter(truth)
        common = sum((have & want).values())
        res['out_words' + suffix] = len(out)
        res['recall' + suffix] = round(common / max(1, len(truth)), 4)
        res['precision' + suffix] = round(common / max(1, len(out)), 4)
        res['order' + suffix] = round(lcs(truth, out) / max(1, len(truth)), 4)
        if not suffix:
            res['missed'] = (want - have).most_common(20)
            if kept is not None:
                sub = Counter(words('\n'.join(t for i, t in enumerate(pages) if i in kept)))
                res['recall_kept'] = round(sum((have & sub).values()) / max(1, sum(sub.values())), 4)
                res['scans_without_page'] = sorted(i + 1 for i, t in enumerate(pages) if i not in kept and words(t))
    return res


def main():
    ap = argparse.ArgumentParser(usage=__doc__)
    ap.add_argument('--run', required=True)
    ap.add_argument('--variant', default='default')
    ap.add_argument('--books', help='comma-separated; all of the run by default')
    ap.add_argument('--json')
    ap.add_argument('--verbose', action='store_true')
    ap.add_argument('--agreement', action='store_true')
    a = ap.parse_args()
    base = os.path.join(S, 'runs', a.run)
    books = a.books.split(',') if a.books else sorted(os.listdir(base))
    fmt = '%-20s %-12s %6s %6s  %6s %6s %6s  %6s %6s %6s  %8s'
    print(fmt % ('sample', 'truth', 'words', 'out', 'recall', 'prec', 'order', 'r.raw', 'p.raw', 'o.raw', 'rec kept'))
    res = []
    for book in books:
        folder = os.path.join(base, book, a.variant)
        if not os.path.exists(os.path.join(folder, 'out.pdf')):
            continue
        m = score(book, folder, a.agreement)
        if not m:
            continue
        res.append(m)
        pc = lambda k: '%.1f%%' % (100 * m[k]) if k in m else '-'
        print(fmt % (book, m['truth'], m['truth_words'], m['out_words'], pc('recall'), pc('precision'), pc('order'),
                     pc('recall_raw'), pc('precision_raw'), pc('order_raw'), pc('recall_kept')), flush=True)
    if a.verbose:
        for m in res:
            print('\n%s: most frequent truth words missed%s' % (m['name'],
                  '; scans with text and no page: %s' % m['scans_without_page'] if m.get('scans_without_page') else ''))
            print('  ' + ', '.join('%s %d' % (w, n) for w, n in m['missed']))
    if a.json:
        with open(a.json, 'w') as f:
            json.dump(res, f, indent=1)
    if not res:
        sys.exit('no sample of run %s has a truth' % a.run)


if __name__ == '__main__':
    main()

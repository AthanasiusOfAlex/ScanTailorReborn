#!/usr/bin/env python3
"""flags-diff.py <baseline runs dir> <new runs dir> <sample> [<sample> ...] [--json out.json]

Compares the default run of each sample (<runs dir>/<sample>/default/{manifest.json,run.json,inspect.txt}) with
the baseline's: the number of output pages, the low-confidence pages, the "Pages to check", and, page by page
(matched by source scan and side), whether the content box, the placement or the page size changed.

Exit 1 when a sample has another number of output pages, or when a control sample (one that must stay clean:
flannery.1993, timmermann.2015, EN, cajetan-ii-ii-64-7) has a flag it did not have in the baseline.
"""
import json, os, re, sys

CONTROLS = {'flannery.1993', 'timmermann.2015', 'EN', 'cajetan-ii-ii-64-7'}


def load(runs, sample):
    d = os.path.join(runs, sample, 'default')
    m = json.load(open(os.path.join(d, 'manifest.json')))
    txt = ''
    for name in ('inspect.txt', 'stdout.log'):
        p = os.path.join(d, name)
        if os.path.exists(p):
            txt = open(p, errors='replace').read()
            break
    check = {}
    block = re.search(r'^Pages to check \(\d+\)[^\n]*\n((?:[ \t]+[^\n]*\n?)*)', txt, re.M)
    if block:
        for line in block.group(1).splitlines():
            mm = re.match(r'\s+page (\d+) \(([^)]*)\):\s*(.*)$', line)
            if mm:
                check[int(mm.group(1))] = mm.group(3).strip()
    pages = {}
    for p in m['pages']:
        lp = p['layoutPlan']
        out = p['outputPageIndex'] + 1
        pages[(p['sourcePageIndex'], p.get('splitSide'))] = dict(
            page=out, low=bool(p.get('flaggedLowConfidence')), check=check.get(out),
            box=lp.get('sourceContentBox'), origin=lp.get('destinationOrigin'), canvas=lp.get('canvasSize'),
            rejected=len(lp.get('rejectedClusterBoxes') or []))
    return pages


def main():
    args = sys.argv[1:]
    out_json = None
    if '--json' in args:
        i = args.index('--json'); out_json = args[i + 1]; del args[i:i + 2]
    if len(args) < 3:
        sys.exit(__doc__)
    base_dir, new_dir, samples = args[0], args[1], args[2:]
    bad = False
    result = {}
    for s in samples:
        try:
            base, new = load(base_dir, s), load(new_dir, s)
        except OSError as e:
            print(f'{s}: {e}'); bad = True; continue
        changed, new_flags, cleared = [], [], []
        for key, b in sorted(base.items(), key=lambda kv: kv[1]['page']):
            n = new.get(key)
            if n is None:
                changed.append((b['page'], 'page absent')); continue
            what = [k for k in ('box', 'origin', 'canvas') if b[k] != n[k]]
            if what:
                changed.append((n['page'], '+'.join(what)))
            for flag in ('low', 'check'):
                if n[flag] and not b[flag]:
                    new_flags.append((n['page'], flag if flag == 'low' else 'check: ' + n[flag]))
                if b[flag] and not n[flag]:
                    cleared.append((n['page'], flag))
        nb, nn = len(base), len(new)
        low = lambda d: sum(1 for p in d.values() if p['low'])
        chk = lambda d: sum(1 for p in d.values() if p['check'])
        mark = ''
        if nb != nn:
            mark = '  PAGE COUNT'; bad = True
        if s in CONTROLS and new_flags:
            mark += '  CONTROL FLAGGED'; bad = True
        print(f'{s}: pages {nb} -> {nn}; low confidence {low(base)} -> {low(new)}; to check {chk(base)} -> {chk(new)}; '
              f'layout changed on {len(changed)} pages{mark}')
        if changed:
            print('    changed: ' + ', '.join(f'p{p} ({w})' for p, w in changed[:40]) + (' ...' if len(changed) > 40 else ''))
        for p, f in new_flags:
            print(f'    new flag: p{p} {f}')
        for p, f in cleared:
            print(f'    cleared:  p{p} {f}')
        result[s] = dict(pages=[nb, nn], changed=changed, newFlags=new_flags, cleared=cleared)
    if out_json:
        json.dump(result, open(out_json, 'w'), indent=1)
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()

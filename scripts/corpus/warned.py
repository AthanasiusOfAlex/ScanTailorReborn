#!/usr/bin/env python3
"""warned.py <run-id> [--json out.json]

Crosses the list of confirmed losses (Tests/Corpus/confirmed-losses.v110.json) with the flags of a run: for every
page of the list whose loss is not shown to be fixed (its checks in <corpus>/runs/<run-id>/check-losses.ring-N.json
do not all pass), is the page flagged (low confidence, or listed in "Pages to check")? Prints the pages that are
still silent, the pages that were flagged in the baseline and are silent now, and the flags on the control samples.

Exit 1 when a page that was flagged in the baseline (v110) and still loses content has no flag in the run.
The corpus is $SCANTAILOR_CORPUS, default ~/Claude/Projects/ScanTailorReborn-samples. Run the rings first.
"""
import collections, json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
CORPUS = os.environ.get('SCANTAILOR_CORPUS', os.path.expanduser('~/Claude/Projects/ScanTailorReborn-samples'))
LIST = os.path.join(HERE, '..', '..', 'Tests', 'Corpus', 'confirmed-losses.v110.json')
CONTROLS = ['flannery.1993', 'timmermann.2015', 'EN', 'cajetan-ii-ii-64-7']


def flags(run, sample):
    """{page: (low confidence, "Pages to check" reasons or None)} of a sample's default run, or None."""
    d = os.path.join(CORPUS, 'runs', run, sample, 'default')
    try:
        m = json.load(open(os.path.join(d, 'manifest.json')))
        txt = open(os.path.join(d, 'inspect.txt'), errors='replace').read()
    except OSError:
        return None
    check = {}
    block = re.search(r'^Pages to check \(\d+\)[^\n]*\n((?:[ \t]+[^\n]*\n?)*)', txt, re.M)
    if block:
        for line in block.group(1).splitlines():
            mm = re.match(r'\s+page (\d+) \(([^)]*)\):\s*(.*)$', line)
            if mm:
                check[int(mm.group(1))] = mm.group(3).strip()
    return {p['outputPageIndex'] + 1: (bool(p.get('flaggedLowConfidence')), check.get(p['outputPageIndex'] + 1))
            for p in m['pages']}


def main():
    args = sys.argv[1:]
    out_json = None
    if '--json' in args:
        i = args.index('--json'); out_json = args[i + 1]; del args[i:i + 2]
    if len(args) != 1:
        sys.exit(__doc__)
    run = args[0]
    entries = json.load(open(LIST))['entries']
    status = {}   # (entry index, page) -> pass | fail | manual
    for ring in (2, 3):
        f = os.path.join(CORPUS, 'runs', run, f'check-losses.ring-{ring}.json')
        if os.path.exists(f):
            for e in json.load(open(f))['entries']:
                for c in e['checks']:
                    status[(e['index'], c['page'])] = c['status']
    cache = {}
    pages = collections.OrderedDict()   # (sample, page) -> dict
    for e in entries:
        if e['flag'] == 'left-out':
            continue
        if e['sample'] not in cache:
            cache[e['sample']] = flags(run, e['sample'])
        if cache[e['sample']] is None:
            continue
        for pg in e['pages']:
            st = status.get((e['index'], pg), 'manual')
            rec = pages.setdefault((e['sample'], pg), dict(causes=[], open=[], was_silent=True))
            rec['causes'].append(e['cause'])
            if st != 'pass':
                rec['open'].append(e['cause'])
            if e['flag'] != 'silent':
                rec['was_silent'] = False
    rows = []
    for (s, pg), rec in pages.items():
        low, chk = cache[s].get(pg, (False, None))
        rows.append(dict(sample=s, page=pg, causes=rec['causes'], open=rec['open'], wasSilent=rec['was_silent'],
                         low=low, check=chk, warned=bool(low or chk)))
    open_rows = [r for r in rows if r['open']]
    was_silent = [r for r in open_rows if r['wasSilent']]
    was_flagged = [r for r in open_rows if not r['wasSilent']]
    print(f'{run}: {len(rows)} pages of the loss list in the samples that ran; '
          f'{len(rows) - len(open_rows)} with every check passing; {len(open_rows)} still open (failing or not checkable)')
    for name, group in (('silent in v110', was_silent), ('flagged in v110', was_flagged)):
        warned = [r for r in group if r['warned']]
        listed = [r for r in group if r['check']]
        print(f'  {name}: {len(group)} open pages; {len(warned)} flagged now ({len(listed)} in "Pages to check"), '
              f'{len(group) - len(warned)} silent')
        for r in group:
            if not r['warned']:
                print(f"    silent: {r['sample']} p{r['page']} {'+'.join(sorted(set(r['open'])))}")
    control_flags = []
    for s in CONTROLS:
        f = flags(run, s)
        if f is None:
            continue
        n_low = sum(1 for low, _ in f.values() if low)
        listed = {pg: chk for pg, (_, chk) in f.items() if chk}
        print(f'  control {s}: {len(f)} pages, low confidence {n_low}, to check {len(listed)}')
        for pg, chk in sorted(listed.items()):
            print(f'    p{pg}: {chk}')
            control_flags.append((s, pg, chk))
    if out_json:
        json.dump(dict(run=run, pages=rows, controlFlags=control_flags), open(out_json, 'w'), indent=1)
    lost_flag = [r for r in was_flagged if not r['warned']]
    sys.exit(1 if lost_flag else 0)


if __name__ == '__main__':
    main()

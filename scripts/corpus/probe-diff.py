#!/usr/bin/env python3
"""probe-diff.py <baseline runs dir> <new runs dir> <probe> [<probe> ...]

Compares the verdicts of probe-truth.py (<runs dir>/<probe>/default/probe-truth.json) item by item: every planted
item of a probe is kept, damaged or lost. Prints, per probe and kind, how many items are kept in the baseline and
in the new run, and lists the items whose verdict got worse. Exit 1 when an item got worse or a file is missing.
"""
import json, os, sys

RANK = {'lost': 0, 'damaged': 1, 'kept': 2}


def load(runs, probe):
    path = os.path.join(runs, probe, 'default', 'probe-truth.json')
    return {i['id']: i for i in json.load(open(path))['items']}


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    base_dir, new_dir, probes = sys.argv[1], sys.argv[2], sys.argv[3:]
    bad = False
    for probe in probes:
        try:
            base, new = load(base_dir, probe), load(new_dir, probe)
        except OSError as e:
            print(f'{probe}: {e}'); bad = True; continue
        kinds = {}
        worse, better = [], []
        for id_, b in sorted(base.items()):
            n = new.get(id_)
            row = kinds.setdefault(b['kind'], [0, 0, 0])
            row[0] += 1
            row[1] += b['verdict'] == 'kept'
            row[2] += bool(n) and n['verdict'] == 'kept'
            nv = n['verdict'] if n else 'lost'
            if RANK[nv] < RANK[b['verdict']]:
                worse.append((id_, b, nv))
            elif RANK[nv] > RANK[b['verdict']]:
                better.append((id_, b, nv))
        kept_b = sum(r[1] for r in kinds.values()); kept_n = sum(r[2] for r in kinds.values())
        print(f'{probe}: kept {kept_b} -> {kept_n} of {len(base)}; better {len(better)}, worse {len(worse)}')
        for kind, (n, kb, kn) in sorted(kinds.items()):
            if kb != kn:
                print(f'    {kind:22s} {kb:3d} -> {kn:3d} of {n}')
        for id_, b, nv in better:
            print(f'    better {id_} {b["kind"]} at {b.get("distance_in")} in: {b["verdict"]} -> {nv}')
        for id_, b, nv in worse:
            print(f'    WORSE  {id_} {b["kind"]} at {b.get("distance_in")} in: {b["verdict"]} -> {nv}')
        bad = bad or bool(worse)
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()

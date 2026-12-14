#!/bin/sh
# ring.sh 1|2|3 <run-id> [--force]
# Runs one ring of the local corpus through the release CLI, one sample after another, into
# <corpus>/runs/<run-id>/, and then checks it. The corpus (scans, baseline run, probes) lives outside the
# repository: $SCANTAILOR_CORPUS, default ~/Claude/Projects/ScanTailorReborn-samples. See docs/DEVELOPMENT.md.
#
#   1  the synthetic probes (margins-grey, margins-bilevel, gutter-spread, edge-shadow): about 3 minutes.
#      Checked by probe-truth.py against the baseline verdicts: no item may get worse.
#   2  the core samples (eleven that show the ranked causes, four controls): about 7 minutes, up to 9.5 GB.
#      Checked by check-losses.py (known losses, controls) and page-ink (regressions, newly drawn components);
#      flags-diff.py and warned.py report the flags (new flags on a control fail the ring).
#   3  the extended samples, before a release. simpson.1968 peaks at 15.7 GB: it runs last, and nothing else
#      may run beside it.
#
# Rebuild the CLI first (swift build -c release -Xswiftc -enable-testing). A sample that already ran in this
# run id is skipped unless --force is given. Exit status: 0 when every run succeeded and no check got worse.
set -u
here=$(cd "$(dirname "$0")" && pwd)
S=${SCANTAILOR_CORPUS:-"$HOME/Claude/Projects/ScanTailorReborn-samples"}
BASELINE=v110
PROBE_BASELINE=dev-audit
PY=/opt/homebrew/bin/python3.14

[ $# -ge 2 ] || { echo "usage: ring.sh 1|2|3 <run-id> [--force]" >&2; exit 64; }
ring=$1; runid=$2; shift 2
force=""
[ "${1:-}" = "--force" ] && force="--force"
case $runid in ''|v110|dev-audit|*/*|-*) echo "ring.sh: bad run id '$runid' (the baselines are never overwritten)" >&2; exit 64 ;; esac
[ -x "$S/tools/run-sample.sh" ] || { echo "ring.sh: no corpus at $S" >&2; exit 66; }

probes="margins-grey margins-bilevel gutter-spread edge-shadow"
core="flannery.1993 timmermann.2015 cajetan-ii-ii-64-7 miranda.2014.01 flannery.2001 SLE.2 EN vermeersch.1932 vasquez.1631 liguori.1905 long.2015 belmans.1979 hofstadter.1970 torrell.2015 pellegrino.1988"
extended="boyle.1978 vermeersch.1934 lugo.1893 singer.1994 pilsner.2006 anscombe.1963 donagan.1977 gury.1866 vasquez.1614 keenan.1993 simpson.1968"

mkdir -p "$S/runs/$runid"
log="$S/runs/$runid/ring-$ring.log"
status=0

run_one() {  # run_one <book> [--input pdf]
  book=$1; shift
  "$S/tools/run-sample.sh" "$@" $force --timeout 1800 "$runid" "$book" default >> "$log" 2>&1 || {
    echo "retry $book" >> "$log"
    "$S/tools/run-sample.sh" "$@" --force --timeout 1800 "$runid" "$book" default >> "$log" 2>&1 || {
      echo "FAILED $book" | tee -a "$log"; status=1
    }
  }
  tail -1 "$log"
}

case $ring in
  1)
    for p in $probes; do
      run_one "$p" --input "$S/_probes/$p/$p.pdf"
      "$PY" "$S/tools/probe-truth.py" "$p" "$S/runs/$runid/$p/default" > "$S/runs/$runid/$p/truth.log" 2>&1 \
        || { echo "probe-truth failed on $p" | tee -a "$log"; status=1; }
    done
    "$PY" "$here/probe-diff.py" "$S/runs/$PROBE_BASELINE" "$S/runs/$runid" $probes || status=1
    ;;
  2|3)
    [ "$ring" = 2 ] && books=$core || books=$extended
    for b in $books; do run_one "$b"; done
    list=$(echo $books | tr ' ' ',')
    "$PY" "$here/check-losses.py" check "$runid" --samples "$list" \
      --baseline "$S/runs/fix/baseline-$BASELINE/check-losses.json" || status=1
    "$PY" "$here/check-losses.py" page-ink "$runid" --against "$BASELINE" --samples "$list" || status=1
    "$PY" "$here/flags-diff.py" "$S/runs/$BASELINE" "$S/runs/$runid" $books || status=1
    # Both reports are written under one name; keep a copy for each ring, or ring 3 replaces ring 2's.
    for f in check-losses page-ink; do
      [ -f "$S/runs/$runid/$f.json" ] && cp "$S/runs/$runid/$f.json" "$S/runs/$runid/$f.ring-$ring.json"
    done
    # Which pages of the loss list are flagged in this run (a report; it does not set the status).
    "$PY" "$here/warned.py" "$runid" --json "$S/runs/$runid/warned.json" || true
    ;;
  *) echo "ring.sh: ring must be 1, 2 or 3" >&2; exit 64 ;;
esac
echo "ring $ring of $runid: $([ $status = 0 ] && echo ok || echo CHECK) (log: $log)"
exit $status

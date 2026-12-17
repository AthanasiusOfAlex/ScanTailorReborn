#!/bin/sh
# s6-variants.sh <run-id>: the variant runs that Tests/Corpus/detection-cases.s6.json needs beside `default`,
# one after the other, each under the run lock of session 6, through <lib>/tools/run-sample.sh:
#   SLE.2, vermeersch.1934                                  tesseract       (--ocr-engine tesseract)
#   pilsner.2006, singer.1994, donagan.1977, anscombe.1963  cover-to-cover  (--scope cover-to-cover)
# Then: scripts/corpus/check-detection.py check <run-id>
# Never runs simpson.1968, torrell.2015 or pellegrino.1988. Extra arguments after -- go to every run.
set -u
[ $# -ge 1 ] || { echo "usage: s6-variants.sh <run-id> [-- extra CLI args]" >&2; exit 64; }
run=$1; shift
[ "${1:-}" = "--" ] && shift
S="$HOME/Claude/Projects/ScanTailorReborn-samples"
LOCK="$S/runs/fix/adhoc/s6/RUNLOCK"
status=0
held=0
one() {   # <book> <variant> <cli args...>
  book=$1; variant=$2; shift 2
  until mkdir "$LOCK" 2>/dev/null; do sleep 15; done
  held=1
  "$S/tools/run-sample.sh" "$run" "$book" "$variant" -- "$@" || status=1
  rmdir "$LOCK"; held=0
}
trap '[ "$held" = 1 ] && rmdir "$LOCK"; exit 130' INT TERM
for book in SLE.2 vermeersch.1934; do one "$book" tesseract --ocr-engine tesseract "$@"; done
for book in pilsner.2006 singer.1994 donagan.1977 anscombe.1963; do one "$book" cover-to-cover --scope cover-to-cover "$@"; done
exit $status

#!/bin/bash
# Fresh OUT only. Supply VIEWS, CORNERS, FLOOR_LOG and a complete smoke TRACE.
set -euo pipefail
: "${VIEWS:?}" "${CORNERS:?}" "${FLOOR_LOG:?}" "${TRACE:?}" "${OUT:?}"
here=$(cd "$(dirname "$0")" && pwd -P)
export SCRIPTS=$(dirname "$here")
export VIEWS=$(realpath "$VIEWS") CORNERS=$(realpath "$CORNERS")
floor=$(realpath "$FLOOR_LOG")
trace=$(realpath "$TRACE")
mkdir "$OUT"
root=$(realpath "$OUT")
cases=()
for tag in t0 t1 t2 t3 t4 t5 t6 t7 t8 t9 t10;do
  case "$tag" in
    t0) set -- ;;
    t1) set -- --controls ;;
    t2) set -- --align ;;
    t3) set -- --rows 8 ;;
    t4) set -- --controls --rows 8 ;;
    t5) set -- --rows 4 ;;
    t6) set -- --controls --rows 4 ;;
    t7) set -- --rows 6 ;;
    t8) set -- --controls --rows 6 ;;
    t9) set -- --controls --rows 4 --inset 1 ;;
    t10) set -- --controls --rows 4 --inset -1 ;;
  esac
  export STAGE=kvpair OUT="$root/$tag"
  mkdir "$OUT"
  (cd "$OUT"
   python3 -B "$here/generate.py" "$VIEWS" "$floor" "$trace" "$@"
   cp "$here/check.tcl" .
   "${OPENROAD:-openroad}" -no_init -threads 1 -exit check.tcl >run.log 2>&1
   python3 -B "$here/measure.py" . >result.json)
  cases+=("$OUT")
done
python3 -B "$here/measure.py" "${cases[@]}" >"$root/results.json"

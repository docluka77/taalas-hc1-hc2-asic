#!/usr/bin/env bash
# Replay the stock and four-site alternative with the same four route orders.
set -euo pipefail
case "${1:-}" in --inputs-only|"" ) ;;*) exit 64;;esac
lib=$(cd "$(dirname "$0")" && pwd -P)
export SCRIPTS=$(realpath "$lib/..") STAGE=corridor THREADS=1
: "${CELLS:?}" "${MOVES:?}" "${BASE:?}" "${VIEWS:?}" "${CORNERS:?}" "${OUT:?}"
cells=$(realpath "$CELLS"); moves=$(realpath "$MOVES"); base=$(realpath "$BASE")
export VIEWS=$(realpath "$VIEWS") CORNERS=$(realpath "$CORNERS")
mkdir "$OUT"; root=$(realpath "$OUT")
python3 -B "$lib/clearance.py" "$cells" "$moves" >"$root/clearance.json"
for group in pair move;do
 for seed in 0 1701 1702 1703;do
  export OUT=$root/$group$seed
  mkdir "$OUT";cd "$OUT"
  cp "$base"/{kv.v,place.tcl,trace.tsv,geometry.json,targets.json} .
  if [[ $group == move ]];then python3 -B "$lib/move.py" "$root/clearance.json";fi
  if ((seed));then
   sed "/^global_route /i set_global_routing_random -seed $seed -capacities_perturbation_percentage 0" "$base/check.tcl"
  else cat "$base/check.tcl";fi |sed '/^global_route /s/$/ -verbose/' >check.tcl
  grep -q 'detailed_route .*drc_report_iter_step 1' check.tcl
  sha256sum kv.v place.tcl trace.tsv geometry.json targets.json check.tcl >inputs.sha256
  if [[ ${1:-} == --inputs-only ]];then continue;fi
  "${OPENROAD:-openroad}" -no_init -threads 1 -exit check.tcl >run.log 2>&1
  sha256sum -c inputs.sha256
 done
done
if [[ ${1:-} == --inputs-only ]];then exit 0;fi
python3 -B "$lib/pairs.py" "$root" "$cells" "$moves" >"$root/eight.json"

#!/usr/bin/env bash
# Reconstruct the group 1 banks 1/9 fixture at the two last GRT marker sites.
set -euo pipefail
lib=$(cd "$(dirname "$0")" && pwd -P)
export SCRIPTS=$(realpath "$lib/..")
: "${VIEWS:?}" "${CORNERS:?}" "${FLOOR_LOG:?}" "${TRACE:?}" "${PLAN:?}" "${OUT:?}"
export VIEWS=$(realpath "$VIEWS") CORNERS=$(realpath "$CORNERS")
floor=$(realpath "$FLOOR_LOG");trace=$(realpath "$TRACE");plan=$(realpath "$PLAN")
case ${1:-} in --inputs-only|'') ;; *) exit 2;; esac
mkdir "$OUT"; root=$(realpath "$OUT")
for variant in base phase rows t6;do
    export OUT="$root/$variant"
    mkdir "$OUT"; cd "$OUT"
    python3 -B "$SCRIPTS/kv_t6/corridor.py" "$VIEWS" "$floor" "$trace" "$plan" "$variant" --hotspot
    sed -e '/^global_route /i set_global_routing_random -seed 1701 -capacities_perturbation_percentage 0' \
        -e '/^global_route /s/$/ -verbose/' \
        -e 's/-droute_end_iter 20/-drc_report_iter_step 1 -droute_end_iter 20/' \
        "$SCRIPTS/pair_access/check.tcl" >check.tcl
    sha256sum kv.v place.tcl trace.tsv geometry.json targets.json check.tcl >inputs.sha256
    if [[ ${1:-} == --inputs-only ]];then continue;fi
    "${OPENROAD:-openroad}" -no_init -threads 1 -exit check.tcl >run.log 2>&1
    sha256sum -c inputs.sha256
done
if [[ ${1:-} == --inputs-only ]];then exit 0;fi
python3 -B "$lib/banks19.py" "$root" >"$root/summary.json"


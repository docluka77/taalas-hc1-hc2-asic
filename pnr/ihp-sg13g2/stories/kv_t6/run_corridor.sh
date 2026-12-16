#!/usr/bin/env bash
set -euo pipefail
lib=$(cd "$(dirname "$0")" && pwd -P)
export SCRIPTS=$(realpath "$lib/..")
: "${VIEWS:?}" "${CORNERS:?}" "${FLOOR_LOG:?}" "${TRACE:?}" "${PLAN:?}" "${OUT:?}"
export VIEWS=$(realpath "$VIEWS") CORNERS=$(realpath "$CORNERS")
floor=$(realpath "$FLOOR_LOG");trace=$(realpath "$TRACE");plan=$(realpath "$PLAN")
test ! -e "$OUT";mkdir "$OUT";root=$(realpath "$OUT")
for variant in base phase rows t6; do
    export OUT=$root/$variant
    mkdir "$OUT"; cd "$OUT"
    python3 -B "$lib/corridor.py" "$VIEWS" "$floor" "$trace" "$plan" "$variant"
    sed 's/-droute_end_iter 20/-drc_report_iter_step 1 -droute_end_iter 20/' "$SCRIPTS/pair_access/check.tcl" >check.tcl
    grep -q 'detailed_route .*drc_report_iter_step 1' check.tcl
    sha256sum kv.v place.tcl trace.tsv geometry.json targets.json check.tcl >inputs.sha256
    "${OPENROAD:-openroad}" -no_init -threads 1 -exit check.tcl >run.log 2>&1
    sha256sum -c inputs.sha256
done
python3 -B "$lib/compare.py" "$root" >"$root/results.json"

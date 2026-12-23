#!/usr/bin/env bash
# Run in a new, private Linux work directory under an existing CPU allocation.
set -euo pipefail
: "${ASAP7:?set ASAP7 to the prepared external platform}"
flow=$(dirname "$(realpath "$0")")
root=$(realpath -m "${1:?new run directory}")
test "$root" != / && mkdir -- "$root"
cd -- "$root"
export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 NUMEXPR_NUM_THREADS=1 MAKEFLAGS=-j1
export TMPDIR="$root/tmp" TEMP="$root/tmp" TMP="$root/tmp" XDG_CACHE_HOME="$root/cache"
export STORIES_FLOW="$flow" STORIES_MODE=mbist STORIES_CORNER=ss POST_MODE=mbist
export MB600_BUILD="$root/build" POST_ROUTE="$root/drt" POST_INPUT="$root/post"
mkdir tmp cache build eco drt post
run_or() {
    local code=0
    openroad -threads 1 -no_init -exit "$flow/$1.tcl" >openroad.log 2>&1 || code=$?
    echo "$code" >status
    if ((code)); then tail -12 openroad.log; exit "$code"; fi
}
(
    cd build
    python3 -B "$flow/mb600_synth.py"
    python3 -B "$flow/prove_mb600.py"
    yosys -s map.ys >synth.log 2>&1
    python3 -B "$flow/mb600_inputs.py"
    run_or mb600_route
)
(
    cd eco
    export STORIES_INPUT="$MB600_BUILD"
    run_or mb600_eco
)
(
    cd drt
    export STORIES_STAGE=drt STORIES_INPUT="$root/eco"
    run_or stories_stage
    grep -q '^STORIES_DRT violations=0 routed=1' openroad.log
    test -f drc.rpt && test ! -s drc.rpt
)
post_step() (
    export POST_STEP="$1" STORIES_CORNER="$2"
    mkdir "$POST_INPUT/$3"
    cd "$POST_INPUT/$3"
    run_or post_route
    grep -q "^POST_END mode=mbist step=$1 " openroad.log
)
post_step rcx tt rcx
for c in ss tt ff; do post_step "sta_$c" "$c" "sta_$c"; done
bash "$flow/mb600_verify.sh"
post_step power tt power_vcd
python3 -B "$flow/check_mb600.py" build drt post >checks.tmp
mv -- checks.tmp checks.json
echo "Validated MBIST reports in $root/checks.json"

#!/usr/bin/env bash
# Run one checkpoint with a native OpenROAD installation.
# Parse the entire stage before launching a long process. A later edit to
# this file must not change the commands that check its completion.
{
set -euo pipefail
: "${VIEWS:?IHP typical Liberty and LEF directory}"
: "${CORNERS:?IHP slow and fast Liberty directory}"
: "${MAP:?stories_map.py output for the selected precision}"
: "${OUT:?dedicated output directory for this precision}"
export BITS=${1:?8 or 10} STAGE=${2:?floor, pdn, place, legal, repair, legal_repair, spread, hold, hold_sta, cts, cts_cluster, internal, audit_cts, baseline_clock, local_clock, clock_sta, fix_hold, route_global, route_detail, extracted or pins}
export THREADS=${THREADS:-1}
export SCRIPTS="$(cd "$(dirname "$0")" && pwd -P)"
export MAP="$(realpath "$MAP")" VIEWS="$(realpath "$VIEWS")" CORNERS="$(realpath "$CORNERS")"
mkdir -p "$OUT"
export OUT="$(realpath "$OUT")"
case "$STAGE" in
  floor) export START=none ;;
  pdn) export START=floor ;;
  place) export START=pdn ;;
  legal) export START=gpl ;;
  audit_legal|repair) export START=legal ;;
  legal_repair|spread) export START=repair_prelegal ;;
  hold)
    export START=repair
    python3 -B "$SCRIPTS/hold_targets.py" "$OUT" > "$OUT/hold_targets.txt" ;;
  hold_sta) export START=hold ;;
  cts|cts_cluster) export START=${3:-repair}
    [[ "$START" == repair || "$START" == hold ]] || exit 2 ;;
  baseline_clock|local_clock|internal|audit_cts) export START=cts ;;
  batch1) export START=local_clock ;;
  batch2) export START=batch1 ;;
  batch3) export START=batch2 ;;
  fix_hold|route_global)
    export START=${3:-local_clock}
    case "$START" in local_clock|fix_hold|batch1|batch2|batch3) ;; *) exit 2 ;; esac ;;
  clock_sta) export START=local_clock ;;
  route_detail) export START=route_global ;;
  extracted) export START=route_detail ;;
  pins)
    case ${3:-} in
      legal|repair|hold|cts|local_clock|fix_hold|batch1|batch2|batch3|route_global|route_detail) export START="$3" ;;
      *) echo "Supply the checkpoint name for pins" >&2; exit 2 ;;
    esac ;;
  *) echo "Unknown stage $STAGE" >&2; exit 2 ;;
esac
source_dir=$SCRIPTS
rtl_args=()
if [[ -n "${RTL_DIR:-}" ]]; then rtl_args=(--rtl "$(realpath "$RTL_DIR")"); fi
cd "$OUT"
if [[ "$STAGE" != floor ]]; then
  test -s "$START.odb"
fi
if [[ "$STAGE" == floor && -e floor.odb ]]; then
  echo "Choose a fresh OUT for a new floorplan" >&2
  exit 2
fi
python3 -B "$SCRIPTS/verify.py" "${rtl_args[@]}" --mapped "$MAP" --bits "$BITS" --views "$VIEWS" --corners "$CORNERS" > "$STAGE.inputs.json"
if [[ "$STAGE" != floor ]]; then
  cmp floor.inputs.json "$STAGE.inputs.json"
fi
SCRIPTS=$(mktemp -d "$OUT/scripts.$STAGE.XXXXXX")
cp "$source_dir"/{flow,stages,dump,clock,local_clock,batch_hold}.tcl "$SCRIPTS/"
"${OPENROAD:-openroad}" -no_init -threads "$THREADS" -exit "$SCRIPTS/flow.tcl" 2>&1 | tee "$STAGE.log"
grep -Fxq "STORIES_STAGE_OK $BITS $STAGE" "$STAGE.log"
if [[ "$STAGE" == audit_cts ]]; then
  python3 -B "$source_dir/audit_cts.py" "$OUT" "$BITS"
fi
case "$STAGE" in
  baseline_clock|local_clock|clock_sta|fix_hold|batch1|batch2|batch3|route_global|extracted)
    python3 -B "$source_dir/clock_limits.py" "$OUT/$STAGE.slew.tsv" "$VIEWS" "$CORNERS" --bits "$BITS" > "$OUT/$STAGE.limits.json" ;;
esac
exit 0
}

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
export BITS=${1:?8 or 10} STAGE=${2:?supply a physical stage from README.md}
export THREADS=${THREADS:-1}
export SCRIPTS="$(cd "$(dirname "$0")" && pwd -P)"
export MAP="$(realpath "$MAP")" VIEWS="$(realpath "$VIEWS")" CORNERS="$(realpath "$CORNERS")"
mkdir -p "$OUT"
export OUT="$(realpath "$OUT")"
case "$STAGE" in
  floor) export START=none ;;
  pdn) export START=floor ;;
  place) export START=pdn ;;
  legal_db|legal) export START=gpl ;;
  audit_legal|repair) export START=legal ;;
  legal_repair|spread_db|spread) export START=repair_prelegal ;;
  hold)
    export START=repair
    python3 -B "$SCRIPTS/hold_targets.py" "$OUT" > "$OUT/hold_targets.txt" ;;
  hold_sta) export START=hold ;;
  cts_db|cts|cts_cluster) export START=${3:-repair}
    [[ "$START" == repair || "$START" == hold ]] || exit 2 ;;
  baseline_clock|local_clock|internal|audit_cts) export START=cts ;;
  balance) export START=trim ;;
  trim) export START=input_hold ;;
  input_hold) export START=${3:-shorten}
    case "$START" in shorten|critical|batch3) ;; *) exit 2 ;; esac ;;
  handshake) export START=ports ;;
  strengthen) export START=batch3 ;;
  ports) export START=${3:-strengthen}
    case "$START" in batch3|strengthen) ;; *) exit 2 ;; esac ;;
  critical) export START=${3:-shorten}
    case "$START" in shorten|batch2) ;; *) exit 2 ;; esac ;;
  shorten) export START=batch2 ;;
  fanout) export START=span ;;
  drive) export START=spatial ;;
  span) export START=${3:-drive}
    case "$START" in drive|batch1) ;; *) exit 2 ;; esac ;;
  spatial) export START=repair ;;
  releaf) export START=local_clock ;;
  batch1) export START=${3:-local_clock}
    [[ "$START" == local_clock || "$START" == drive || "$START" == fanout || "$START" == span || "$START" == spatial || "$START" == releaf ]] || exit 2 ;;
  batch2) export START=${3:-batch1}
    [[ "$START" == batch1 || "$START" == fanout || "$START" == span ]] || exit 2 ;;
  batch3) export START=${3:-batch2}
    [[ "$START" == batch2 || "$START" == shorten || "$START" == critical ]] || exit 2 ;;
  replay_global) export STAGE=route_global START=route_global ;;
  fix_hold|route_global)
    export START=${3:-local_clock}
    case "$START" in local_clock|drive|balance|trim|input_hold|handshake|ports|strengthen|critical|shorten|fanout|span|spatial|releaf|fix_hold|batch1|batch2|batch3) ;; *) exit 2 ;; esac ;;
  clock_sta) export START=local_clock ;;
  route_detail) export START=route_global ;;
  extracted) export START=route_detail ;;
  power_VDD|power_VSS)
    [[ "$BITS" == 10 ]] || exit 2
    case "${3:-}" in
      route_global|route_detail) export START=$3 ;;
      *) echo "supply a routing checkpoint" >&2; exit 2 ;;
    esac
    test ! -e "$OUT/$STAGE.log"
    python3 -B "$SCRIPTS/check_power.py" "$OUT" activity
    if [[ "$START" == route_detail ]]; then
      (cd "$OUT" && sha256sum -c extracted.sha256)
    fi ;;
  pins|audit_power)
    case ${3:-} in
      legal|repair|hold|cts|local_clock|retap|resized|drive|balance|trim|input_hold|handshake|ports|strengthen|critical|shorten|fanout|span|spatial|releaf|fix_hold|batch1|batch2|batch3|route_global|route_detail) export START="$3" ;;
      *) echo "Supply the checkpoint name for the audit" >&2; exit 2 ;;
    esac ;;
  *) echo "Unknown stage $STAGE" >&2; exit 2 ;;
esac
if [[ "$BITS" == 10 && "$STAGE" =~ ^(route_detail|extracted|power_VDD|power_VSS)$ ]]; then
  # Check the actual inputs to this step. A separate log
  # containing a zero-overflow table cannot vouch for a different guide.
  (
    cd "$OUT"
    test -s route_global.export.sha256
    sha256sum -c route_global.export.sha256
    python3 -B "$SCRIPTS/route_capacity.py" route_global.export.log
    cmp route_global.log <(cat route_global.export.log route_global.sta.log)
    grep -Fxq "STORIES_STAGE_OK 10 route_global" route_global.sta.log
    if [[ "$START" == route_detail ]]; then
      sha256sum -c route_detail.sha256
      test -f drc.rpt && test ! -s drc.rpt
      grep -Fxq "STORIES_STAGE_OK 10 route_detail" route_detail.log
    fi
  )
fi
source_dir=$SCRIPTS
rtl_args=(--rtl "$(realpath "${RTL_DIR:-$SCRIPTS/../../../rtl_v3}")")
cd "$OUT"
if [[ "$STAGE" != floor ]]; then
  test -s "$START.odb"
fi
if [[ "$STAGE" == floor && -e floor.odb ]]; then
  echo "Choose a fresh OUT for a new floorplan" >&2
  exit 2
fi
if [[ "$STAGE" == route_global && "$START" == route_global ]]; then
  # A restart must use a matching, complete export and a fresh STA log.
  test -s route_global.export.sha256
  test ! -e route_global.sta.log
  sha256sum -c route_global.export.sha256
fi
if [[ "$STAGE" == route_global && "$START" != route_global ]]; then
  for artifact in route_global.odb route.guide route.segments route_global.export.log route_global.sta.log; do
    if [[ -e "$artifact" ]]; then echo "Choose a fresh directory for global routing" >&2; exit 2; fi
  done
fi
python3 -B "$SCRIPTS/verify.py" "${rtl_args[@]}" --mapped "$MAP" --bits "$BITS" --views "$VIEWS" --corners "$CORNERS" > "$STAGE.inputs.json"
if [[ "$STAGE" != floor ]]; then
  cmp floor.inputs.json "$STAGE.inputs.json"
fi
SCRIPTS=$(mktemp -d "$OUT/scripts.$STAGE.XXXXXX")
cp "$source_dir"/{flow,stages,dump,clock,local_clock,batch_hold,drive,span,branch,ready_branch,fanout,shorten,input_hold,isolate,spatial,releaf}.tcl "$SCRIPTS/"
if [[ "$STAGE" == power_VDD || "$STAGE" == power_VSS ]]; then
  cp "$source_dir"/{power_stage,apply_activity,power_reports,grid_eval}.tcl "$SCRIPTS/"
fi
if [[ "$STAGE" == handshake && ( "${3:-}" == fold_local || "${3:-}" == fold_flash ) ]]; then
  test -s ports.ss.max.rpt
  cp "$source_dir/fold_local.tcl" "$SCRIPTS/"
  if [[ "${3:-}" == fold_flash ]]; then
    test "$BITS" == 10
    cp "$source_dir/flash_branch.tcl" "$SCRIPTS/"
  fi
fi
if [[ "$STAGE" == route_global && "${4:-}" == reserve_m4 ]]; then
  echo "Rejected capacity-underflow workaround. Use strict_m4" >&2
  exit 2
fi
if [[ "$STAGE" == route_global && "${4:-}" == strict_m4 ]]; then
  [[ "$BITS" == 10 && "$START" == handshake ]] || exit 2
  cp "$source_dir/strict_m4.tcl" "$SCRIPTS/"
fi
case "$STAGE" in
  clock_sta|drive|balance|trim|input_hold|handshake|ports|strengthen|critical|shorten|fanout|span|spatial|releaf|batch1|batch2|batch3|route_global|extracted)
    python3 -B "$source_dir/path_groups.py" --physical "$MAP" "$SCRIPTS/groups.tcl" ;;
esac
run_road() {
  "${OPENROAD:-openroad}" -no_init -threads "$THREADS" -exit "$SCRIPTS/flow.tcl" 2>&1 | tee "$1"
}
if [[ "$STAGE" == route_global ]]; then
  if [[ "$START" != route_global ]]; then
    run_road route_global.export.log
    grep -Fxq STORIES_ROUTE_EXPORTED route_global.export.log
    for artifact in route_global.odb route.segments route.guide; do test -s "$artifact"; done
    sha256sum route_global.odb route.guide route.segments route_global.inputs.json route_global.export.log >route_global.export.sha256
    export START=route_global
  fi
  if grep -Eq 'GRT-0114|Underflow in reduce' route_global.export.log; then
    echo 'Invalid routing capacities, refusing RC replay' >&2
    exit 1
  fi
  # Run STA in a fresh process after releasing the router's working set.
  run_road route_global.sta.log
  grep -Fxq STORIES_SEGMENTS_RELOADED route_global.sta.log
  grep -Fxq STORIES_ROUTED_RC route_global.sta.log
  sha256sum -c route_global.export.sha256
  cat route_global.export.log route_global.sta.log >route_global.log
  # Do not promote a congested diagnostic route, including on replay.
  python3 -B - "$source_dir" <<'PYROUTE'
from pathlib import Path
import sys
sys.path.insert(0, sys.argv[1])
from clock_receipt import routing_totals
routing_totals(Path('route_global.export.log').read_text())
PYROUTE
else
  run_road "$STAGE.log"
fi
grep -Fxq "STORIES_STAGE_OK $BITS $STAGE" "$STAGE.log"
if [[ "$STAGE" == power_VDD || "$STAGE" == power_VSS ]]; then
  python3 -B "$source_dir/check_power.py" "$OUT" "${STAGE#power_}" > "$STAGE.json"
fi
if [[ "$STAGE" == route_detail ]]; then
  test -f drc.rpt && test ! -s drc.rpt
  sha256sum route_detail.odb drc.rpt route_detail.log >route_detail.sha256
fi
if [[ "$STAGE" == extracted ]]; then
  sha256sum route_detail.odb drc.rpt routed.spef extracted.annotation.rpt extracted.log >extracted.sha256
fi
if [[ "$STAGE" == audit_cts ]]; then
  python3 -B "$source_dir/audit_cts.py" "$OUT" "$BITS"
fi
case "$STAGE" in
  baseline_clock|local_clock|clock_sta|drive|balance|trim|input_hold|handshake|ports|strengthen|critical|shorten|fanout|span|spatial|releaf|fix_hold|batch1|batch2|batch3|route_global|extracted)
    python3 -B "$source_dir/clock_limits.py" "$OUT/$STAGE.slew.tsv" "$VIEWS" "$CORNERS" --bits "$BITS" > "$OUT/$STAGE.limits.json" ;;
esac
exit 0
}

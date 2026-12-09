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
  fix_hold|route_global)
    export START=${3:-local_clock}
    case "$START" in local_clock|drive|balance|trim|input_hold|handshake|ports|strengthen|critical|shorten|fanout|span|spatial|releaf|fix_hold|batch1|batch2|batch3) ;; *) exit 2 ;; esac ;;
  clock_sta) export START=local_clock ;;
  route_detail) export START=route_global ;;
  extracted) export START=route_detail ;;
  pins|audit_power)
    case ${3:-} in
      legal|repair|hold|cts|local_clock|retap|resized|drive|balance|trim|input_hold|handshake|ports|strengthen|critical|shorten|fanout|span|spatial|releaf|fix_hold|batch1|batch2|batch3|route_global|route_detail) export START="$3" ;;
      *) echo "Supply the checkpoint name for the audit" >&2; exit 2 ;;
    esac ;;
  *) echo "Unknown stage $STAGE" >&2; exit 2 ;;
esac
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
python3 -B "$SCRIPTS/verify.py" "${rtl_args[@]}" --mapped "$MAP" --bits "$BITS" --views "$VIEWS" --corners "$CORNERS" > "$STAGE.inputs.json"
if [[ "$STAGE" != floor ]]; then
  cmp floor.inputs.json "$STAGE.inputs.json"
fi
SCRIPTS=$(mktemp -d "$OUT/scripts.$STAGE.XXXXXX")
cp "$source_dir"/{flow,stages,dump,clock,local_clock,batch_hold,drive,span,branch,fanout,shorten,input_hold,isolate,spatial,releaf}.tcl "$SCRIPTS/"
case "$STAGE" in
  clock_sta|drive|balance|trim|input_hold|handshake|ports|strengthen|critical|shorten|fanout|span|spatial|releaf|batch1|batch2|batch3|route_global|extracted)
    python3 -B "$source_dir/path_groups.py" --physical "$MAP" "$SCRIPTS/groups.tcl" ;;
esac
"${OPENROAD:-openroad}" -no_init -threads "$THREADS" -exit "$SCRIPTS/flow.tcl" 2>&1 | tee "$STAGE.log"
grep -Fxq "STORIES_STAGE_OK $BITS $STAGE" "$STAGE.log"
if [[ "$STAGE" == audit_cts ]]; then
  python3 -B "$source_dir/audit_cts.py" "$OUT" "$BITS"
fi
case "$STAGE" in
  baseline_clock|local_clock|clock_sta|drive|balance|trim|input_hold|handshake|ports|strengthen|critical|shorten|fanout|span|spatial|releaf|fix_hold|batch1|batch2|batch3|route_global|extracted)
    python3 -B "$source_dir/clock_limits.py" "$OUT/$STAGE.slew.tsv" "$VIEWS" "$CORNERS" --bits "$BITS" > "$OUT/$STAGE.limits.json" ;;
esac
exit 0
}

#!/usr/bin/env bash
# Continue from a verified placement. Never infer completion from an ODB alone.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
bits=${1:?8 or 10}
stage=${2:?supply a completed stage}
case "$stage" in
  spatial|releaf|drive|balance|trim|input_hold|handshake|ports|strengthen|critical|shorten|fanout|span|batch1|batch2|batch3|route_global|route_detail|extracted) ;;
  *) exit 2 ;;
esac
cd "${OUT:?}"
while :; do
  date -u
  uptime
  free -h
  if [[ $stage == route_detail ]]; then
    grep -Fxq "STORIES_STAGE_OK $bits route_detail" route_detail.log
    next=extracted
  else
    python3 -B "$here/clock_receipt.py" . "$stage" "$VIEWS" "$CORNERS" --bits "$bits" > "$stage.json.tmp"
    mv "$stage.json.tmp" "$stage.json"
    hold=$(python3 -B - "$stage.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
t=d['timing']['corners']
for c,row in t.items():
    print(c,*(row[k]['slack_ns'] for k in ('setup','hold')),file=sys.stderr)
for key in ('clock_limits','register_limits'):
    print(key,d[key]['passed'],file=sys.stderr)
    if not d[key]['passed']:
        raise SystemExit('clock transition violation at '+key)
print('pass' if all(x['hold']['status']=='MET' for x in t.values()) else 'fail')
PY
)
    case "$stage" in
      drive|balance|trim|input_hold|handshake|ports|strengthen|critical|shorten|fanout|span|spatial|releaf|batch1|batch2|batch3)
        if [[ $hold == pass ]]; then
          if [[ -f compare_before_route ]]; then
            echo "Placement hold passed at $stage. Compare candidates before routing."
            exit 0
          fi
          next=route_global
        else
          case "$stage" in
            strengthen) echo "Review hold targets" >&2; exit 1 ;;
            balance|trim|ports|handshake|input_hold) echo "Review input delay counts" >&2; exit 1 ;;
            critical|shorten) next=batch3 ;;
            fanout|span) if [[ -e batch1.odb ]]; then next=batch2; else next=batch1; fi ;;
            drive|spatial|releaf) next=batch1 ;;
            batch1) next=batch2 ;;
            batch2) next=batch3 ;;
            batch3) echo "Placement hold still open. Inspect targets." >&2; exit 1 ;;
          esac
        fi ;;
      route_global) next=route_detail ;;
      extracted)
        python3 -B -c 'import json
if not json.load(open("extracted.json"))["timing"]["all_reported_paths_met"]:
    raise SystemExit("Extracted setup or hold still open")'
        echo "Reported extracted paths meet timing. Review remaining physical checks."
        exit 0 ;;
      *) exit 2 ;;
    esac
  fi
  if [[ -e $next.log || -e $next.odb ]]; then
    echo "Existing $next output. Inspect before resuming." >&2
    exit 1
  fi
  echo "Starting $next from $stage"
  bash "$here/run.sh" "$bits" "$next" "$stage" > "$next.console" 2>&1
  stage=$next
done

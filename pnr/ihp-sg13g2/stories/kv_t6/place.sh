#!/usr/bin/env bash
# Run in a fresh OUT. PARENT must be the placed CTS database for this plan.
set -euo pipefail
lib=$(cd "$(dirname "$0")" && pwd -P)
src=$(realpath "$lib/..")
: "${OUT:?}" "${PARENT:?}" "${PLAN:?}" "${MAP:?}" "${VIEWS:?}" "${CORNERS:?}" "${RTL_DIR:?}"
test ! -e "$OUT"
mkdir "$OUT";cd "$OUT"
export OUT=$PWD START=base STAGE=handshake BITS=10 THREADS=1
export SCRIPTS=$OUT/scripts
mkdir "$SCRIPTS"
cp "$src"/{flow,stages,clock,dump}.tcl "$SCRIPTS/"
cp "$lib/apply.tcl" "$SCRIPTS/input_hold.tcl"
cp "$PLAN"/{moves.tsv,plan.json} .
python3 -B - <<'PY'
from pathlib import Path
import hashlib,json
if hashlib.sha256(Path('moves.tsv').read_bytes()).hexdigest()!=json.load(open('plan.json'))['plan_sha256']:
    raise ValueError('wrong T6 moves')
PY
cp --reflink=auto "$PARENT/handshake.odb" base.odb
cp "$PARENT/floor.inputs.json" .
sha256sum base.odb moves.tsv >parent.sha256
python3 -B "$src/verify.py" --rtl "$RTL_DIR" --mapped "$MAP" --bits 10 --views "$VIEWS" --corners "$CORNERS" > handshake.inputs.json
cmp floor.inputs.json handshake.inputs.json
python3 -B "$src/path_groups.py" --physical "$MAP" "$SCRIPTS/groups.tcl"
"${OPENROAD:-openroad}" -no_init -threads 1 -exit "$SCRIPTS/flow.tcl" >handshake.log 2>&1
grep -Fxq T6_LEGAL handshake.log
grep -Fxq 'STORIES_STAGE_OK 10 handshake' handshake.log
python3 -B "$src/clock_limits.py" handshake.slew.tsv "$VIEWS" "$CORNERS" --bits 10 > handshake.limits.json
python3 -B "$src/endpoint_budget.py" "$OUT" handshake >handshake.endpoints.json
python3 -B "$src/clock_receipt.py" "$OUT" handshake "$VIEWS" "$CORNERS" >pre.json
bash "$src/run.sh" 10 pins handshake >pins.console 2>&1
cmp "$PARENT/handshake.pins.tsv" handshake.pins.tsv
sha256sum -c parent.sha256
python3 -B "$lib/placement.py" "$PARENT" "$OUT" "$VIEWS" "$CORNERS" >top_placement.json

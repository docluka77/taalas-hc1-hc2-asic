#!/bin/bash
set -euo pipefail
: "${VIEWS:?}" "${CORNERS:?}" "${PAIR_ODB:?path to t0/pdn.odb}" "${OUT:?fresh root}"
export SCRIPTS=$(cd "$(dirname "$0")" && pwd -P)
export VIEWS=$(realpath "$VIEWS") CORNERS=$(realpath "$CORNERS")
mkdir "$OUT"
root=$(realpath "$OUT")
for STAGE in seed0 seed1 seed2;do
   export STAGE OUT="$root/$STAGE"
   mkdir "$OUT"
   cp "$PAIR_ODB" "$OUT/pdn.odb"
   cp "$SCRIPTS/order.tcl" "$OUT/"
   (cd "$OUT"; "${OPENROAD:-openroad}" -no_init -threads 1 -exit order.tcl >run.log 2>&1)
done
python3 -B "$SCRIPTS/check_seed.py" "$root" >"$root/order.json"

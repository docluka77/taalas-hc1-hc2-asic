#!/usr/bin/env bash
# Check the original clock roots first, then compare all normalized signal nets.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
bits=${1:?8 or 10}
last=${2:?final checkpoint}
cd "${OUT:?}"
for checkpoint in repair retap "$last"; do
  bash "$here/run.sh" "$bits" pins "$checkpoint" > "$checkpoint.dump.log" 2>&1
done
ss=$CORNERS/sg13g2_stdcell_slow_1p08V_125C.lib
tt=$VIEWS/sg13g2_stdcell_typ_1p20V_25C.lib
ff=$CORNERS/sg13g2_stdcell_fast_1p32V_m40C.lib
python3 -B "$here/check_cts.py" repair.pins.tsv retap.pins.tsv "$ss" "$tt" "$ff" > retap.connectivity.json
python3 -B "$here/graph.py" "$tt" retap.pins.tsv "$last.pins.tsv" --cross-lib "$ss" --cross-lib "$ff" \
  --allow-identity-delays > "$last.connectivity.json"

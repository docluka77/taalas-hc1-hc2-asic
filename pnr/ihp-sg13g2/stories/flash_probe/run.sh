#!/usr/bin/env bash
set -euo pipefail
: "${VIEWS:?SG13G2 typical Liberty and LEF directory}"
: "${CORNERS:?SG13G2 slow and fast Liberty directory}"
: "${OUT:?new folder for the six separate trials}"
here=$(cd "$(dirname "$0")" && pwd -P)
export SCRIPTS=$(dirname "$here")
export VIEWS=$(realpath "$VIEWS") CORNERS=$(realpath "$CORNERS")
mkdir "$OUT"
root=$(realpath "$OUT")
for STAGE in baseline split bend pair triple trunk; do
    export STAGE OUT="$root/$STAGE"
    mkdir "$OUT"
    cp "$here"/{check.tcl,test.v} "$OUT/"
    (cd "$OUT" && "${OPENROAD:-openroad}" -no_init -threads 1 -exit check.tcl >run.log 2>&1)
done
python3 -B "$here/measure.py" "$root" >"$root/results.json"

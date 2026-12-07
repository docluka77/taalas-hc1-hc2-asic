#!/usr/bin/env bash
# Exercise the remaining parameter pairing and the default portable memory.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(realpath "$here/../../..")
views=$(realpath "$1")
mkdir "$2"
root=$(realpath "$2")
mapfile -t files < "$here/sources.f"
for name in serial10 portable8; do
    mkdir "$root/$name"
    cd "$root/$name"
    mkdir tmp
    export TMPDIR="$PWD/tmp" TMP="$PWD/tmp" TEMP="$PWD/tmp"
    args=()
    if [[ $name == serial10 ]]; then
        args+=(+define+STORIES_ROWS=1 +define+STORIES_BITS=10 +define+TAALAS_STORIES_SG13
               +define+FUNCTIONAL "+incdir+$views" "$views"/RM_IHPSG13_1P_{core_behavioral,core_behavioral_bm_bist,8192x32_c4,4096x16_c3_bm_bist}.v)
        python3 -B - "${args[@]:5}" <<'PY'
import hashlib, json, sys
from pathlib import Path
models={Path(p).name:hashlib.sha256(Path(p).read_bytes()).hexdigest() for p in sys.argv[1:]}
Path('hardware.json').write_text(json.dumps(dict(rows=1,head_bits=10,macro_models=models)))
PY
    else
        args+=(+define+STORIES_ROWS=4 +define+STORIES_BITS=8)
        echo '{"rows":4,"head_bits":8,"macro_models":{}}' > hardware.json
    fi
    vcs -full64 -sverilog -timescale=1ns/1ps -ntb_opts uvm-1.2 -cc "${VCS_CC:-gcc}" \
        -cpp "${VCS_CXX:-g++}" -top tb_stories -o "$PWD/simv" "${args[@]}" \
        "${files[@]/#/$repo/}" > compile.log 2>&1
    python3 -B "$here/generate.py" "$PWD" --prompt '' --tokens 32 --ignore-eos --out "$PWD/bos"
done

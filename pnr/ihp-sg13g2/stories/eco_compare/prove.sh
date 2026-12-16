#!/bin/bash
set -euo pipefail
test ! -e inputs.json
python3 -B "$(dirname "$0")/cut.py" "$@"
for v in split bend;do
 for kind in proof fault;do
    opt=-verify
    if test "$kind" = fault;then opt=-falsify;fi
    yosys -p "read_verilog ${v}_$kind.v; prep -top miter -flatten; check -assert; sat $opt -prove bad 0 -show-inputs -show-outputs" >"${v}_$kind.log"
    grep '^SAT proof finished' "${v}_$kind.log"
 done
done

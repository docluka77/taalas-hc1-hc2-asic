#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
base="read_slang --top check rtl_v3/taalas_hc1_layer_tile.sv formal/kv_clear/check.sv; prep -top check -flatten; async2sync; memory_map; opt; check -assert"
sat="sat -seq 11 -set rst_n 1 -set-at 1 rst_n 0 -show-ports"
yosys -m slang -p "$base; $sat -verify -prove bad 0; $sat -falsify -prove hit 0"
# The first sample captures the expected update. Prove all second-sample
# outputs and state for arbitrary initial state, requests, stalls and watch.
for n in 8 16 32 64; do
  echo "Universal round-robin transition N=$n"
  yosys -m slang -p "read_slang --top step -G N=$n rtl_v3/taalas_hc1_layer_tile.sv formal/kv_clear/step.sv; prep -top step -flatten; async2sync; memory_map; opt; check -assert; sat -seq 2 -set rst_n 1 -prove-skip 1 -prove bad 0 -verify -show-ports"
done

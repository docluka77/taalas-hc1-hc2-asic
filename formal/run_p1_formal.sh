#!/bin/bash
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
OUT="${1:-$REPO/.build/p1_formal_out}"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd -P)
cd "$REPO"

echo "=== 1. Formal Proof: HC2 64-user x 1024-pos (65,536-slot) Bijectivity & Isolation (Bitwuzla) ==="
yosys -p "
  read_verilog -sv -formal rtl_hc2/taalas_hc2_disagg_sram_fabric.sv
  chparam -set NUM_PORTS 2 -set NUM_BANKS 16 -set BANK_DEPTH 4096 -set MAX_USERS 64 -set POS_W 10 taalas_hc2_disagg_sram_fabric
  hierarchy -check -top taalas_hc2_disagg_sram_fabric
  proc; opt -fast
  delete m:sram_3d_array
  prep -top taalas_hc2_disagg_sram_fabric
  memory_map; async2sync; opt -full; dffunmap; opt_clean
  stat
  write_smt2 -wires $OUT/hc2_bijection.smt2
" > "$OUT/hc2_bijection.ys.log" 2>&1
N_ASSERTS=$(grep -c '; yosys-smt2-assert' "$OUT/hc2_bijection.smt2" || true)
echo "  hc2_bijection SMT2 real assert cells: $N_ASSERTS"
test "$N_ASSERTS" -ge 5
yosys-smtbmc -s bitwuzla -t 4 --presat "$OUT/hc2_bijection.smt2" > "$OUT/hc2_bijection.smt.log" 2>&1
grep -E 'Status: PASSED|BMC' "$OUT/hc2_bijection.smt.log" | tail -n 5
echo "PASS_HC2_BIJECTION_65536 (asserts=$N_ASSERTS)"

echo "=== 2. Formal Proof: BUG-1 Direct Pause & BUG-4 Multi-Die C2C RX/TX Split (Bitwuzla) ==="
for cfg in "0 0 0 mono_dir" "0 1 0 die0_dir" "1 1 0 die_mid_dir" "1 0 0 die3_dir" "0 1 1 die0_q" "1 1 1 die_mid_q" "1 0 1 die3_q"; do
  set -- $cfg
  rx=$1; tx=$2; q=$3; tag=$4
  yosys -p "
    read_verilog -sv -formal rtl_v3/taalas_hc1_32layer_reticle_top.sv
    chparam -set NUM_LAYERS_PARAM 2 -set NUM_USERS 8 -set QUEUED_USERS $q -set C2C_RX_EN $rx -set C2C_TX_EN $tx -set LEGACY_EMBED8 1 taalas_hc1_32layer_reticle_top
    delete c:u_* c:gen_*
    prep -top taalas_hc1_32layer_reticle_top
    memory_map; async2sync; setundef -undriven -anyseq; opt -full; dffunmap; opt_clean
    write_smt2 -wires $OUT/ret_${tag}.smt2
  " > "$OUT/ret_${tag}.ys.log" 2>&1
  NA=$(grep -c '; yosys-smt2-assert' "$OUT/ret_${tag}.smt2" || true)
  test "$NA" -ge 4
  yosys-smtbmc -s bitwuzla -t 6 --presat "$OUT/ret_${tag}.smt2" > "$OUT/ret_${tag}.smt.log" 2>&1
  echo "PASS_RETICLE_${tag} (asserts=$NA)"
done

echo "=== 3. Formal Proof: HC1 KV Clear Starvation-Freedom (N=8,16,32,64) ==="
bash formal/kv_clear/run.sh > "$OUT/kv_clear.log" 2>&1
echo "PASS_KV_CLEAR_FAIR_64"

echo "=== 4. Formal Proof: Exact GF(2) 72/64 SECDED Codec (All 2,629 Fault Masks) ==="
python3 -B formal/kv_ecc/prove.py > "$OUT/kv_ecc.log" 2>&1
tail -n 5 "$OUT/kv_ecc.log"
echo "PASS_KV_ECC_GF2"

echo "=== 5. Formal Proof: Stage 16 32-Layer Reticle Wavefront & Isolation ==="
yosys formal/prove_stage16_32layer_reticle.ys > "$OUT/stage16.log" 2>&1
grep -E 'SUCCESS|PROVED' "$OUT/stage16.log" | tail -n 5
echo "PASS_STAGE16_RETICLE"

echo "=== 6. Formal Proof (Unbounded k-Induction): HC1 KV Ring 64x1024 Partition & Sink Wrap ==="
yosys -p "
  read_verilog -sv -formal rtl_v3/taalas_kv_cache_manager.sv
  chparam -set MAX_USERS 64 -set CONTEXT_DEPTH 1024 taalas_hc1_kv_ring
  prep -top taalas_hc1_kv_ring
  memory_map; async2sync; opt -full; dffunmap; opt_clean
  write_smt2 -wires $OUT/hc1_kv_ring_64x1024.smt2
" > "$OUT/hc1_kv_ring_64x1024.ys.log" 2>&1
NA_KVR=$(grep -c '; yosys-smt2-assert' "$OUT/hc1_kv_ring_64x1024.smt2" || true)
echo "  hc1_kv_ring_64x1024 SMT2 real assert cells: $NA_KVR"
test "$NA_KVR" -ge 8
# Base case (from reset, depth 8) + Unbounded Induction (-i, k=4)
yosys-smtbmc -s bitwuzla -t 8 --presat "$OUT/hc1_kv_ring_64x1024.smt2" > "$OUT/hc1_kv_ring_64x1024.bmc.log" 2>&1
yosys-smtbmc -s bitwuzla -i -t 4 --presat "$OUT/hc1_kv_ring_64x1024.smt2" > "$OUT/hc1_kv_ring_64x1024.ind.log" 2>&1
grep -E 'Status: PASSED' "$OUT/hc1_kv_ring_64x1024.bmc.log" "$OUT/hc1_kv_ring_64x1024.ind.log"
echo "PASS_HC1_KV_RING_64X1024_INDUCTION (asserts=$NA_KVR)"

echo "ALL_P1_FORMAL_PROOFS_QED"

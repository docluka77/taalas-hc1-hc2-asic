# Tagged 64-user C2C retirement on eight or 32 layers

Both suites instantiate `taalas_hc1_32layer_reticle_top` with KV pipelining,
64 users and 1024 physical positions per slot. The eight-layer build runs
layers 8 through 15. The full-reticle build runs layers 0 through 31.
Both use the C2C partition interface. They start at accepted activation
flits and stop at the final transmitted activation flit. The embedding
lookup, LM head and sampling interface are outside this contract.

## Workload and checks

The generator permutes all 64 slots at each position. Each layer has an
independent fixed-point attention history for each slot. It consumes the
payload actually representable across a layer boundary. The checker
uses the ingress handshake and compares per-layer QKV, RoPE, physical
row and bank, K/V history and last beat, Flash Decode and final layer
result. It checks the complete outgoing flit and position, including the
destination, slot, header CRC, sequence per slot and payload. It also
requires stability under backpressure and a clean drain after the final
retirement.

Each accepted token is timed from ingress to egress. The deadline is
`(2 * layers + 4) * (1024 + 600)` clocks for the deterministic consumer
pause schedule. It is a regression bound. An indefinitely stalled consumer
cannot guarantee a finite deadline. A valid receipt needs every layer's
token count, history-pair count and highest physical row, and positive
backpressure activity. The timing totals are checked against token count,
minimum age and maximum age. Historical eight-layer logs without timing
are identified by `latency_measured=false`. A 32-layer report must have
timing evidence.

| Context per user | Retirements | Pairs per layer | Pairs across 8 | Pairs across 32 | Highest row |
| --- | ---: | ---: | ---: | ---: | ---: |
| 4 | 256 | 640 | 5120 | 20480 | 64515 |
| 1024 | 65536 | 33587200 | 268697600 | 1074790400 | 65535 |

These are required counts. Only final receipts and passing runner status
are evidence of completion. Reference generation progress is independent
of DUT execution progress.

## Reproduction

Use VCS/UVM 1.2, the repository fixed-point model dependencies and the
IHP SG13G2 functional SRAM views. Set VIEWS to the view directory and
OUT to a new run directory. The commands below run serially.

```sh
export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 NUMEXPR_NUM_THREADS=1
for depth in 8 32; do
  suite="partition${depth}_users64"
  python3 -B uvm_tb/vcs/run.py "$suite" --kv-sg13 "$VIEWS" --jobs 1 --partition-positions 4 --out "$OUT/short$depth" || exit 1
done
python3 -B uvm_tb/vcs/partition_fault_probes.py "$OUT/short32/partition32_users64" "$OUT/probes" || exit 1
for depth in 8 32; do
  python3 -B uvm_tb/vcs/run.py "partition${depth}_users64" --kv-sg13 "$VIEWS" --jobs 1 --out "$OUT/full$depth" || exit 1
done
```

The four-position SG13 runs retired all 256 inputs in each build. The
eight-layer run took 19141 clocks, reached 15 in flight and a maximum
age of 1140 clocks. The 32-layer run took 20733 clocks, reached 62 in
flight and a maximum age of 4504 clocks. These counts exclude neither
the deliberate link stalls nor the end-of-run drain.

The fault probes copy only small test fixtures into a fresh directory
and reuse the passing binary. All three select the last request, slot 56
and position 3. A change to the ingress LSB disappears at the first
normalization but propagates through the residual to the first tile
output. A changed final-layer key reference must fail at the K/V beat.
A changed expected destination bit must fail at egress. These mutations
test observability and do not model physical memory upsets.

## Read-only audit of an existing run

`partition_audit.py` defaults to the full 1024 positions per user. Supply
the suite build directory, including its final partition name. Use the PID
of the actual simv process when inspecting open reference files. Omit
`--pid` for offline checks. A wrapper that saves the numeric runner exit
code can pass the path with `--exit-file` to require that evidence too.

```sh
python3 -B uvm_tb/vcs/partition_audit.py "$OUT/full32/partition32_users64" --pid "$SIM_PID" --exit-file "$EXIT_FILE"
python3 -B uvm_tb/vcs/test_partition_audit.py "$OUT/short8/partition8_users64" "$OUT/short32/partition32_users64"
```

Exit 10 means the evidence is incomplete. Exit 2 flags inconsistent
evidence, missing inputs or an invalid process. Only exit 0 certifies
the requested workload. The audit checks the SG13 manifest entries,
simulated mode, run-specific result path, UVM summary, monotone progress,
per-layer SRAM reads, K/V beats and physical rows, final counts and the
JSON receipt. Legacy eight-layer runs can lack timing data and will
explicitly report that absence. A four-position run requires
`--positions 4` and cannot certify the default length.

One logged checkpoint corresponds to 4096 actual C2C retirements.
Reference file offsets include simulator buffering. They can help locate
a stalled layer before the next checkpoint and never increase the
retirement count. Each completed 1024-position layer must have checked
33,587,200 K/V pairs. The corruption tests copy only small logs and
metadata to a temporary directory. They include duplicate cadence
records, omitted layers, wrong beat counts, stale paths, inconsistent
timing and nonzero exit status.

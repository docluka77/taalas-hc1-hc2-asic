# KV clear ordering and ECC review

## Contract and failure

The four-layer HC1 instantiates an eight-slot `taalas_kv_clear_fence` in
`rtl_v3/taalas_hc1_chip_top.sv`. The reticle in
`rtl_v3/taalas_hc1_32layer_reticle_top.sv` uses NUM_USERS and two request
sources. Both stop admission during a clear. The fence relies on the caller
to drain tiles, links, embedding, final normalization and output before
asserting pipeline_idle_i. A slot select is broadcast to the layers when
clear_o pulses. No per-layer speculative clear is permitted.

Old priority selected the lowest pending ID every time. Queue 0 and 7,
then re-request 0 on every idle edge. Slot 7 can wait forever. A SAT witness
on the old implementation also exceeded eight opportunities. The new
arbiter starts just past the last actual grant and wraps to zero. Requests
are coalesced per ID. Reissuing an ID on its grant edge keeps it pending.

For N in 8, 16, 32 and 64, define rank as the circular distance from start
to an arbitrary pending ID. At each idle edge the granted ID has rank no
larger than that ID. If the watched ID is not granted, its rank drops by
at least one and it remains pending. Busy cycles leave the pointer alone.
This bounds service by N idle opportunities after registration. The bound
does not impose a deadline on a stalled pipeline or a host that continuously
asserts clear. The latter can keep busy high and block token admission.

## Reproduction

From the repository root with Yosys + slang, Python 3 and VCS/UVM 1.2,
set OUT to a fresh writable run root and use one job per command.

```bash
bash formal/kv_clear/run.sh
python3 -B formal/kv_ecc/prove.py
python3 -B uvm_tb/vcs/stories_rtl/prove_flash_first.py "$OUT/first"
python3 -B uvm_tb/vcs/stories_rtl/prove_flash_pair.py "$OUT/pair"
python3 -B uvm_tb/vcs/run.py kv_clear_fair --jobs 1 --out "$OUT/fair"
python3 -B uvm_tb/vcs/run.py hc1_host_samples reticle_host_samples hc2_host_replay --jobs 1 --out "$OUT/top"
python3 -B uvm_tb/vcs/run.py hc1_kv_ded reticle_kv_ded --kv-pipeline --jobs 1 --out "$OUT/ded"
python3 -B uvm_tb/vcs/run.py hc1_torch_stages reticle_torch_stages --jobs 1 --out "$OUT/stages"
```

The first SAT job checks 11 samples including reset for eight slots.
The cover command uses `-falsify -prove hit 0` deliberately. Its model is a
witness to service on the eighth opportunity. The four transition proofs
start from arbitrary pending sets and pointers with reset inactive. Each
compares the state update and checks the order against an arbitrary watched
slot. The 64-slot UVM test fills all IDs, keeps 0 asserted, randomizes 4,096
cycles, then drains. Seeds 19301 and 19302 observed 2,132 and 2,163 grants.

## ECC evidence and limits

The proof consumes a Yosys netlist of the actual 72/64 encoder and decoder
used by both banks of taalas_kv_pair_sram. An exact GF(2) evaluator tracks
all 64 symbolic coefficients and a bit-parallel constant for each of 2,629
fault masks. It rejects unsupported or nonlinear operations. It checks the
two status bits for every case and the recovered data for clean and single
errors. Temporary mutations removing data correction and disabling DED
failed at the expected checks. The paired SRAM subsequently zeros **both**
words on DED. Error retirement, per-slot quarantine and recovery require
the separate HC1 and reticle simulations.

The Flash proofs compare the first quotient pair and seven subsequent
pair positions with the arithmetic reference. The codec proof covers
one word and does not prove SRAM macro behavior, multibit faults above
weight two, or the entire chip. The 64-slot fence stress and the full
pipeline tests use separate configurations.

## Integration checks

HC1 and the reticle exercised DED at layers 0/2/3 and 0/16/31 respectively.
Each case retired 23 tokens, including two error reports and two recoveries.
The three HC2 link modes each accepted and retired 288 tokens with all
eight MAC lanes checked. Injected-link modes logged 21 and 41 replays.

For HC1 and the 32-layer reticle, the short stage campaign uses 16 serial
tokens and eight feedback tokens per depth. It checks 13,824 RoPE and
55,296 Flash output lanes. Fixed-point mismatches and out-of-bound
PyTorch comparisons were both zero. The largest differences from rounded
floating-point references were three and one output codes respectively.
Maximum observed history was 16 positions. These checks do not constitute
a new 64-user, 1,024-position campaign or a Stories260K model regression.

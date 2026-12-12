# HC1 layer and HC2 multi-die VCS/UVM regression

[Dependent 32-layer decode, vocabulary projection, quantization and HC2 timing](../../docs/official_benchmark_comparison.md)
includes commands and measurement boundaries. Use `reticle_bench` for the
long single-user loop, `reticle_sweep` for concurrency and ID aliasing,
`scaled_argmax` and `vocab_stream` for pipeline edge cases, and
`llama_projection` and `vocab_four` for the full matrix dimensions.


[Eight-user throughput, feedback and FIFO backpressure tests](../../synth/hc1_datapath/online_softmax.md). This report identifies the measured RTL revisions, test traffic and synthesis boundaries.

The golden models derive per-layer outputs, interlayer flits and sampled tokens from input tokens and the design's fixed coefficient layout. The runner generates the vectors in its output directory. HC1 and the reticle tests compare each 256-bit layer result and each 128-bit flit, then check the host FIFO. The reticle additionally checks the retired user and token position. The context suites cover interleaved users and sequential positions for one user. The embedding suites cover all 256 input ROM addresses in batches of sixteen.

HC2 sends the same 288 inputs through a clean cluster, first-link replay and last-link replay. The post-run check compares accepted inputs, both lanes of each of the four dies, and retired outputs across all three runs. Eight additional controls perturb one lane's expected FP32 result at a time. Passing a vector comparison establishes equality for the applied stimulus. In the audited 256-address sweep, bit 63 of reticle layers 25 through 31 held one value.

Run from the repository root with Synopsys VCS and its bundled UVM 1.2 configured on PATH, a working simulator license, compatible C/C++ compilers, and Python 3.7 or later. The launcher accepts an unused output directory. Set VCS_CC and VCS_CXX when your simulator needs explicit compiler paths. Each suite keeps its compile log and a simulation log for each seed. The top-level results.tsv records the outcome of each case. An expected fault must trigger its named UVM checker. The optional --coverage flag collects separate VCS databases for each case.

```bash
python3 -B uvm_tb/vcs/run.py hc1_host_samples reticle_host_samples hc2_host_replay --out build/vcs_directed --jobs 2
python3 -B uvm_tb/vcs/run.py hc1_embeddings reticle_embeddings --out build/vcs_extended --jobs 2 --coverage
```

## Operator regressions

`group_dequant_modes` compares the 16-channel dequantizer with a Python integer model through 520 cycles. It checks result validity at each clock, all 16 rounded values, all 16 raw accumulator slices and the shared saturation flag at each group completion. Half-integer ties switch rounding mode in flight. Subsequent groups vary zero-point width, signed scales, LoRA, stalls and saturation.

`hc2_mx_scale_space` runs the 32-element, eight-lane MAC configuration. A Python oracle decodes E2M1 values, computes exact binary dot products and converts the scaled values to IEEE binary32 with `struct.pack`. The 8,192 blocks sweep all 65,536 pairs of raw E8M0 scale bytes across the eight lanes. The suite checks integer dots, combined exponents, NaN flags and binary32 results, including cancellation, signed underflow and overflow. Its negative case corrupts one expected bit of lane seven.

```sh
python3 -B uvm_tb/vcs/run.py group_dequant_modes hc2_mx_scale_space --out build/operator_checks
```

## External operator library regression

The CPU oracle runs PyTorch 2.4.1 functional RMSNorm in float64 and checks the Q16.16 floor mean of squares plus epsilon exactly at the DUT. Two instantiated engines process 48 or 64 signed Q8.8 channels in 16-lane chunks with input bubbles. Stimuli include small values, signed extrema, fixed patterns, random amplitudes, four epsilons and signed external gamma.

For every completed chunk the UVM checker verifies chunk framing, the reciprocal gain within one code of the clipped software floor, and each output bit given the validated gain. A separate comparison to the full floating-point PyTorch result uses the explicit bound for integer-mean truncation, reciprocal quantization and the two rounding stages. These dimensions are multiples of the hardware vector width.

The tested Python dependencies are listed in `uvm_tb/vcs/torch_rmsnorm/requirements.txt`. The following example runs three reproducible batches from the repository root. Each batch uses two different CPU seeds. Use an unused output directory for each run. The build directory retains the generated vectors and software seed/version receipt alongside the VCS logs.

```sh
set -e
for seed in 41021 41023 41025; do
  OPLIB_SEED="$seed" python3 -B uvm_tb/vcs/run.py torch_rmsnorm --out "build/torch_rmsnorm-$seed" --jobs 1
done
```

The companion `torch_mxfp4` suite checks the full-sized HC2 eight-lane, 32-element MAC. For each software seed, PyTorch independently decodes the E2M1 nibbles, evaluates batched matrix products in float64, applies their combined binary exponent in float64, and converts the result to binary32. The checker compares the integer dots, unbiased exponents, all FP32 bits and reserved-scale NaN flags over all 65,536 ordered scale-byte combinations. It uses the same VCS checker as the pure-Python MAC regression. Pass both suite names to run.py to verify normalization and the MAC in one invocation.

### HC1 rotary embedding and Flash Decode

Run the integrated suites with CPU PyTorch installed in the Python environment
used by the VCS runner. Use a fresh output directory for each invocation.

```sh
python3 -B uvm_tb/vcs/run.py hc1_torch_stages reticle_torch_stages torch_rope_stream torch_flash_stream --out /path/to/new-run --jobs 2
```

The integrated tests drive the 4-layer HC1 and the 32-layer reticle through
their host ports. Each generated tile records its own M8/M9 input transactions.
CPU PyTorch calculates RoPE with complex rotation and attention with a float64
dot product, softmax and weighted sum. A second oracle computes the native
fixed-point encoding and uses integer division for final normalization. VCS
replays the same host stimulus, comparing every 16-bit stage output against
both references. The fixed-point result must match exactly. The mathematical
comparison accounts for the sine interpolation error and quantized softmax
weights. For equal weights the final average uses nearest rounding with ties
toward positive infinity. The score and denominator monitor ports saturate
independently of the internal accumulator.

Each case writes its per-layer measurements to `torch-lanes.json`. The suite
also writes `torch-results.tsv` for the clean replay and deliberate one-bit
scoreboard mutations at the final physical layer. Sixteen serial tokens and
eight generated feedback tokens exercise multistep KV histories. The tile
drives four copies of the same query. The streaming Flash test also drives
four distinct query heads, consecutive sequences, input bubbles, scores
outside the monitor range and 65- and 513-token equal-weight contexts. The
streaming RoPE test covers all 32 base-frequency pairs, positions through
131071, query/key tags, bypass and signed extreme inputs. The integrated
traces use the default HC1 frequency mode.

For the default serial and feedback vectors (VCS seeds 3117 and 3153), HC1
checks 1,536 RoPE and 6,144 Flash results, and the reticle checks 12,288 and
49,152 respectively. Both configurations matched every fixed-point result.
The maximum observed differences from the float64 oracle were 3 output codes
for RoPE and 1 for Flash Decode.

### HC1 KV SRAM and ECC

The HC1 and reticle tiles stream a corrected K/V pair from two synchronous
SRAM banks at one row per cycle. The ring controller holds per-slot length
and write position. Each bank contains an exact number of logical rows and
stores a 72-bit SECDED codeword per row. LoRA DMA writes the separate overlay
store.

```sh
python3 -B uvm_tb/vcs/run.py kv_pair_sram hc1_kv_sram --out /path/to/new-run --jobs 2
```

The bank test uses three slots with seven positions per slot. It checks
both wrap and slot clear, response cadence, lane dequantization, reset
with retained SRAM contents, all 144 individual codeword-bit faults, and
all 5,112 two-bit faults within one bank. An uncorrectable bank word zeros
both members of its pair and increments the DED row counter at CSR
offset `0x38`.

The real HC1 test injects one correctable data fault into K and one parity
fault into V while the LoRA overlay receives a DMA write. All four layers,
Flash inputs and outputs, and host outputs must still match, and the
corrected-row count must increase. Two negative tests replace a different
physical key or value with an ECC-valid word. Both must reach the independent
Flash input scoreboard and fail with `LONG_KV`.

### Registered KV boundary and IHP SRAM at top level

Pass `--kv-pipeline` to verify the ECC-to-Flash register on HC1 or reticle
long-context and interleaved traffic, the 8-, 16-, 32- and 64-user reticle
tests, or the two DED injection suites. These runs use the inferred bank
unless `--kv-sg13 VIEW_DIR` is selected. That flag enables the pipeline
and compiles the official IHP functional SRAM models against the actual
top-level bank adapter. Supply the four IHP macro model files in a single
directory. The runner selects the two named memory views and their two
shared behavioral cores, and records the SHA-256 of each in `kv_mode.json`.

```sh
python3 -B uvm_tb/vcs/run.py hc1_kv_ded reticle_kv_ded --kv-pipeline --out /path/to/new-ded-run
python3 -B uvm_tb/vcs/run.py hc1_long_context reticle_long_context users64 \
  --kv-sg13 /path/to/ihp-functional-views --out /path/to/new-macro-run
```

Each layer checks exact SRAM read-response cadence and the one-cycle
boundary from the SRAM response to the Flash valid input. The existing
integer references still check the payload and layer results. A pass
requires a complete per-layer cadence receipt with equal accepted SRAM
reads and Flash beats. The original HC1 and reticle DED suites use
the logical bank. The [64-user recovery test](reticle_recovery64/README.md)
also supports direct injection inside the SG13G2 functional data macro.

### Uncorrectable KV ECC retirement and slot recovery

A layer that sees a DED quarantines the affected slot and drains its active
Flash sequence. It forwards a CRC-protected DED single flit. Downstream
layers propagate the error, quarantine that slot locally, and skip KV writes
for the failed request. Later requests for the same slot receive failed
retirements at the first quarantined layer. The DED row counter measures
physical read failures, so one bad row can produce several failed tokens.

The sampled-token pulse carries `sampled_ecc_ded_o`, the user slot and the
12-bit token position. A failed retirement uses a zero placeholder on the
sampled-token data port. The AXI egress read at `0x24` uses this layout for a
failed retirement:

| Bits | Meaning |
| --- | --- |
| 31 | Uncorrectable KV ECC or quarantined slot |
| 25:20 | Full user slot, including on eight-slot HC1 |
| 11:0 | Failed token position |
| 30:26, 19:12 | Zero |

When bit 31 is clear, the original sample encoding applies. An empty egress
FIFO still reads as zero.

To recover, select the slot in `USER_SLOT_CFG` at `0x0c` and write bit 16, or
pulse the reticle's native slot clear command. `CHIP_STATUS[10]` at `0x08` and
`kv_clear_busy_o` indicate a pending clear. Keep draining the egress FIFO
while waiting. The pipeline finishes already dispatched work, pauses new
dispatch, then clears just the selected slot in every layer. The reticle
restarts its automatic token position for that slot; an HC1 host supplies
position zero. Queued requests remain in their FIFOs. Software should
enqueue recovered work with the restarted positions.

```sh
python3 -B uvm_tb/vcs/run.py hc1_kv_ded reticle_kv_ded --out /path/to/new-run --jobs 2
```

These tests corrupt a physical key or value codeword in the first, middle,
or last layer. They fill the 16-entry host FIFO, check stable error metadata
under AXI read backpressure, then queue a recovery request behind a clear
while another user finishes. They compare the other user's flits and 256-bit
layer outputs, and check two successful requests in the restored slot.
The reticle tests use slot 63 and cover both CSR and native clear.

### 513-token HC1 and reticle regression

The two production top modules default to 1,024 KV entries per user. Set
`KV_CONTEXT_DEPTH` on a top instance to select another retained window. The
layer tile's standalone default remains 32. The KV ring controller uses a
dense slot-by-position address for both banks, including non-power-of-two
capacities.

```sh
python3 -B uvm_tb/vcs/run.py hc1_long_context reticle_long_context --out /path/to/new-run --jobs 1
```

The host submits 513 consecutive tokens to slot 7 without a context reset.
Every physical layer checks RoPE position and input, 16 rotary outputs, all
four query heads, every historical key and value in order, last/step
signaling, 64 Flash outputs and the per-bank SRAM row for every command.
The fixed-point and float64 PyTorch expectations are generated from the host
stimulus before simulation. A separate checker counts the expected 131,841
KV beats per layer and requires a complete set of layer reports. The regular
layer, interconnect, sampler and host FIFO checks stay active. Per-layer
counts and peak mathematical errors are in `long-context.json` in each suite
directory. Each output must match the fixed-point code exactly.

The input is a deterministic host token stream. Each token uses the full
history accumulated since the first request. For the float64 Flash comparison,
PyTorch evaluates softmax on the quantized operands predicted from that stream.
The four hardware query heads receive the same query. The lane counts include
all four outputs. The SRAM check observes the physical command address and
bank. The functional K/V data check observes the stream into Flash Decode.

| Top | Layers | RoPE lanes | Flash lanes | K/V beats | Peak absolute error in output codes (RoPE / Flash) |
| --- | ---: | ---: | ---: | ---: | ---: |
| HC1 | 4 | 32,832 | 131,328 | 527,364 | 4 / 2 |
| Reticle | 32 | 262,656 | 1,050,624 | 4,218,912 | 4 / 3 |

Both runs matched the fixed-point model bit for bit. The HC1 post-check
flips bit 0 of the final expected rotary value at layer 3, token index 512,
lane 15. It requires a UVM failure at that location. See
`late_bit_negative/verdict.txt` alongside the positive results.

To cross-check the optimized integer vector generator, run
`python3 -B uvm_tb/vcs/check_long_reference.py /path/to/new-run`.
It rebuilds K/V from each layer input and replays the scalar update and
rounding for every historical beat. All 295,488 independent attention
lanes matched across both tops before the four-way broadcast.

The full VCS/UVM run with these suites covered 17 manifests and 72 entries.
All 61 positive cases passed. All 11 deliberate faults hit their named
checkers. Post-run checks added four clean PyTorch replays, eight short
mutations and the final-token mutation. To repeat the full run in Bash
from the repository root, with the same numerical library thread limits,

```bash
export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 NUMEXPR_NUM_THREADS=1
suites=()
for manifest in uvm_tb/vcs/*/tests.tsv; do
    suite=${manifest%/*}
    suites+=("${suite##*/}")
done
python3 -B uvm_tb/vcs/run.py "${suites[@]}" --out /path/to/new-full-run --jobs 2
python3 -B uvm_tb/vcs/check_long_reference.py /path/to/new-full-run
```

### Flash normalization pipeline

`flash_pipeline` checks the ten-cycle last-to-result latency, step timing,
output retention, consecutive sequences and reset with all stages occupied.
The scoreboard divides signed accumulators with integer floor correction.
A separate set of 2,807 full-width ratios checks rounding, saturation and
the denominator's highest bit. A 131,072-beat sequence reaches denominator
2^32. For a cycle-aligned comparison against the earlier reciprocal RTL,
see the [paired VCS and synthesis instructions](../../synth/hc1_datapath/flash_pipeline.md).

The runner checks native simulator failures in addition to UVM counts,
including assertions in expected-fault runs and post-run replay logs.
HC1 and reticle handshake assertions sample on the consuming clock edge.
HC2 drives deterministic idle values when its hop FIFO is empty.

The [operator synthesis comparison](../../synth/hc1_datapath/README.md)
reports mapped area and setup timing for the two arithmetic revisions.

### Eight-layer digital C2C partition

The middle partition starts at global layer 8 and exercises the official
SG13G2 SRAM models with 64 independent histories of 1,024 positions each.
The driver checks positions under C2C backpressure. The layer scoreboards
match physical rows, every retained K/V pair, RoPE, Flash and each
256-bit layer result using an independent fixed-point model. Run it with
the model directories on `PYTHONPATH` as for the long-context suites.

```sh
PYTHONPATH="$PWD/golden_model" python3 -B uvm_tb/vcs/run.py partition8_users64 \
  --kv-sg13 "$VIEWS" --out "$RUN/partition8"
```

Use `--partition-positions 4` for a short hardware bring-up run. The full
target is 65,536 accepted and 65,536 retired flits, with 33,587,200 checked
K/V pairs **per layer** and row 65,535 reached in each layer. The runner
stores the per-layer counters in the simulator log.

# Pipelined Stories260K with four parallel KV groups

This [single-stream decoder](../rtl_v3/taalas_stories260k_top.sv) runs the five-layer Stories260K checkpoint through embedding, Transformer blocks, a 512-way vocabulary head and greedy feedback. It retains the [weight image and host interface](../uvm_tb/vcs/stories_rtl/README.md) from the [four-row baseline](stories_parallel.md). Both revisions use the same four MAC rows, model files, validation targets and IHP SG13G2 views. The [receipt](benchmark_data/stories_pipeline.json) records source hashes, per-case evidence and timing. This experiment covers one 512-position sequence at a time.

## Projection issue and retirement

The synchronous scale read starts on the final accumulation beat. Three valid bits track the selected sum and scale, their signed product and the rounded, saturated output. Row tags follow the data. The controller can start the next dot group while earlier results retire. It holds the matrix and layer until the final tagged row is accepted. A blocked logit freezes every pending scale stage. Reset drops their valid bits.

The UVM monitor maintains its own FIFO of layer, matrix, row and expected result. It checks each synchronous scale response against the loaded image, recomputes the product at 80 bits, checks signed 64-bit range and compares the retired result. This check complements the independent checkpoint replay. The replay also detects incorrect dot sums and weight selection.

The old slow corner had failing paths outside the rescaler. The new top registers MAC operands, separates the final variance addition, aligns gain reads with the corresponding RMSNorm lane, pipelines the RoPE products and schedules the SiLU table read ahead of its matching up lane. Pipeline drains preserve the last lane and the existing integer rounding points.

## Parallel KV and Flash Decode

Each group stores five layers × 512 positions × 256 bits in a separate single-port bank. All four groups append together and read the same position together. This delivers 1,024 KV bits per scan cycle. The logical capacity stays 320 KiB. The physical banks use 64 narrow macros with 512 KiB of installed capacity. The common address and layer are checked on issue. The monitor checks all four returned words against their own ordered histories and requires simultaneous Flash completions.

Four [Flash instances](../rtl_v3/taalas_flash_decode_attention.sv) each handle two query heads. Registered score partials isolate the SRAM read. The single-sequence option updates the denominator on the numerator edge, keeping the exponential out of its multiply path. Each lane reuses a pair of quotient decisions for seven more cycles after the first pair. The next sequence must wait for the result. Existing clients default to the original streaming mode, which accepts overlapping normalizations.

The SAT harness extracts both quotient functions from the RTL. For each of seven steps after the common first pair, it proves equality of the selected remainder and the two appended quotient bits for arbitrary 50-bit remainders, 33-bit denominators and 16-bit prefixes. This is a combinational arithmetic proof. Simulation checks sequence control and cycle alignment.

The differential simulation compares output validity, attention lanes, final maxima and denominators on the same cycle against the streaming implementation. It includes random gaps, signed half ties, extreme values, lengths 1, 2, 511 and 512, and ten resets during drain. The original Flash UVM pipeline suite and both PyTorch stream seeds also run.

## Results

The 20 ns results below use pre-layout timing. The subsequent [full-top OpenROAD runs](../pnr/ihp-sg13g2/stories/README.md) expose setup violations with placement wire estimates. Treat the 50 MHz throughput as conditional.

### Functional regression

VCS-MX O-2018.09-SP2 and UVM 1.2 ran both four-row configurations with vendor SRAM models. Each precision covers four suites and an additional BOS-only run. Together they check 5,504 positions, 27,520 layer outputs, 34,278,912 intermediate lanes, 12,281,800 KV group reads and 2,818,048 signed logits. The counts include repeated values and transactions. Each main suite set also sweeps all embedding IDs, tests invalid requests and reset, and compares ordered and shuffled image programming. The stalled request holds each of the 512 logit IDs for at least 17 cycles. The original output order and values must survive these holds. Each precision rejects all twelve deliberate trace corruptions.

The independent fixed-point decoder reads the original checkpoint and requires exact signed equality. The PyTorch reference evaluates floating-point error on the same histories and generates independent greedy continuations. The cross-revision check verifies old trace hashes against the published receipt, removes timestamps and preserves order within each stage and group stream. This allows four appends followed by four results to match the old alternating append/result order. Every checked value, winner, feedback ID and cumulative KV count matches the corresponding previous precision.

Two extra 32-position checks cover one-row INT10 with macros and four-row INT8 with inferred memory. The first 16,384 logits and generated IDs agree with their full runs. The mapped boundary wrappers pass 16,914 functional checks against bare vendor memory and a shadow array. These extra checks are outside the totals above.

### Measured throughput

The [per-position CSV](benchmark_data/stories_pipeline_cycles.csv) contains all 511 dependent BOS intervals for both revisions and both precisions. Without backpressure, an interval ending at zero-based position p takes 12,142 + 5p cycles. The previous engine took 12,135 + 20p. Four-way scanning saves 15 cycles per position across five layers. The other pipeline changes add a net seven cycles to the intercept. Both widths have identical cadence.

| Workload | Old cycles | New cycles | Same-clock speedup |
| --- | ---: | ---: | ---: |
| BOS to first answer | 12,135 | 12,142 | 0.9994× |
| BOS, mean of 511 dependent intervals | 17,255 | 13,422 | 1.286× |
| 256 prompt IDs and 257 answers, mean of 256 intervals | 19,805 | 14,059.5 | 1.409× |
| Final interval ending at position 511 | 22,355 | 14,697 | 1.521× |

Each complete BOS run uses 6,870,785 cycles through the last answer with EOS stopping disabled. The long prompt takes 3,271,807 cycles to first answer. Its dependent intervals span 13,422 to 14,697 cycles. All rates below exclude model programming, tokenization, prompt processing and host stalls. They assume a host that drains the 512 logits per position. Cycles are measured at RTL retirement. Rates in seconds are conditional on the stated clocks.

| Workload | Old at 31.25 MHz | New at 31.25 MHz | New at 50 MHz |
| --- | ---: | ---: | ---: |
| BOS dependent answers/s | 1,811 | 2,328 | 3,725 |
| Long-prompt dependent answers/s | 1,578 | 2,223 | 3,556 |

The old design passed a 32 ns pre-layout test. Combining the new schedule with a 20 ns clock projects 2.254× its long-prompt throughput. Only 1.409× comes from the schedule at equal clock. The measured VCS subprocess wall times for 512 BOS answers were 299.06 s for INT8 and 205.29 s for INT10. These include setup, image loading and tracing, exclude Python replay and depend on CPU sharing.

### Model quality

On 32 evenly spaced TinyStories validation records with 48 teacher-forced targets each, all metrics are unchanged from the matching baseline. The separate projection sweep reconstructs every validation logit from the observed final normalization vector and independently quantized weights.

| Metric | FP32 | INT8 head | INT10 head |
| --- | ---: | ---: | ---: |
| Correct next token out of 1,536 | 1,048 | 1,046 | 1,047 |
| Same top-1 as FP32 | 1,536 | 1,523 | 1,529 |
| Perplexity | 3.121736 | 3.121357 | 3.120426 |
| Logit RMSE against FP32 | 0 | 0.079079 | 0.072488 |
| Common greedy prefix against FP32 on two 64-answer prompts | 64 / 64 | 46 / 64 | 64 / 64 |
| Common greedy prefix against FP32 from BOS | 512 | 61 | 235 |

The two fixed-point precisions intentionally differ. Greedy divergence changes subsequent input histories. The small validation slice supports a numerical comparison on this workload.

### Mapped area and timing

Both new builds meet the 20 ns pre-layout target at all three corners. Slack pairs give setup / hold in ns at 20 ns. The old slow corner misses that target. The lowest new hold slack is 38.3 ps, so post-CTS hold checks are particularly important.

| Build | TT | SS | FF | Slow setup limit MHz |
| --- | ---: | ---: | ---: | ---: |
| Previous INT8 | +1.4977 / +0.0637 | −9.3825 / +0.1007 | +7.9602 / +0.0425 | 34.03 |
| New INT8 | +9.0270 / +0.0597 | +2.9251 / +0.0950 | +12.7478 / +0.0404 | 58.57 |
| Previous INT10 | +1.3612 / +0.0510 | −9.6777 / +0.0806 | +7.8476 / +0.0345 | 33.70 |
| New INT10 | +8.0678 / +0.0570 | +1.4021 / +0.0902 | +12.1350 / +0.0383 | 53.77 |

All six new reports have zero setup TNS and zero reported maximum transition and capacitance violations. The audit resolved 6,703 tied endpoints per INT8 corner and 7,231 per INT10 corner. Both slow critical paths now end at residual vector registers. The setup limits use the worst path delay with ideal clocks.

| Build | 8192 × 32 | 4096 × 16 | Logic mm² | SRAM mm² | Total mm² |
| --- | ---: | ---: | ---: | ---: | ---: |
| Previous INT8 | 12 | 58 | 6.920 | 26.220 | 33.141 |
| New INT8 | 4 | 106 | 11.747 | 31.066 | 42.813 |
| Previous INT10 | 12 | 66 | 7.237 | 28.281 | 35.518 |
| New INT10 | 4 | 114 | 12.084 | 33.127 | 45.211 |

Parallel attention increases total area by 29.18% for INT8 and 27.29% for INT10. The four KV banks alone add 4.846 mm² in both builds. A smaller-depth memory with enough read width would reduce padding. At equal clock, long-prompt throughput per mapped area improves by 9.04% and 10.67% respectively. Over the BOS run, which has shorter average history, the same metric changes by −0.49% and +1.00%. The choice depends on the expected context distribution.

Yosys with slang and ABC used the same 20 ns mapping target and IHP libraries as the baseline. Totals add Liberty cell areas, including boundary cells and reset distribution, to LEF macro rectangles. Routing channels, whitespace, clock distribution, pads and power delivery will increase die requirements.

OpenSTA 2.6.0 used TT at 1.20 V and 25 °C, SS at 1.08 V and 125 °C, and FF at 1.32 V with −40 °C cells and −55 °C SRAM. The clock is ideal with no uncertainty. External delays are zero, input drive is buf_2, output load is 5 fF and reset is a false path. Every unconstrained endpoint must be an explicitly tied macro pin. The reset buffer tree uses 392 non-inverting cells per build with a fanout bound of 16. Recovery/removal, clock skew, extracted wires, full gate simulation and physical signoff remain open. These figures describe the Stories top and do not establish HC1 board throughput.

The first mapped iteration removed the original scale path violation but still missed slow setup by 0.8492 ns (INT8) and 0.8079 ns (INT10). Two dependent subtractions in the reused divider and the RMS square accumulation remained. The final implementation compares the three nonzero radix-four trial multiples in parallel, registers the shared triple and drains the last registered square before computing variance.

## Reproduction

Use the model assets, Python dependencies, VCS/UVM and IHP view layout in the [baseline instructions](stories_parallel.md). Set `STORIES_MODEL`, `VIEWS` and `CORNERS`. Put Yosys with slang and OpenSTA on PATH or use the mapper's executable overrides. Set `OLD` to the previous run directory containing the two verified four-row suites and both BOS traces. Cross-revision checking requires those exact traces. A fresh model run works independently of them.

```bash
set -euo pipefail
export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 NUMEXPR_NUM_THREADS=1
export MAKEFLAGS=-j2
b=$PWD/runs/stories_pipe
mkdir -p "$b/tmp"
export TMPDIR="$b/tmp"
s=uvm_tb/vcs/stories_rtl
p=synth/hc1_datapath
python3 -B "$s/prove_flash_pair.py" "$b/proof"
bash "$s/check_flash_reuse.sh" "$b/flash"
python3 -B uvm_tb/vcs/run.py flash_pipeline torch_flash_stream --out "$b/shared"
for bits in 8 10; do
    python3 -B uvm_tb/vcs/run.py stories_rtl --stories-rows 4 --head-bits "$bits" \
        --stories-sg13 "$VIEWS" --out "$b/v$bits"
    build="$b/v$bits/stories_rtl"
    python3 -B "$s/generate.py" "$build" --prompt '' --tokens 512 --ignore-eos --out "$b/bos$bits"
    python3 -B "$s/check_load_order.py" "$build" "$b/shuffle$bits"
    python3 -B "$s/head_sweep.py" "$build"
    python3 -B "$p/stories_map.py" --views "$VIEWS" --corners "$CORNERS" \
        --rows 4 --bits "$bits" --out "$b/map$bits"
    python3 -B "$p/stories_audit.py" "$b/map$bits"
done
bash "$s/check_boundary.sh" "$VIEWS" "$b/map8/boundary.v" "$b/cells"
bash "$s/check_variants.sh" "$VIEWS" "$b/variants"
python3 -B "$s/compare_pipeline.py" "$OLD" "$b"
python3 -B "$s/pipeline_receipt.py" "$b" "$b/report.json"
```

The comparison writes `decode_cycles.csv` under the run directory. The collector includes optional environment metadata from `conditions.json` in the run directory. The traces, vendor models, binaries and weights stay outside Git.

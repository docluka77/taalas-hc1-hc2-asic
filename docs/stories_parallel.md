# Stories260K with parallel rows and synchronous SRAM

> Historical four-row baseline. Use [80ab5ed](https://github.com/docluka77/taalas-hc1-hc2-asic/tree/80ab5ede56f4b97282c0012f8b2338d869e47d35) for the commands below. See the [current pipeline results](stories_pipeline.md) for parallel KV and Flash Decode.

The [decoder](../rtl_v3/taalas_stories260k_top.sv) runs a single sequence through embedding, five Transformer layers, cached causal attention, the vocabulary projection and greedy feedback. The checkpoint has width 64, FFN width 172, eight query heads, four KV groups, vocabulary 512 and context 512. The host programs the weights, supplies tokenized prompts and drains logits and answers. The separate HC1 and reticle experiments have different arithmetic and interfaces.

Use four rows and INT8 for the smallest parallel implementation tested here. Four rows with an INT10 head cost another 2.377 mm² in this library and improve agreement with FP32 on the validation slice. Both have the same cycle schedule. See the [interface and image format](../uvm_tb/vcs/stories_rtl/README.md), [machine-readable results](benchmark_data/stories_parallel.json) and [original asynchronous engine](stories260k_rtl.md).

The published hashes refer to [the exact tested source tree](https://github.com/docluka77/taalas-hc1-hc2-asic/tree/05b4a70909f662ae72cb1d589ff2bf6ec27988ac). A subsequent comment corrects the accumulator bound. For full-scale signed 32-bit activations, the largest supported bounds are 176 × 2³¹ × 128 for a padded INT8 down row and 64 × 2³¹ × 512 for an INT10 head row. Both fit signed 48 bits. Extending INT10 to down rows would require a separate width analysis.

## Data path

* Each row consumes 16 signed products per beat. Four banks feed four independent 48-bit accumulators from one activation vector. A shared rescaler drains one row per cycle and holds its position across backpressure. The peak rises from 16 to 64 products per cycle. Fetch, output serialization, normalization and attention still cost cycles.
* The [memory wrapper](../rtl_v3/taalas_stories_sram.sv) binds IHP SG13G2 single-port synchronous 8192 × 32 and 4096 × 16 SRAMs. Reads take one clock edge. The RTL primes embedding and KV reads, prefetches scales and lookup entries, and preserves the selected depth slice while idle. Static weights live in host-loaded SRAM and are read only during inference. There is no fabricated mask ROM in these results. Omitting the vendor switch selects an inferred array with the same read latency.
* The external image stays row-major. A constant interval decoder maps the irregular eleven-beat down rows to banks. This removes cascaded division from the write-address path. The monitor independently computes all 16,288 destinations, checks uniqueness and exercises shuffled programming. RMSNorm and SwiGLU register intermediate products at the original rounding points to shorten combinational paths.
* Choose row count and head precision at elaboration. The INT10 head takes the low bytes from space 0 and two more bits per weight from space 6. It uses independent per-row scales based on 511. Reload the corresponding image when switching builds. All other projections remain INT8. The extra logical 8 KiB occupies eight 4096 × 16 macros (64 KiB) because each of four banks needs a 32-bit read. A narrower-depth macro could recover much of that area.

## Verification and accuracy

VCS-MX O-2018.09-SP2 and UVM 1.2 ran the actual top with both vendor SRAM models. The monitor checks handshakes, feedback and cache traffic. The integer replay reads the checkpoint independently of the hardware image and compares the full signed representation at each observed stage and each of the 512 logits. A separate PyTorch FP32 decoder uses dense attention, complex RoPE and floating-point SiLU. FP32 supplies an error and quality reference. Exact equality is required against the fixed-point model at the configured precision.

Each of the three main builds passed four suites covering 2,240 positions, 11,200 layer outputs, 13,950,720 observed intermediate lanes (412,016,640 compared bits), 1,146,880 signed logits, 44,800 KV writes and 3,514,340 KV reads. These counts include repeated observations. The suites cover invalid IDs, EOS, reset, output stalls, two free-running prompts, a full 512-position context and teacher-forced validation. The embedding sweep also visits every ID. Each build rejected twelve deliberately corrupted traces. Both shuffled four-row loads reproduced their ordered smoke traces byte for byte.

Both new INT8 builds match the original image and all four original data traces after removing cycle stamps and normalizing the interleaving of stage taps. The independent replay checks each stage order before this normalization. With the same teacher-forced history the INT10 Transformer body also matches. Once greedy choices differ, later activations may legitimately change. The head sweep independently requantizes the embedding table and reproduces every observed INT10 validation logit from the RTL final-normalization vectors. Other widths in the sweep are software experiments.

The validation slice uses 32 evenly spaced TinyStories validation records with 48 next-token targets each. All models receive identical prefixes. Lower perplexity and RMSE are better.

| Metric on 1,536 targets | PyTorch FP32 | INT8 head | INT10 head |
| --- | ---: | ---: | ---: |
| Correct next token | 1,048 | 1,046 | 1,047 |
| Same winner as FP32 | 1,536 | 1,523 | 1,529 |
| Perplexity | 3.121736 | 3.121357 | 3.120426 |
| Logit RMSE against FP32 | 0 | 0.079079 | 0.072488 |
| Maximum absolute logit error | 0 | 0.617244 | 0.612834 |

The wider head reduces logit RMSE by 8.33% and recovers six FP32 winners, with one additional correct target. This small sample cannot establish a general language-quality advantage. On two independent 64-answer greedy continuations the matching prefixes against free-running FP32 are 46 and 64 tokens for INT8, and 64 and 64 for INT10.

Both four-row builds also generated 512 answers from BOS alone with EOS stopping disabled. Each checked another 262,144 logits with 511 dependent feedback transfers. The common prefixes with FP32 lasted 61 and 235 answers respectively. INT8 reproduces the historical BOS IDs and logit digest. Two additional 32-position smoke tests cover single-row INT10 with macros and default four-row INT8 with inferred memory. Each matches its corresponding full BOS run on all 16,384 logits and generated IDs. Only the three main configurations have full regression and mapping results.

## Cycles and projected throughput

The 256-ID prompt yields 257 answers through position 511. The table uses all 256 dependent answer intervals. For unstalled decode ending at zero-based position p the measured interval is the intercept plus 20p cycles. The comparison script checks this relation on every eligible interval. Model programming, prompt processing and text I/O are outside this rate.

| Engine | Intercept | Mean cycles | Answers per million cycles | Projected answers/s at 32 ns |
| --- | ---: | ---: | ---: | ---: |
| Original asynchronous INT8 | 20,436 | 28,106 | 35.58 | Unknown |
| Synchronous one-row INT8 | 26,985 | 34,655 | 28.86 | 902 |
| Synchronous four-row INT8 | 12,135 | 19,805 | 50.49 | 1,578 |
| Synchronous four-row INT10 | 12,135 | 19,805 | 50.49 | 1,578 |

At equal clock the four-row engine delivers 1.750× the synchronous one-row rate and 1.419× the original rate. The one-row synchronous control exposes the fetch and drain overhead. The four-row BOS-only runs take 12,135 cycles to first answer and 8,829,441 cycles through the final answer. Their mean gap of 17,255 cycles projects to 1,811 answers/s at 32 ns. VCS wall times were 360.31 s (INT8) and 218.11 s (INT10), including startup, programming and tracing, excluding independent replay. The jobs shared CPU time under different contention. Their wall times do not measure hardware speed.

## Area and timing

Yosys with slang flattened the complete Stories top and ABC mapped the logic against typical IHP SG13G2 cells with a 20 ns target. Area adds cell area, the inserted buffer and delay cells, and actual SRAM LEF rectangles. It excludes whitespace, routing, power delivery, clock distribution, pads and package. The old asynchronous arrays cannot be replaced with one-edge SRAM without changing the schedule. For that revision the script exposes all seven arrays as zero-delay ports. Its 5.795 mm² of logic and slow setup slack of −13.123 ns describe only that cut. Use the synchronous single-row implementation for the like-for-like area comparison.

| Build | 8192 × 32 | 4096 × 16 | Logic mm² | SRAM mm² | Sum mm² |
| --- | ---: | ---: | ---: | ---: | ---: |
| One row INT8 | 20 | 26 | 5.966 | 25.496 | 31.462 |
| Four rows INT8 | 12 | 58 | 6.920 | 26.220 | 33.141 |
| Four rows INT10 | 12 | 66 | 7.237 | 28.281 | 35.518 |

OpenSTA 2.6.0 used the same mapped logic at all three corners. TT uses 1.20 V and 25 °C, SS uses 1.08 V and 125 °C, and FF uses 1.32 V with −40 °C cells and −55 °C SRAM. The fast libraries have different characterized temperatures. The ideal clock has zero uncertainty, external delays are zero, input drive is buf_2 and output load is 5 fF. Reset is a false path. Recovery, removal, clock skew and extracted interconnect remain open. Each entry below gives setup / hold slack in ns at 20 ns. The frequency column uses 1000 divided by the slow setup path period in ns.

| Build | TT | SS | FF | Slow setup limit MHz |
| --- | ---: | ---: | ---: | ---: |
| One row INT8 | +1.7244 / +0.0563 | −9.0870 / +0.0893 | +8.1189 / +0.0381 | 34.38 |
| Four rows INT8 | +1.4977 / +0.0637 | −9.3825 / +0.1007 | +7.9602 / +0.0425 | 34.03 |
| Four rows INT10 | +1.3612 / +0.0510 | −9.6777 / +0.0806 | +7.8476 / +0.0345 | 33.70 |

**All three miss 20 ns at SS.** The worst path starts at the scale SRAM and passes through the shared projection arithmetic. The next pipeline cut should register the scale and matching row sum together, preserving row tags and stalls. The smallest positive hold slack is only 34.5 ps. Physical clock distribution could consume it.

At a common 32 ns (31.25 MHz), OpenSTA rechecked the same three netlists at all three corners. All nine checks have zero setup TNS, positive setup and hold slack, and zero reported max-slew or max-capacitance violations. The minimum setup margins for one-row INT8, four-row INT8 and four-row INT10 are 2.9130, 2.6175 and 2.3223 ns. The throughput projections use this common period. The measured RTL cycles are independent of the simulation clock setting.

The mapped wrappers isolate different slew conventions at SRAM boundaries with actual non-inverting cells. Data inputs have three delay stages, address and control have two, and each active bus has a buffer. This avoids extrapolating a mixed-library high-fanout transition and improves short-path hold. The original one-row reset load was 10.90 pF against a 0.60 pF limit. The mapping script inserts 122 non-inverting reset buffers in two levels, checks fanout ≤16 and verifies that collapsing the tree recovers every original connection. The endpoint audit accepts only explicitly tied macro pins among the unconstrained endpoints. VCS checked the exact two boundary wrappers against bare SRAM and a shadow store with 16,914 checks including masked writes, reads and idle retention. The full decoder tests use RTL with vendor memory models. Full gate-level simulation, SDF and physical signoff remain outstanding.

## Reproduction

Use a VCS/UVM 1.2 shell with NumPy, CPU PyTorch and SentencePiece. Put the [checkpoint and tokenizer](https://huggingface.co/karpathy/tinyllamas/tree/main/stories260K) and [validation file](https://huggingface.co/datasets/roneneldan/TinyStories/blob/main/TinyStories-valid.txt) together. The expected names are `stories260K.bin`, `tok512.model` and `TinyStories-valid.txt`. The receipt pins their hashes. Use a new output directory. Keep the old revision's verified suite and BOS traces for the cross-revision check. They can be regenerated with the [historical instructions](stories260k_rtl.md).

Set `VIEWS` to a directory with the two IHP Verilog macros, their behavioral dependencies, standard-cell Verilog, LEFs and typical Liberty files. Set `CORNERS` to the directory with the slow and fast Liberty files. The report records the exact library names and hashes. Run these commands from the repository root with the appropriate environment variables set.

```bash
set -euo pipefail
export STORIES_MODEL=/path/to/model
export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 NUMEXPR_NUM_THREADS=1
export MAKEFLAGS=-j2
b=$PWD/runs/stories_parallel
mkdir -p "$b/tmp"
export TMPDIR="$b/tmp"
s=uvm_tb/vcs/stories_rtl
p=synth/hc1_datapath
for spec in '1 1 8' '4 4 8' '10 4 10'; do
    read -r id rows bits <<< "$spec"
    python3 -B uvm_tb/vcs/run.py stories_rtl --stories-rows "$rows" --head-bits "$bits" \
        --stories-sg13 "$VIEWS" --out "$b/rtl$id"
    python3 -B "$p/stories_map.py" --views "$VIEWS" --corners "$CORNERS" \
        --rows "$rows" --bits "$bits" --out "$b/tree$id"
done
python3 -B "$p/stories_map.py" --legacy --views "$VIEWS" --corners "$CORNERS" \
    --rows 1 --bits 8 --out "$b/legacy"
python3 -B "$p/stories_audit.py" "$b"/tree{1,4,10}
python3 -B "$p/stories_period.py" "$b"/tree{1,4,10}
cp "$b/tree4/boundary.v" "$b/boundary.v"
bash "$s/check_boundary.sh" "$VIEWS" "$b/boundary.v" "$b/cells"
bash "$s/check_variants.sh" "$VIEWS" "$b/variants"
for id in 4 10; do
    build="$b/rtl$id/stories_rtl"
    python3 -B "$s/check_load_order.py" "$build" "$b/shuffle_rtl$id"
    python3 -B "$s/generate.py" "$build" --prompt '' --tokens 512 --ignore-eos --out "$b/bos_rtl$id"
done
python3 -B "$s/head_sweep.py" "$b/rtl10/stories_rtl"
python3 -B "$s/compare_parallel.py" --baseline "$OLD_SUITE" --serial "$b/rtl1/stories_rtl" \
    --parallel "$b/rtl4/stories_rtl" --wide "$b/rtl10/stories_rtl" \
    --bos8 "$b/bos_rtl4" --bos10 "$b/bos_rtl10" --out "$b/parallel.json"
python3 -B "$s/parallel_receipt.py" "$b" "$OLD_BOS" "$b/report.json"
```

The mapping scripts expect Yosys with the slang plugin and OpenSTA on PATH. Use `--yosys` and `--sta` on the mapper or `--sta` on the period check to select different executables. The comparison requires full historical traces, so standalone functional and timing tests can be run up to the comparison without those traces. The collector includes optional host and tool metadata from `$b/conditions.json`. Only the compact receipt is distributed. Keep checkpoints, corpus, PDK views, raw traces and simulator products outside Git.

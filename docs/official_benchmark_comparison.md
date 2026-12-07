# What the Taalas experiments establish

> This report records the earlier reduced-reticle and host-assisted experiments.
> The [complete Stories260K RTL run](stories260k_rtl.md) adds a separate five-layer decoder.
> Both v3 HC1 tops now address all 20 token bits by default. The historical sweep
> below explicitly selects the old 256-row image for reproducibility.

The current RTL cannot reproduce the published HC1 score on the same model.
This baseline covers three separate experiments. The reticle runs a complete reduced
32-layer loop. The projection test exercises full matrix dimensions with
generated operands. The trained checkpoint uses host code around two RTL
kernels and an optional hardware vocabulary head. Combining their best numbers
would describe a machine that has never run.

## Main results

| Question | Result | Interpretation |
| --- | --- | --- |
| Does the reduced loop work at 1,024 in and 1,024 out? | 65,504 layer vectors and 2,047 host reads matched | Yes for the implemented arithmetic and deterministic input |
| Does this establish 17k tokens/s per user? | 51,340 cycles per dependent output, about 974/s at an illustrative 50 MHz | No full model or routed reticle frequency |
| Can a full vocabulary be scored? | Both standalone heads matched all 128,256 integer row dots and the scaled winner | Four banks cut decision cycles almost fourfold, but still require 8.21 million cycles |
| Which precision should serve as the next reference? | INT8 PPL 3.12113 and INT6 PPL 3.14552 against FP32 3.12174 | Keep INT8 as the bring-up reference and evaluate lower precision per layer |
| Can server energy, cost, or published quality be matched? | No matched power trace, deployment, official weights or evaluation package | Leave these comparisons open |

## Public targets and measurement boundaries

The [HC1 product page](https://taalas.com/products/) gives 17,000 tokens/s per
user on Llama 3.1 8B and labels the workload 1k/1k. It lists a 6 nm, 815 mm²,
53 billion transistor device and a 2.5 kW **server**. The
[company description](https://taalas.com/the-path-to-ubiquitous-ai/) discusses
custom 3-bit and 6-bit parameters, some quality loss, LoRA and adjustable
context. Neither source specifies the prompts, exact checkpoint, quantizer,
sampling policy, latency distribution, simultaneous throughput at the stated
power, or a comparable HC2 token score. The cost and relative power claims
also need a matched baseline and system boundary.

We interpret 1k/1k as 1,024 prompt tokens followed by 1,024 outputs, force the
requested length, and count the last prompt result as the first prediction.
The elapsed time from the first to the last answer covers 1,023 intervals.
These choices should be revisited if an official protocol becomes available.
The target corresponds to 58.824 µs per dependent output. We separately time
first-token latency from the first accepted input. Network and tokenizer time
are excluded. A testbench clock only orders events. All 50 MHz conversions
below are sensitivity calculations.

### Why the historical numbers tracked their targets

[Stage 33](../uvm_tb/tb_stage33_silicon_perf_energy_sim.cpp) multiplies a tile
latency by 1298.245614, adds 184 cycles and assumes 1.25 GHz. Its eight-user
estimate multiplies the single-user rate by eight. The earlier code overwrote
the observed completion count with 8,000 after requesting just 32 transactions,
and could replace a low concurrency count with 31. The HC2 estimate assumes
37,643,000 cycles for 1,000 tokens. These inputs explain the historical
16,850 and 42,505 figures. Energy depends on assumed activity and power.
The scenario now preserves observed counters and labels the output. Treat
archived JSON, charts and papers that used the old values as historical.

Rebuilding the historical wrapper with Verilator 5.037 and GCC 14.2 exposed
a second problem. It observed just **16** single-stream sample pulses over
64 stimulus iterations and **16** of 32 requested multi-user samples.
[The wrapper](../uvm_tb/tb_stage33_silicon_perf_wrapper.sv) ties the AXI
read-valid input low. The 16-entry egress FIFO cannot drain and the reticle
gates final normalization on its ready signal. The new VCS driver reads
each result and rejects incomplete runs. The historical scenario remains
available to inspect its assumptions and emits `SCENARIO_ONLY`. Its current
66-cycle tile input gives a different projected HC1 rate. Neither that
projection nor the partial sample counts are used in the tables below.

## Audit of the actual datapath

The [model card](https://dev.meta.ai/llama/docs/model-cards-and-prompt-formats/llama3_1)
and [compatible model configuration](https://huggingface.co/nvidia/Llama-3.1-8B-Instruct-FP8/blob/main/config.json)
give the geometry used for the workload calculations. They do not disclose
Taalas internals.

| Stage | Llama 3.1 8B requirement | Current implementation and consequence |
| --- | --- | --- |
| Token input | 128,256 vocabulary entries, 4,096 features per embedding | The [reticle](../rtl_v3/taalas_hc1_32layer_reticle_top.sv) used four banks of 64 generated rows in this baseline. Distinct IDs alias in that configuration. |
| Layer transport | Preserve all 4,096 features, possibly in multiple beats | A 128-bit flit has 96 payload bits. Only six 16-bit lanes cross this boundary. A full INT16 state would require 683 such beats without compression. |
| Attention | 32 distinct queries, eight KV heads, head width 128, scaled RoPE and causal attention | The [tile](../rtl_v3/taalas_hc1_layer_tile.sv) reuses a small projection and broadcasts a rotated query four ways. A position holds 64 K bits and 64 V bits. Matching the fixed-point reference tests this reduced contract. |
| Feed-forward | Independent gate and up projections to 14,336 features, activation, product and down projection | Fixed coefficients and a reused normalized up input omit the full trained matrices. Matching layer count alone does not establish model equivalence. |
| Output | Final norm and a 128,256-row classifier followed by a documented sampler | The reticle picks one of 16 scores and encodes slot and score bits. The new streaming classifier has a separate, wider token output. Integrating it requires full hidden states, weight delivery and a new host token format. |
| Control and storage | Independent histories, causal feedback, correct error attribution | Queues, position tags, SECDED and the host FIFO are exercised. The 2,048-position benchmark uses behavioral arrays in eight configured slots. The default depth is 1,024. |
| HC2 | A specified model partition, physical link and measured traffic | Four simulated dies with two MAC lanes each exercise arithmetic and replay. The available tests have no full model routing, sampling loop or measured SerDes energy. |

## Dependent decoding on the 32-layer top

The [driver](../uvm_tb/tb_reticle_bench.sv) streams prompt IDs and permits a
decode request only after retirement of its predecessor. The
[checker](../uvm_tb/vcs/reticle_bench/check.py) reconstructs all 32 complete
256-bit outputs for every position from independent integer operations,
including online rescaling, rounding, payload truncation and sampling.
It checks every input acceptance, issue, user, position, result and CSR drain.
All sampled outputs must be free of uncorrectable ECC errors. Fault injection
has its own suites. Percentiles use linear interpolation over within-user
intervals in a deterministic run. They do not characterize service jitter.

[Checked traces](benchmark_data/reticle.json). The final row uses our interpretation of the public lengths.

| Users | Input / output | Layer vectors | First output cycles | Mean / P95 gap | Per-user tokens/s at 50 MHz | Aggregate at 50 MHz |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 8 / 8 | 480 | 2,954 | 2,572.0 / 2,658.4 | 19,440 | 19,440 |
| 8 | 8 / 8 | 3,840 | 5,990–6,473 | 2,479.5 / 2,576.2 | 20,137–20,194 | 156,740 |
| 1 | 128 / 64 | 6,112 | 23,174 | 7,308.0 / 8,200.8 | 6,842 | 6,842 |
| 1 | 1,024 / 1,024 | 65,504 | 629,318 | 51,340.0 / 66,056.8 | 974 | 974 |

The long run checked 2,047 positions, including each
host read. First retirement took 629,318 cycles and the first
host-visible answer took 629,319. Decode intervals rose
from 34,988 to 67,692 cycles in steps of
32. The host mean interval was
51,340 cycles. Reaching the numerical target at this
mean gap would require 872.78 MHz even for
these reduced operations. The same frequency would still leave the model
and quality differences unresolved. Fifteen deliberate trace alterations
were rejected across acceptance, issue, layer, retirement and host events.

### Concurrency and the historical token alias

[Matched 32-in, 16-out sweep](benchmark_data/sweep.json). All cases use the
same eight-slot design. Aggregate rate counts 15 intervals per active user
over the window from the earliest first to the latest final answer. Each
user's own rate uses only that user's window. This definition excludes
prefill and accounts for staggered first answers.

| Active users | First output, cycles | Mean gap | P95 gap | Per-user tokens/s at 50 MHz | Aggregate at 50 MHz |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 5,846 | 3,468.0 | 3,669.60 | 14,418 | 14,418 |
| 2 | 7,892–7,985 | 3,372.5 | 3,582.05 | 14,824–14,828 | 29,593 |
| 4 | 12,666–12,945 | 3,373.5 | 3,596.05 | 14,815–14,828 | 58,934 |
| 8 | 22,214–22,865 | 3,375.5 | 3,597.05 | 14,797–14,828 | 116,877 |

Eight users improve aggregate rate by 8.11× on this short workload. They
also increase first-answer delay and barely change dependent decode speed.
The second single-user run adds 65,536 to every prompt ID. The checker
verified that the different full IDs reached issue. All 1,504 layer vectors,
retired results and host reads were identical. A real vocabulary integration
must preserve the high bits and compare embeddings against actual rows.

## What a full model would demand

For an ordinary dense single-token forward pass, each layer needs
2 × 4096² + 2 × 4096 × 1024 + 3 × 4096 × 14336 = 218,103,808
projection MACs. Including the final classifier once across 32 layers gives
7,504,658,432 MACs per output. QK and AV at a mean of 1,536 attended positions
add 402,653,184. At 17k outputs/s this amounts to **134.42 trillion equivalent
MACs/s per stream** before normalization, nonlinear operations, sampling and
control. This is an algorithmic workload. Hardwired weights, sparsity and
specialized arithmetic change how many physical operators are required.

With 4-bit K and V, all 32 layers need 32 KiB per position before scaling
metadata and ECC. At depth 2,048 that is 64 MiB per user or 4 GiB for 64
users. INT8 doubles both. The reduced reticle uses 512 bytes per position
across the layers, 64 times less than the full INT4 example. Reading each
unique KV pair once per decode position implies 855.64 GB/s of logical
on-chip reads per target stream at INT4. This assumes reuse across query heads
and says nothing about off-chip bandwidth. The vendor's KV precision is unknown.

### Sensitivity to KV parallelism

[Budget calculation](../uvm_tb/vcs/architecture_budget.py). Hold all other
work at its measured reduced-design cost. For P positions read per cycle
in each layer, count ceil(context/P) cycles and assume no additional merge,
routing, bank conflict or ECC overhead. This is optimistic and only studies
the current small vectors. A bit-exact parallel online softmax still needs
a design that respects rounding and changes in the running maximum.

The [calculation](benchmark_data/budget.json) leaves 2,188 cycles outside the serial scan. The inferred residual includes all other work and interface delays.

| Ideal positions per layer per cycle | Mean cycles | Tokens/s at 50 MHz | MHz needed for 17k |
| ---: | ---: | ---: | ---: |
| 1 | 51,340.0 | 974 | 872.78 |
| 2 | 26,772.0 | 1,868 | 455.12 |
| 4 | 14,488.0 | 3,451 | 246.30 |
| 8 | 8,346.0 | 5,991 | 141.88 |
| 16 | 5,275.0 | 9,479 | 89.68 |
| 32 | 3,739.5 | 13,371 | 63.57 |
| 64 | 2,971.8 | 16,825 | 50.52 |
| 66 | 2,948.2 | 16,959 | 50.12 |
| 67 | 2,937.4 | 17,022 | 49.94 |
| 128 | 2,587.9 | 19,321 | 43.99 |

Even the ideal 64-position case narrowly misses the target at 50 MHz. Reducing the non-scan latency and building a much wider projection engine are both necessary at that frequency.

## Full-width projections and greedy output

[The streaming vocabulary head](../rtl_v3/taalas_vocab_projection.sv) consumes
16 signed INT8 weight and activation pairs per valid beat in row-major order.
The source repeats activations and provides weights without stalls in this
benchmark. The integer row dot is multiplied by an unsigned 16-bit row scale
with a common binary point. A shared positive activation scale cancels when
ranking. The signed product fits in 48 bits. Ties retain the first ID.
No full logit buffer is needed for greedy decoding. Sampling with temperature,
top-p or multiple weight planes requires additional logic.

The [cycle tests](benchmark_data/rank.json) cover signed extremes, lowest-ID
ties, changing scale, reset during a frame, a cancelled pending result,
back-to-back frames, gaps, padded tails and ID 128255 winning. The standalone
ranker completed 262 frames. The pipelined head completed another 128.

[Full matrix results](benchmark_data/projection.json). A deterministic byte generator supplies synthetic signed operands. NumPy calculates all row sums and independently ranks scaled scores. Q through down cover one layer of matrix shapes. They are independent inputs, with no inter-matrix model state.

| Matrix | Rows × columns | Input beats |
| --- | ---: | ---: |
| q | 4,096 × 4,096 | 1,048,576 |
| k | 1,024 × 4,096 | 262,144 |
| v | 1,024 × 4,096 | 262,144 |
| o | 4,096 × 4,096 | 1,048,576 |
| gate | 14,336 × 4,096 | 3,670,016 |
| up | 14,336 × 4,096 | 3,670,016 |
| down | 4,096 × 14,336 | 3,670,016 |
| classifier | 128,256 × 4,096 | 32,833,536 |

The single-bank suite checked 171,264 rows and
743,440,384 signed products through their exact sums.
Both classifier designs chose ID 64,468 with score 122,859,412,713.
Including final drain, the classifier latency fell from 32,833,539 to 8,208,389
cycles (4.0000×). With uninterrupted weight delivery at a hypothetical
50 MHz, the four-bank head alone takes 164.17 ms for one decision.
That limits serial generation using this head to 6.09 decisions/s
before any transformer layer runs. The reduced reticle bypasses this work.
The classifier and reticle rates cannot be presented as a single system score.

### Timing experiment on the classifier

[Mapping and timing script](../synth/hc1_datapath/vocab_head.py) and
[corner results with library hashes](benchmark_data/ppa.json). Each design
was mapped once at TT and timed with the same netlist at TT, SS and FF.
All variants use Yosys and OpenSTA, a 20 ns ideal clock, 0/2 ns min/max I/O
delays, 100 ps input transition and 5 fF output load. The extrema include
reset recovery and removal. There is no CTS, placement, wire extraction,
weight store, input network or power estimate in these figures.

| Variant | Cell area mm² | TT max/min ns | SS max/min ns | FF max/min ns |
| --- | ---: | ---: | ---: | ---: |
| Original dot, serial rows | 0.15051 | +5.3453 / +0.1274 | −1.8658 / +0.2014 | +9.7005 / +0.0867 |
| Narrow beat sum alone | 0.14330 | +4.9809 / +0.1274 | −2.4605 / +0.2014 | +9.4388 / +0.0867 |
| Registered products, serial rows | 0.15152 | +10.5954 / +0.0641 | +5.1368 / +0.0872 | +13.8077 / +0.0440 |
| Four registered banks | 0.63737 | +10.6110 / +0.0641 | +5.1484 / +0.0872 | +13.8120 / +0.0440 |

Narrowing the beat sum to 20 bits preserves all 16 signed products but
worsened slow-corner slack in isolation. Registering products and delaying
metadata together fixed that path in this model for a 0.67% area increase
over the original. The default dot interface retains its original latency.
The classifier enables the extra register. Each bank still accepts a beat
per cycle. The four-bank version broadcasts activations, partitions the
vocabulary into contiguous ranges, then combines four winners with two
registered comparisons. It needs 512 weight bits per cycle plus row scales.
At 50 MHz the weights alone need 3.2 GB/s of sustained local delivery.

## Quality on a trained checkpoint

[Stories260K](../uvm_tb/vcs/model_int8/run_model.py) has five layers, width 64,
and a 512-entry SentencePiece vocabulary. Embedding lookup, norms, RoPE, SiLU,
residuals, scale combination and cache scheduling run on the host. VCS computes
the signed integer dot products and fixed-point Flash attention. Python checks
integer results separately from comparison to FP32 model logits. The tied
classifier is quantized while the input embedding lookup remains floating point.

Each row uses a symmetric signed range of ±3, ±31 or ±127. Mixed modes reserve
ceil(width/16) exceptional positions per row and use two separate scales.
The magnitude variant takes the largest absolute weights. The error variant
searches 40 coarse clipping levels and tries moving the largest reconstruction
errors into the fine plane. It keeps the magnitude solution whenever its row
error is lower. Selection sees weights alone. Both modes still issue two dense
INT8 passes in this binding. Sparse storage, index overhead and proprietary
silicon arithmetic are outside this experiment.

The same 32 evenly spaced TinyStories validation records contribute 48
teacher-forced targets each. Top-1 agreement compares predictions with FP32.
Next-token accuracy compares each prediction with the actual next token.
PPL uses natural-log cross entropy. The 95% intervals resample entire paired
stories 20,000 times with seed 8203. They only describe this small sample.
Two additional prompts use greedy feedback for up to 64 outputs or EOS.

[Quality results and input hashes](benchmark_data/quality.json). FP32 PPL was
3.12174 and FP32 predicted 1048/1536 actual next tokens.
The head6 variant uses the error-based split inside the layers and a single
six-bit output matrix. The final two columns report logit quality and the
common greedy prefix lengths on the two prompts.

| Mode | PPL | PPL ratio 95% interval | Next correct | FP32 top-1 matches | Top-5 overlap | KL nats | Logit RMSE | Prefix |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| int3 | 22.66708 | 6.4905–8.1134 | 464 | 526 | 0.4221 | 1.94016 | 3.0523 | 0 / 1 |
| mixed36 | 5.33042 | 1.6251–1.8006 | 857 | 1052 | 0.6342 | 0.51023 | 2.1633 | 5 / 0 |
| mixed36_mse | 4.48386 | 1.3720–1.5078 | 928 | 1137 | 0.6719 | 0.33450 | 1.7668 | 5 / 0 |
| mixed36_head6 | 4.13660 | 1.2738–1.3804 | 953 | 1206 | 0.7035 | 0.26547 | 1.6197 | 12 / 1 |
| int6 | 3.14552 | 1.0018–1.0141 | 1044 | 1484 | 0.9297 | 0.00822 | 0.3070 | 58 / 1 |
| int8_head | 3.12113 | 0.9980–1.0016 | 1046 | 1519 | 0.9695 | 0.00126 | 0.1312 | 46 / 64 |

With the same exception count, error selection reduced PPL by 15.9% and
lowered NLL on 29 of 32 stories. The paired PPL ratio interval was
0.803–0.881. Spending six bits on the whole output matrix reduced PPL by
another 7.7% and helped 30 stories (ratio interval 0.906–0.940). Uniform
six-bit weights still improved all 32 stories relative to that variant.
The first priority for quality is to retain a high-precision baseline and
measure sensitivity of each internal layer before choosing another sparse
split. This experiment gives no MMLU, GSM8K or HumanEval result.

The INT8 and head6 greedy runs use the hardware winner. Teacher-forced logit metrics retain floating row scales. With unsigned 16-bit classifier scales, the number of decisions that changed relative to floating scale ranking was 0/1700 for int8_head, 0/1700 for mixed36_head6. Results include prompt evaluation, validation and free-running generation in these decision counts.

## HC2 transport and arithmetic

[The receipts](benchmark_data/hc2.json) cover the same 288 input frames across
three link conditions. All eight lane results matched the independent replay
checks. First latency counts cycles from first accepted input to first delivered
output. Span covers the following 287 delivery intervals.

| Test | First latency | Span | CRC errors | Replays |
| --- | ---: | ---: | ---: | ---: |
| lanes | 13 | 1,221 | 0 | 0 |
| fault | 15 | 1,156 | 21 | 21 |
| fp | 15 | 1,352 | 41 | 41 |

The drivers pace traffic differently. These spans cannot isolate replay cost.
The scale sweep checks 8,192 blocks and 65,536 lane results. Eight lane
corruptions and a scale corruption must fail with their expected diagnostics.

## Physical evidence and limits

The [earlier routed SG13G2 KV slice](../synth/hc1_datapath/sg13_kv/README.md)
has six SRAM macros, zero router DRC markers and 20 ns extracted setup/hold
slack of +9.4293/+0.0659 ns at TT, +2.7672/+0.0778 ns at SS and
+13.2764/+0.0353 ns at FF. The corners share nominal interconnect extraction.
The larger reduced eight-layer partition has 384 macros on a 24.520 ×
26.320 mm floorplan and reached placement and CTS. Supply connectivity alone
does not settle the remaining top-metal via geometry, routing, IR or EM.
The partition VDD solve exited with status 137 at about 45.5 million matrix
nodes. There is no complete two-rail result. None of these experiments
establishes the clock, area or power of a full N6 device.

For energy, measure time-aligned joules and all successful generated tokens
at the same boundary. Record idle power, batch, users, prompt distribution,
cold/warm state, and whether prefill is included. Dividing a server rating by
a single stream's peak rate mixes incompatible populations.

## Integration order and acceptance

Steps 1 and 2 now have [small-model results](stories260k_rtl.md). Scaling those results to the target geometry remains open.

1. Preserve complete token IDs through ingress, embedding, the result FIFO
   and autoregressive feedback. Replace the alias characterization with a
   positive check against real embedding rows when the new interface lands.
2. Stream complete hidden vectors, load independent per-layer weights and
   compare norm, Q/K/V, Llama RoPE, GQA, residuals, SwiGLU and logits against
   the same checkpoint. Require layer and row agreement before testing speed.
3. Bank KV reads and parallelize attention. Preserve rounding at every online
   maximum update. A tree reduction can change integer results. Test ties,
   extreme scores, tail masks, ECC and concurrent histories before accepting it.
4. Provision parallel projection rows, a weight delivery implementation and
   a classifier that combines the chosen quantization planes. Measure the
   resulting routed frequency, utilization and stall breakdown together.
5. Pin the official checkpoint variant, tokenizer, prompts, sampling rules,
   context convention and hardware configuration. Compare TTFT, per-user
   decode, aggregate output, latency tails, accuracy and measured energy
   separately. Report unsupported targets as unavailable.


## Run environment

The runs started from Git revision `168dfbb` on rgsver with VCS-MX
O-2018.09-SP2 and UVM 1.2. The host used Python 3.8.8, NumPy 1.24.4,
PyTorch 2.4.1 on CPU and SentencePiece 0.1.99. The mapping used Yosys
0.53+81 (86282027c) and OpenSTA 2.2.0. Timing comparisons use the same
explicit ABC mapping script. An earlier default ABC trial gave different
slacks and was excluded from the controlled comparison.

The machine has 64 logical CPUs and 62 GiB RAM. The session used bounded
affinity within CPUs 58–63, one native math thread and sequential cases
inside each suite. During a concurrent build the active jobs shared CPU 62.
The long reticle then used CPU 60 and the second queue used CPU 62.
Other sessions had no common hard reservation. Simulation wall time is
excluded from all chip metrics. Runtime logs and failed attempts remain in
the project's `runs/official_compare` directory. The long run began before
the diagnostic prompt offset and explicit inactive C2C position tie-off
were added to the testbench. Its default stimulus and active RTL are unchanged.

The first projection attempt after compilation exposed a one-row scale
misalignment in the testbench's separate reference ranker. The test now holds
that metadata alongside the registered dot. Both reported projection runs
use the corrected tests. The older 64-user, 1,024-position eight-layer
partition receipt is historical. Its tile, Flash, SRAM and reticle source
hashes were rechecked. The new vocabulary modules are outside that partition. The existing receipt
covers 65,536 retirements and 268,697,600 KV pairs. It was not rerun here.
Five comparable Stories260K modes produced identical result files across
the change to registered classifier products. The mixed body with a six-bit
head was added after that comparison.

## Reproduction

Run from the repository root with VCS-MX, UVM 1.2, NumPy, CPU PyTorch and
SentencePiece available. Use fresh output directories. Keep licensed model
files outside Git. The [model notes](../synth/hc1_datapath/scale64.md) describe
the small checkpoint. The loader verifies checkpoint and tokenizer hashes.
Set B to an empty run directory and M to the directory with the three inputs.
For a shared host, select an available CPU set, cap native threads and run
the suites sequentially within the local resource allocation.

```bash
set -e
export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 NUMEXPR_NUM_THREADS=1
v=uvm_tb/vcs
python3 -B "$v/run.py" scaled_argmax --out "$B/rank"
python3 -B "$v/run.py" vocab_stream --out "$B/vocab"
python3 -B "$v/run.py" vocab_four --out "$B/four"
python3 -B "$v/run.py" llama_projection --out "$B/projection"
python3 -B "$v/run.py" hc2_host_replay hc2_mx_scale_space --out "$B/hc2"
python3 -B "$v/run.py" reticle_sweep --out "$B/sweep"
python3 -B "$v/run.py" reticle_bench --out "$B/reticle"
python3 -B "$v/reticle_bench/test_trace.py" "$B/reticle/reticle_bench"
for mode in int3 mixed36 mixed36_mse mixed36_head6 int6 int8; do
    extra=()
    dest=$mode
    if [[ $mode == int8 ]]; then
        extra=(--rtl-head)
        dest=int8_head
    fi
    if [[ $mode == mixed36_head6 ]]; then extra=(--rtl-head); fi
    python3 -B "$v/model_int8/run_model.py" --checkpoint "$M/stories260K.bin" \
        --tokenizer "$M/tok512.model" --validation-text "$M/TinyStories-valid.txt" \
        --stories 32 --decode 64 --timeout 2400 --weights "$mode" "${extra[@]}" --out "$B/$dest"
done
for part in rank projection hc2 sweep reticle quality; do
    python3 -B "$v/benchmark_report.py" "$B" "$part" > "$B/$part.json"
done
python3 -B "$v/architecture_budget.py" "$B/reticle.json" > "$B/budget.json"
python3 -B synth/hc1_datapath/vocab_head.py --yosys "$YOSYS" --sta "$STA" \
    --tt "$TT_LIB" --ss "$SS_LIB" --ff "$FF_LIB" --out "$B/head_ppa"
# Repeat with --four and a different output directory for the banked head.
git show 168dfbb:rtl_v3/taalas_int8_dot.sv > "$B/original_dot.sv"
patch -o "$B/old_head.sv" rtl_v3/taalas_vocab_projection.sv < synth/hc1_datapath/unpipelined.patch
patch -o "$B/narrow.sv" "$B/original_dot.sv" < synth/hc1_datapath/narrow_dot.patch
# Repeat the single-bank command in two fresh directories with
# --head-source "$B/old_head.sv" and --dot-source pointing to original_dot.sv or narrow.sv.
```

The reticle runner invokes the independent checker after simulation. Require
a successful process exit and the complete JSON receipt. A simulator PASS
line alone only records transport completion. A trace digest identifies the
particular file, including simulator ordering of simultaneous events. Compare
semantic fields when using a different simulator. The high-ID diagnostic
deliberately characterizes the legacy fixture. Run `hc1_full_id` and
`reticle_full_id` to check the default full-width addressing.

# Stories260K from prompt IDs to generated tokens in RTL

> Historical baseline at [7e46700](https://github.com/docluka77/taalas-hc1-hc2-asic/tree/7e467001267344f9a601a717efe614d186a0b15f). Use that revision for the commands and numbers below. The [current decoder](stories_parallel.md) uses synchronous memory and supports four parallel rows and a wider head.

The [decoder](../rtl_v3/taalas_stories260k_top.sv) runs the five trained Transformer layers, KV history, tied vocabulary projection and greedy feedback in hardware simulation. Once the host loads weights and sends the prompt, it only needs to drain outputs. Text tokenization and detokenization run on the host. The [interface notes](../uvm_tb/vcs/stories_rtl/README.md) specify the complete image format, arithmetic and handshake contract.

This is a dedicated single-stream top. The earlier HC1 and 32-layer reticle have a 96-bit activation payload, different layer arithmetic and a reduced sampler. They now preserve the complete token address by default. They still run their own reduced model. The 64-user scheduler, ECC status and physical partition results from those designs do not transfer to this decoder.

## Measured results

The [machine-readable receipt](benchmark_data/stories_rtl.json) contains input and source hashes, per-stage FP32 errors, token sequences, logit digests and latency distributions. VCS-MX O-2018.09-SP2 ran UVM 1.2. Both numerical references read the original checkpoint independently of the packed image. Verification takes place after the simulator has produced its answers. UVM also checks the accepted logit stream and feedback online.

| Workload | Positions | Signed logits compared | Same-history FP32 top-1 matches |
| --- | ---: | ---: | ---: |
| Boundary, EOS and backpressure | 30 | 15,360 | 29 |
| Two natural prompts, 64 answers each | 162 | 82,944 | 160 |
| 256 prompt IDs and 257 answers | 512 | 262,144 | 503 |
| 32 validation stories, 48 predictions each | 1,536 | 786,432 | 1,523 |
| Total | 2,240 | 1,146,880 | 2,215 |

The fixed reference matched **every observed lane and every logit bit**, including all 11,200 layer outputs. The monitor compared 13,950,720 intermediate lane values (412,016,640 bits) and 36,700,160 logit bits. A separate exhaustive sweep compared all 32,768 input embedding values. It resets after reading each row. The end-to-end runs above exercise a subset of those rows. Matching numerical values at each tap includes the full signed width. These counts describe observed comparisons, with repeated values and transactions.

KV has 5 × 4 × 512 words of 256 bits (320 KiB). Each word holds eight K and eight V lanes. The runs checked 44,800 writes and 3,514,340 reads. Every word was compared with the history for that layer, group and position. The longest main-suite run retired position 511 and consumed its own previous output 256 times. The boundary run rejected invalid lengths and IDs, reset during attention and during a blocked logit, exercised programmable early EOS, and reproduced the same logits with backpressure. Twelve corrupted replays were rejected, including single-bit changes to the internal feedback ID, KV data, attention, projections, a logit and the winner, plus dropped transactions. This last test checks the verifier on altered traces.

### Additional end-to-end runs

The two CLI runs below are separate from the four-row table. Counting each workload once, all six runs checked **2,832 positions, 14,160 layer outputs, 17,637,696 intermediate lanes, 6,205,700 KV reads and 1,449,984 logits**. The fixed reference had zero mismatches. FP32 picked the same winner at 2,800 positions on the same history. Some prefixes overlap, so use the held-out subset below for quality.

* With “A little red bird found a key.” the device took 17 input IDs and generated 64 answers. All 64 matched free-running FP32. The continuation starts “Anna was very happy.” Repeating the request gave a byte-identical event trace. TTFT was 350,148 cycles and the mean answer gap was 21,396 cycles.
* With BOS alone, the device produced 512 answers and made 511 internal feedback transfers. The test disabled EOS stopping to reach the context boundary. The RTL sequence contained no EOS. Its first 61 answers matched free-running FP32. The first 15 generated IDs happened to complete the Lily prompt used in the main suite. Replaying that prompt through the host and then generating 64 answers gave identical observed intermediate data, winners, KV read counts and logits over all 79 common positions. Host handshake times and answer flags differ by design.
* The BOS run took 13,079,553 cycles from command to last answer. TTFT was 20,436 cycles. Its 511 dependent intervals averaged 25,556 cycles, or 39.13 generated tokens per million cycles. VCS took 72.58 seconds of wall time for the simulator subprocess, including startup, image loading and tracing. This is about 7.05 simulated answers per wall second on the test host. The separate Python reference replay adds time.

### Validation quality

The tokenizer prepends BOS. Select 32 records at evenly spaced file indices in TinyStories validation, use the first 48 next-token targets per record, and teacher-force the true preceding IDs. Compute perplexity from mean negative log probability over all 1,536 targets. These are descriptive results on that subset.

| Metric | PyTorch FP32 | Earlier host-assisted INT8 | Complete RTL |
| --- | ---: | ---: | ---: |
| Perplexity | 3.121736 | 3.121133 | 3.121357 |
| Correct next tokens | 1,048 | 1,046 | 1,046 |
| Agreement with FP32 winner | 1,536 | 1,519 | 1,523 |
| Logit RMSE against FP32 | 0 | 0.131206 | 0.079079 |
| Mean KL from FP32, nats | 0 | 0.001261 | 0.000429 |
| Mean top-five intersection / 5 | 1 | 0.96953 | 0.98073 |

The [earlier run](benchmark_data/quality.json) used per-vector activation quantization and host operations. The new decoder uses Q16.16 on the residual stream and Q8.8 for Flash and KV. Multiple arithmetic choices changed. The small perplexity differences do not establish superior generalization.

| Layer, zero-based | Residual output RMSE vs FP32 | Relative L2 error | Maximum absolute error |
| ---: | ---: | ---: | ---: |
| 0 | 0.003835 | 0.794% | 0.039302 |
| 1 | 0.007187 | 1.046% | 0.063680 |
| 2 | 0.011162 | 1.215% | 0.093517 |
| 3 | 0.017101 | 1.349% | 0.177911 |
| 4 | 0.028511 | 1.732% | 0.245649 |

### Free generation and first difference

The prompt “The dog looked up at the moon and smiled.” produced the same 64 answers as independently running FP32. The continuation starts “He had a big box of colors and a big box.” The model sometimes repeats itself even in FP32.

For “Once upon a time, there was a little girl named Lily.” the first 46 answers agreed. At zero-based position 61 the next token changed from newline (13) to a leading space and “She” (338). The table replays exactly the common history. Positive margins favor 338. Precision substitutions are software diagnostics. Only the final row describes the DUT.

| Arithmetic on this prefix | Logit 338 minus logit 13 |
| --- | ---: |
| FP32 | −0.071068 |
| Only LM head weights quantized | −0.013355 |
| Only Transformer matrix weights quantized | −0.002928 |
| All matrix weights quantized, FP32 activations | +0.054316 |
| Fixed Transformer, floating head | −0.024408 |
| Complete fixed decoder and RTL | +0.032791 |

Weight quantization alone can reverse this decision. The comparison after divergence uses the actual RTL history for both teachers. Independently generated histories are retained separately. The following software sweep holds the 1,536 final normalized vectors captured from RTL fixed. The 8-bit replay reproduced every hardware logit. Wider integer rows retain the same Q24 scale format and output rounding, with new per-row scales for each precision. The floating head uses original checkpoint weights. Only the 8-bit row ran in RTL.

| Head | FP32 winners matched | Correct targets | Logit RMSE | Perplexity |
| --- | ---: | ---: | ---: | ---: |
| 8 bits | 1,523 | 1,046 | 0.07908 | 3.121357 |
| 9 bits | 1,527 | 1,047 | 0.07465 | 3.121569 |
| 10 bits | 1,529 | 1,047 | 0.07249 | 3.120426 |
| 12 bits | 1,530 | 1,047 | 0.07215 | 3.120558 |
| 16 bits | 1,529 | 1,047 | 0.07228 | 3.121003 |
| Floating | 1,530 | 1,047 | 0.07226 | 3.120625 |

A packed 10-bit head would add 8 KiB for 32,768 weights and recover six net top-1 matches on this sample. A floating head still disagrees six times. Test a fresh validation split and independent generation before selecting an alternative. No throughput or free-generation improvement is inferred from this teacher-forced sweep.

### Throughput at the RTL interface

TTFT counts cycles from acceptance of the first prompt ID to acceptance of the first answer. Decode counts the intervals between accepted answers, excluding prefill. Both measurements include draining all logits with ready asserted. Image loading and host text handling are excluded. The last column assumes a clock for conversion only.

| Prompt / answers | TTFT cycles | Mean decode cycles | First to last gap, cycles | Decode tokens/s if 50 MHz |
| --- | ---: | ---: | ---: | ---: |
| 16 / 64 | 329,391 | 21,376 | 20,756 to 21,996 | 2,339 |
| 20 / 64 | 412,539 | 21,456 | 20,836 to 22,076 | 2,330 |
| 256 / 257 | 5,884,671 | 28,106 | 25,556 to 30,656 | 1,779 |

The long request took 13,079,808 cycles from command to final answer, including prefill. Its mean decode rate was 35.58 tokens per million cycles. Across all 966 checked unstalled dependent intervals, including the two extra runs, the observed gap at zero-based position p was 20,436 + 20p cycles. Each extra position adds one read to each of 20 serial scans. The shared 16-lane matrix unit consumes 16,288 weight beats per position, including 2,048 for the LM head. Parallel projection rows and enough banked bandwidth to supply them are the first throughput experiment suggested by these counts.

Static tables occupy 3,425,553 logical bits before macro rounding, ports or redundancy. Yosys with slang completed hierarchy, process lowering, optimization, memory collection and structural checking with zero reported structural problems. Memory arrays remain inferred. The design uses combinational reads and a wide scratch-vector interface. Synchronous macro substitution needs explicit latency handling and another regression. The frontend warned about missing asynchronous values on query, key, value and monitor payload registers. The control FSM fills the data before use and suppresses invalid monitor transfers on reset. Verilator also reports unused observation signals, mixed reset use and width expansion in the shared Flash unit. No placed clock, physical throughput, area or power is established for this top. The simulation clock and the illustrative 50 MHz conversion are independent. This workload cannot establish an HC1 Llama 3.1 8B score.

## Address correction in the reduced tops

The default v3 HC1 and reticle split each 20-bit token into bank bits 19–18 and row bits 17–0. The flat ROM index equals the ID. The behavioral ROM has 1,048,576 rows of 512 bits (64 MiB logical). Its deterministic default data can be replaced in simulation with `EMBED_ROM_FILE`. This size has no physical macro binding here. The two full-ID suites toggle each formerly ignored bit with low byte 53 held constant, exercise both endpoints and replay sampled IDs. They compare every layer output, flit and host result against independent full-address vectors. The receipt also checks that masking each tested high bit would change the first layer output with exactly the same preceding KV history.

Historical 256-row fixtures explicitly set `LEGACY_EMBED8=1`. That option deliberately retains aliases. Use `--legacy-embed8` with the integrated synthesis driver to reproduce that geometry. Old physical results exclude the new full-width store. The Stories decoder uses exactly 512 real rows, rejects any ID above 511 and distinguishes 53 from 309 at both lookup and output.

## Reproduce

Use a VCS-enabled shell with UVM 1.2, Python, NumPy, CPU PyTorch and SentencePiece. Put [the checkpoint and tokenizer](https://huggingface.co/karpathy/tinyllamas/tree/main/stories260K) and [the validation text](https://huggingface.co/datasets/roneneldan/TinyStories/blob/main/TinyStories-valid.txt) under one directory as `stories260K.bin`, `tok512.model` and `TinyStories-valid.txt`. Compare their hashes with the receipt. Use fresh output paths under the project. The runner leaves the image, traces, logs and JSON alongside the compiled simulator.

```sh
export STORIES_MODEL=/path/to/model
export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 NUMEXPR_NUM_THREADS=1
v=uvm_tb/vcs
s=$v/stories_rtl
python3 -B "$v/run.py" stories_rtl --out runs/model
python3 -B "$v/run.py" hc1_full_id reticle_full_id hc1_embeddings reticle_embeddings reticle_sweep --out runs/address
b=runs/model/stories_rtl
python3 -B "$s/test_checker.py" "$b"
python3 -B "$s/diagnose.py" "$b"
python3 -B "$s/head_sweep.py" "$b"
python3 -B "$s/generate.py" "$b" --prompt 'A little red bird found a key.' --tokens 64 --out runs/bird
python3 -B "$s/generate.py" "$b" --prompt '' --tokens 512 --ignore-eos --out runs/bos512
python3 -B "$s/receipt.py" runs/model runs/address --example runs/bird --example runs/bos512
```

For an arbitrary prompt the generation command reuses the simulator, loads the static image, generates until EOS or the limit, and verifies every position. Inspect `runs/bird/verified.json` for decoded text, IDs, simulator wall time and cycle measurements. A slow simulation host affects wall time. Cycle counts are derived from DUT handshakes.


To repeat the structural check with Yosys and the slang frontend, preserve the arrays through memory collection.

```sh
yosys -m slang -p 'read_slang --top taalas_stories260k_top --ignore-assertions rtl_v3/taalas_flash_decode_attention.sv rtl_v3/taalas_stories260k_top.sv; hierarchy -check -top taalas_stories260k_top; proc; opt -fast; memory -nomap; check -assert; stat'
```

The run used CPU-only simulation and replay on a 64-logical-CPU host. The Stories workflow was pinned to CPUs 60–61, address regressions to 62–63, and short diagnostics to one CPU. Builds used at most two make workers and numerical libraries were limited to one thread. The structural check retained 35 generic memory cells including temporary arrays and inferred tables. Those counts depend on the frontend and optimization passes.

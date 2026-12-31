# Taalas HC1 / HC2 · Model-specific inference hardware

[简体中文](README.md) · [Fixed-weight study](docs/fixed/README.md) · [12-page PDF](docs/fixed/fixed-projections.pdf) · [Research atlas](docs/atlas/README.md) · [Nine-page PDF](docs/atlas/taalas-atlas.pdf) · [Editable schematics](docs/atlas/architecture.drawio) · [Build the plots](docs/atlas/build.py)

**[Run a check](#quick-start) · [Trace a token](#inside-the-decoder) · [Compare weight circuits](#fixed-weight-compute) · [Inspect the floorplan](#physical-implementation) · [Explore multi-die RTL](#multi-die-experiments) · [Architecture guide](docs/architecture.md)**

**What changes when weights become wires?** A [five-layer Stories260K decoder](rtl_v3/taalas_stories260k_top.sv) reads weights from SRAM and generates tokens. Using the same pretrained checkpoint, a [second flow](experiments/weight_arch_compare/gen_architectures.py) specializes **12,288 coefficients** from layer 0 into twelve independent Q, K, V and O circuits. The first query slice, **Q0**, also has detailed routes on two process platforms.

![The SRAM decoder, the twelve separately tested constant-coefficient slices and the proposed attention integration.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@c5de8334c08f473f8b0c76c3518698b32f72cd17/docs/fixed/projections.svg)

**Figure 1 · Projection boundaries.** A tile takes 64 inputs and computes 16 rows. Q and O each use four tiles, K and V each use two. The decoder already runs RoPE, the KV cache, four GQA groups and residual addition. Dashed paths show where fixed slices would connect. [Original SVG](docs/fixed/projections.svg) · [Head mapping](docs/fixed/gqa.svg) · [Editable diagrams](docs/fixed/architecture.drawio) · [Two builds](docs/atlas/architecture.svg)

**Bit checks.** All **63,744 signed 24-bit dots** matched across 332 inputs per slice. Including two INT8 controls brings the total to 74,368 outputs and 297,472 partial sums. O takes an independent reference trace. Running the fixed projections as a connected attention layer remains future work. [Coverage](docs/fixed/coverage.svg) · [Replay](docs/fixed/replay.py) · [Receipt](results/taalas_fixed_projection_20261229.json)

| Engineering question | What the repository demonstrates | Evidence |
|---|---|---|
| Does the decoder match its fixed-point reference? | **0 mismatched logits** out of **1,146,880** per head precision | [INT8 and INT10 runs](results/taalas_20261218_stories260k_int8_int10.json) |
| Can the host load the model and recover results? | **35/35** CSR offsets agree. VCS tmerge passed T1–T8, including eight reference tokens. | [SoC regression](docs/taalas_soc77_20261227.md#what-actually-ran) · [Receipt](results/taalas_soc77_front_20261227.json) |
| Did the complete SoC survive synthesis? | **77/77 SRAMs** retained through ABC. The **1,004,246-cell** mapped design reached [a saved CTS checkpoint](results/taalas_soc77_split_cts_20261228.json). Timing remains open. | [Index fix](docs/taalas_soc77_20261227.md#why-two-banks-vanished) · [Netlist counts](results/taalas_soc77_mapped_20261227.json) · [Global placement](results/taalas_soc77_gpl_20261227.json) |
| What has been routed? | The fixed projection reached **0 detailed-route markers** on two platforms. The 53-macro decoder has a global-route checkpoint. | [IHP block](results/taalas_20261218_arch5b_full_signoff.json) · [ASAP7 blocks and decoder](results/taalas_20261220_asap7_7nm_signoff.json) |
| How far does the KV ring scale? | The partition test exercised **64 users × 1,024 slots**, wraparound, fault isolation and row 65,535. | [UVM and induction](results/taalas_20261218_multidie4x8_depth1024.json) |

**Scope.** Taalas describes a hardwired Llama 3.1 8B with mixed 3-bit and 6-bit parameters and LoRA support in its [HC1 launch article and board photograph](https://taalas.com/the-path-to-ubiquitous-ai/). Here, HC1 and HC2 name independent architecture experiments. The repository does not reproduce a commercial netlist, establish the vendor's die topology or claim measured silicon performance.

## Quick start

Read the [portable setup guide](docs/portability.md) for tool overrides, model paths and historical receipts. Run the host checks from the repository root with Python 3 and GNU Make. The first check regenerates `sw/taalas_regs.h` and uses a scripted transport. It needs no model download, PDK or commercial simulator.

```sh
git clone --branch rgsver/token-ring-wrap https://github.com/docluka77/taalas-hc1-hc2-asic.git
cd taalas-hc1-hc2-asic
make hil-bringup
```

Look for `EXACT_MATCH` on 35 registers and `HIL_BRINGUP_PASS`. A null `hil_vcs_pass` means that no simulator ran. With Verilator installed, use `make lint-commercial` to lint the eight selected infrastructure and link sources.

| To go further | Start here | What to supply |
|---|---|---|
| Run a pretrained model | [Decoder testbench](uvm_tb/vcs/stories_rtl/README.md) · [VCS suites](uvm_tb/vcs/README.md) | Stories260K checkpoint, matching tokenizer, test corpus and simulator |
| Run the host against RTL | [Host guide](sw/README.md) · [SoC runner](pnr/asap7/check_soc_asap7.sh) | Compiled VCS simulation or the inputs to build it, model image and reference tokens |
| Inspect proofs | [P1 formal driver](formal/run_p1_formal.sh) · [KV fault review](docs/kv_clear_and_ecc_review.md) | Yosys, the specified front end and solver |
| Rebuild physical results | [ASAP7](pnr/asap7/README.md) · [IHP SG13G2](pnr/ihp-sg13g2/stories/README.md) | Matching external platform, cell views, tools and an out-of-tree build directory |

## From DMA to retirement

![Three-clock SoC. Three asynchronous FIFOs carry weights, commands and prompt tokens to a gated decoder. Two return token records and logits. JTAG can start the dedicated memory test.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@50fd06ac96985e5506636020cb09818c64f15545/docs/figures/soc.svg)

**Inside the 77-macro SoC.** Blue arrows carry inputs and purple arrows carry results. Each FIFO label gives the width in bits and depth in entries. Dashed orange arrows show selected test and clock controls. Periods are [SDC targets](pnr/asap7/soc.sdc). [SoC RTL](rtl_v3/taalas_stories260k_soc_top.sv) · [Signal guide](docs/architecture.md#host-to-core) · [Original SVG](docs/figures/soc.svg) · [Editable figure](docs/figures/soc.drawio)

The [VCS run](results/taalas_soc77_front_20261227.json) loaded 58,905 words with CRC-32 `0x0f61720f`. Its eight returned IDs were **403, 407, 261, 378, 432, 383, 286, 261**. One DMA FIFO word combines a 128-bit payload, a 16-bit address, a 3-bit space selector and two 8-bit check fields. They add up to 163 bits. [FIFO widths and directions](docs/atlas/transactions.svg) · [Driver](sw/taalas_driver.py) · [Testbench](uvm_tb/vcs/commercial_soc/tb_commercial_soc.sv)

## Inside the decoder

The host loads the model once, then submits a length command and prompt IDs. One datapath visits all five layers. Four MAC rows each consume 16 activations per beat. During greedy generation, the selected token goes straight back to the embedding lookup. The host can stall the result streams without supplying the next answer.

![Decoder layer with Q, K and V projections, RoPE on Q and K, four Flash Decode groups, two residual paths and a second panel showing internal token feedback.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@50fd06ac96985e5506636020cb09818c64f15545/docs/figures/decoder.svg)

**Figure 2 · From prompt to next token.** The upper panel follows mathematical dependencies. The lower panel shows hardware reuse. Only the vocabulary head changes precision. The Transformer matrices stay INT8. [Decoder RTL](rtl_v3/taalas_stories260k_top.sv) · [Flash Decode](rtl_v3/taalas_flash_decode_attention.sv) · [Pipeline](docs/stories_pipeline.md) · [Original SVG](docs/figures/decoder.svg) · [Editable figure](docs/figures/decoder.drawio)

### What the cycle trace shows

![Two measured schedules over 511 dependent answers. Parallel KV scanning reduces the mean interval from 17255 to 13422 cycles.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@ebb85cd4bc55f5e35f90a4583075fe548c5552d8/docs/atlas/cycles.svg)

For position *p*, the old schedule takes `12,135 + 20p` cycles. Four parallel KV reads reduce this to `12,142 + 5p`. The first answer costs seven extra cycles. By position 511 the new schedule saves **7,658 cycles** per answer. The ratio of aggregate cycles across all 511 dependent intervals is **1.286×** at equal clock frequency, with the host continuously accepting logits. [Original SVG](docs/atlas/cycles.svg) · [Position-by-position CSV](docs/benchmark_data/stories_pipeline_cycles.csv) · [Recompute the result](docs/atlas/README.md#03-第-511-个间隔省下多少拍)

### Numerical agreement

The RTL is compared bit for bit with the fixed-point reference. Agreement with FP32 is a separate accuracy measurement.

| Experiment | INT8 head | INT10 head |
|---|---:|---:|
| Fixed-point logit mismatches, 2,240 positions | 0 / 1,146,880 | 0 / 1,146,880 |
| FP32 top-1 matches, all four suites | 2,215 / 2,240 (98.88%) | 2,221 / 2,240 (99.15%) |
| FP32 top-1 matches, quality subset | 1,523 / 1,536 (99.15%) | 1,529 / 1,536 (99.54%) |

The INT10 run also shared a 235-token prefix with FP32 in a separate 512-position autoregressive test. The [verification report](docs/taalas_engineering_closure_20261218.md) separates these runs from the [five-format software quantization study](results/taalas_20261218_stories260k_quant_benchmark.json).

## Fixed-weight compute

[Microarchitecture study](docs/fixed/README.md) · [Twelve-page PDF](docs/fixed/fixed-projections.pdf) · [Eight editable schematics](docs/fixed/architecture.drawio) · [Plot source](docs/fixed/build.py)

### Follow one trained coefficient

**W_Q[12, 34] = −0.36012733.** At BOS, reference RMSNorm followed by input quantization gives **+33** (`00100001`). Four weights per row receive six bits and the other sixty receive three. The base step for this row is 0.11041652. The outlier step is one quarter of that. The selected weight receives code **−13** (`110011`). [Rank selection and clipping](docs/fixed/quantizer.svg)

![Three independent circuits for the same trained coefficient, with the product of each signed term.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@c5de8334c08f473f8b0c76c3518698b32f72cd17/docs/fixed/digits.svg)

**Three builds.** INT8 rounds the weight to −118. Canonical signed digits (CSD) give `2 + 8 − 128`. Common subexpression elimination (CSE) gives `−128 + 5 × 2`. Both produce −3,894. The mixed code uses `−1 − 3 × 4` and contributes **−429**. Q0 has 264 zeros, 731 single terms and 29 two-term coefficients. This gives 789 signed contributions before synthesis. [Original SVG](docs/fixed/digits.svg) · [Reference](uvm_tb/vcs/stories_rtl/reference.py)

![The threefold multiple of column 34 fans out to six rows.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@c5de8334c08f473f8b0c76c3518698b32f72cd17/docs/fixed/reuse.svg)

**Sharing within a column.** Six rows consume `m3[34] = (33 << 1) + 33 = 99`. Row 12 contributes `−33 − (99 << 2)`. Driving only column 34 with a one recovers the signed coefficient directly as `0xFFFFF3`. [Original SVG](docs/fixed/reuse.svg)

![Four signed 20-bit partials at E plus one, and a signed 24-bit dot at E plus two.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@c5de8334c08f473f8b0c76c3518698b32f72cd17/docs/fixed/reduction.svg)

**Reduction.** At E+1 the four partial registers hold −12, −422, −1,043 and +289. The third includes the −429 term. At E+2 row 12 emits **−1,188** (`0xFFFB5C`). The pipeline accepts a new vector every cycle. [Original SVG](docs/fixed/reduction.svg) · [Routed cones](docs/fixed/cones.svg) · [Last gate and feedback](docs/fixed/output.svg)

> **Arithmetic scope.** Verilator 5.018 checked raw integer sums. The base and outlier dots are −575 and −613. The RTL adds them directly. In quarter-step units, a [future scale-aware implementation](docs/fixed/scales.svg) would compute `4 × (−575) − 613 = −2,913` before applying row and activation scales. VCS compiled the new fixtures but timed out waiting for a runtime license. The archived timing simulations use separate tests.

### Layout comparison

![The real 16 by 64 matrix shape, an illustrative shared sum and a chart of die area and cycles for four detailed-routed IHP designs.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@50fd06ac96985e5506636020cb09818c64f15545/docs/figures/weights.svg)

**Figure 3 · Area versus cycles.** Four IHP implementations evaluate the same shape with different encodings and schedules. The fixed pipeline accepts one slice per cycle, the mask ROM design one per 64 cycles. Panel b uses a teaching example. Panel c uses the [original comparison run](results/taalas_20261218_weight_arch_sg13g2.json). Its 2.2801 mm² CSE floorplan precedes the 2.3716 mm² hardened design. [Generator](experiments/weight_arch_compare/gen_architectures.py) · [Original SVG](docs/figures/weights.svg) · [Editable figure](docs/figures/weights.drawio)

### Two different outlier budgets

The [fixed circuit](experiments/weight_arch_compare/gen_architectures.py) keeps four 6-bit outliers per row of 64. The [software quantizer](experiments/quant_benchmark/eval_quant_modes.py) keeps eight per group of 64, with independent scales. Its 1,218 / 1,536 FP32 top-1 matches describe the software study. Assigning that accuracy to the routed block would conflate two different encodings. [Area and accuracy panels](docs/atlas/weights.svg)

## Physical implementation

![Measured macro coordinates on a square 1,080 micrometre die, a count breakdown and the byte-lane and depth mapping of one dedicated MBIST bank.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@50fd06ac96985e5506636020cb09818c64f15545/docs/figures/memory.svg)

**Figure 4 · The 77-macro plan.** The floorplan uses the [checked coordinates](pnr/asap7/soc_macros.tsv). The upper-right strip counts instances, independent of area. The 16 dedicated test macros exercise March C− and byte writes. They do **not** test the 61 inference macros through a production test mux. [Full placement](docs/taalas_soc77_20261223.svg) · [MBIST mapping](docs/taalas_soc77_20261223.md) · [Original SVG](docs/figures/memory.svg) · [Editable figure](docs/figures/memory.drawio)

| Design and process | Published checkpoint | Remaining boundary |
|---|---|---|
| 77-macro SoC · ASAP7 | [Real netlist, power grid and global placement](docs/taalas_soc77_20261227.md#physical-handoff) on 1.1664 mm². All 12,798 macro signal pins on track. | [Split CTS](results/taalas_soc77_split_cts_20261228.json) saved a legalized checkpoint. The first global route hit the memory guard before it wrote a guide or route database. |
| 53-macro decoder · ASAP7 | Global route, 4,096 exact gate-level logits and 48,321 passing Formality points from mapped to GRT logic. [Report](docs/taalas_asap7_7nm_physical_signoff_20261220.md) | Estimated RC, nominal SRAM timing, negative setup or hold slack on several paths. |
| 118-macro decoder · IHP SG13G2 | [T6 global-route baseline](results/taalas_20261218_t6_shift320_grt_baseline.json) and [routing analysis](results/taalas_20261218_fullchip_drc_forensics.json) | Full-chip detailed-route closure remains unconfirmed. |
| MBIST controller · ASAP7 | [600 ps block](docs/taalas_mb600_20261223.md) with extracted three-corner timing, SDF tests and 247 matching Formality points | Controller-only result. Full-SoC scan and fault coverage need separate evidence. |

### What the 77-macro clock tree changed

![Global placement of the locked SRAMs and the 48 sampled density errors.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@ebb85cd4bc55f5e35f90a4583075fe548c5552d8/docs/atlas/placement.svg)

Nesterov placement overflow fell from 0.983 to 0.103 at the last periodic sample. The solver exited at 0.099123. These values measure placement density. [Original SVG](docs/atlas/placement.svg) · [Placement record](results/taalas_soc77_gpl_20261227.json)

![Setup WNS, TNS and endpoint counts for the baseline and two legalized repair attempts.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@ebb85cd4bc55f5e35f90a4583075fe548c5552d8/docs/atlas/repair.svg)

At a +20 ps target the optimizer selected 9,704 endpoints. With zero slack as the cutoff, the baseline and the first repair each had **9,238 negative setup endpoints**. The first repair improved WNS by 61.24 ps. Pass two improved WNS by another 39.12 ps and removed six negative endpoints, but worsened TNS by 29.77 ns. The flow retained pass one. Its SS setup WNS is still −3,002.06 ps with placement RC. [Original SVG](docs/atlas/repair.svg) · [Receipt and selection rule](results/taalas_soc77_split_cts_20261228.json) · [SDC](pnr/asap7/soc.sdc)

### Distinguishing placement, routing and extraction

![The 53-macro decoder has open setup and hold paths. The independent MBIST controller meets the illustrated setup and reset checks.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@ebb85cd4bc55f5e35f90a4583075fe548c5552d8/docs/atlas/timing.svg)

The 53-macro decoder uses estimated wire RC and the same nominal memory Liberty files at all three corners. The separate 600 ps MBIST controller has extracted RC. Its SS data hold is +12.44 ps and reset removal is +10.08 ps. [Original SVG](docs/atlas/timing.svg) · [MBIST report](docs/taalas_mb600_20261223.md)

The [29 December IHP snapshot](results/taalas_t6_drt_progress_20261229.json) records **457,530** router markers at 70% of T6 optimization iteration 5. The earlier layout has 305,466 at 80% of iteration 8. Each percentage refers to one iteration. [Routing traces](docs/atlas/routing.svg) · [Previous snapshot](results/taalas_t6_drt_progress_20261227.json) · [Implementation stages](docs/taalas_soc_map_20261224.md#build) · [Scan and timing evidence](docs/architecture.md#reading-the-physical-results)

### Energy of the fixed projection

![Footprint and centerline density within the same routed IHP die, before hardening.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@c5de8334c08f473f8b0c76c3518698b32f72cd17/docs/fixed/layout.svg)

**Before hardening.** The 35 µm grid covers 51,270 instances and 51,490 ordinary nets. The peak instance footprint occurs on the left and the peak routed density on the right. The database contains 3,298,396.605 µm of routed centerlines and 333,789 vias. [Original SVG](docs/fixed/layout.svg) · [Grid](results/taalas_fixed_ihp_grid_20261229.json) · [Extraction](docs/fixed/grid.py)

![Power operating points alongside three-corner setup slack at the target periods.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@c5de8334c08f473f8b0c76c3518698b32f72cd17/docs/fixed/ppa.svg)

**Hardened Q0.** Both detailed routers report zero DRC markers. Both designs miss SS recovery. IHP still reports 544 antenna nets, and ASAP7 misses the 1 ns setup target at all three corners. [Original SVG](docs/fixed/ppa.svg) · [Timing, PDNSim and equivalence](docs/fixed/README.md)

| Platform | Routed die area | TT SDF activity point | Energy per MAC |
|---|---:|---:|---:|
| [IHP SG13G2, 130 nm](results/taalas_20261219_commercial_readiness.json) | 2.3716 mm² | 67.8 mW at 50 MHz | 1.324 pJ |
| [ASAP7, predictive 7 nm](results/taalas_20261220_asap7_7nm_signoff.json) | 0.020612 mm² | 42.9 mW at 714 MHz | 58.7 fJ |

These are simulation-based power estimates using annotated switching activity for **one 1,024-MAC block**. The IHP analysis covers 49,228 pins, the ASAP7 analysis 41,717. See the [power and timing notes](docs/architecture.md#reading-the-physical-results) for the measurement conditions. The ASAP7 block has negative setup slack at its 1 ns target, including −346 ps at TT. Neither row measures energy per generated token. The ASAP7 SRAM views use a single nominal corner across the three logic corners.

## Multi-die experiments

![The HC1 partition test with four groups of eight tiles, KV wrap at slot four and the separately instantiated HC2 hop with replay, SRAM, routing and arithmetic side paths.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@50fd06ac96985e5506636020cb09818c64f15545/docs/figures/fabric.svg)

**Figure 5 · Two independent RTL experiments.** The HC1 test retired 1,105 live tokens across four partitions. The HC2 model forwards a 64-bit payload and exposes arithmetic results separately. These digital tests do not establish physical SerDes performance or an end-to-end four-die Stories260K implementation. [Partition test](uvm_tb/vcs/hc1_multidie4x8_depth1024/) · [HC2 top](rtl_hc2/taalas_hc2_multichip_cluster_top.sv) · [Original SVG](docs/figures/fabric.svg) · [Editable figure](docs/figures/fabric.drawio)

User 63 starts at row `63 × 1,024 = 64,512`. After writing row 65,535 the next write goes to slot 4, row **64,516**. Slots 0–3 stay resident. The four partitions executed 35,360 layer operations and exercised both correction and isolation at the last row. [Address diagram](docs/atlas/ring.svg) · [KV manager](rtl_v3/taalas_kv_cache_manager.sv) · [UVM and formal record](results/taalas_20261218_multidie4x8_depth1024.json)

## Engineering index

- [Architecture guide and module map](docs/architecture.md) · [Figure sources and design references](docs/figures/README.md)
- [Verification and DFT audit](docs/taalas_commercial_readiness_audit_20261219.md) · [Commercial front end](docs/taalas_commercial_front_20261223.md) · [Post-route checks](docs/taalas_post_route_20261223.md)
- [Compiler](compiler/) · [Golden models](golden_model/) · [Host HAL](sw/) · [Formal](formal/) · [All machine-readable results](results/)
- [Earlier engineering compendium](https://github.com/docluka77/taalas-hc1-hc2-asic/blob/2c6f83ed969faa42b0b803d1f5342529c74d8f8f/README.md) · [Historical manuscript](paper/taalas_hc1_arch_verif.pdf)

**Next milestones.** First, take the decoder and SoC through detailed routing, extracted timing, gate-level inference and RTL-to-route equivalence. Then integrate a complete fixed-weight layer into the decoder and repeat those checks.

[MIT license](LICENSE) for the project. Obtain external weights, process libraries and commercial tools separately.

## Citing this implementation

Use [CITATION.cff](CITATION.cff) and record the commit, RTL generation, model input and quantization precision. See [third-party notices](THIRD_PARTY_NOTICES.md) for the checkpoint, corpus, library and publication sources.

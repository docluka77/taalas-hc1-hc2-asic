# Taalas HC1 / HC2 · Model-specific AI hardware

**[Run a check](#quick-start) · [Trace a token](#inside-the-decoder) · [Compare weight circuits](#fixed-weight-compute) · [Inspect the floorplan](#physical-implementation) · [Explore multi-die RTL](#multi-die-experiments) · [Architecture guide](docs/architecture.md)**

What changes when a neural network's weights become part of the circuit? This independent SystemVerilog project studies that question at two scales. A **five-layer Stories260K decoder** runs a pretrained model from SRAM. A separate **fixed-weight circuit** implements 1,024 coefficients from its first query projection. Both have physical implementation results, at different stages of completion.

![Three-clock SoC. Three asynchronous FIFOs carry weights, commands and prompt tokens to a gated decoder. Two return token records and logits. JTAG can start the dedicated memory test.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@50fd06ac96985e5506636020cb09818c64f15545/docs/figures/soc.svg)

**Figure 1 · Inside the 77-macro SoC.** Blue arrows carry inputs and purple arrows carry results. Each FIFO label gives the width in bits and depth in entries. Dashed orange arrows show selected test and clock controls. Periods are [SDC targets](pnr/asap7/soc.sdc). [SoC RTL](rtl_v3/taalas_stories260k_soc_top.sv) · [Signal guide](docs/architecture.md#host-to-core) · [Original SVG](docs/figures/soc.svg) · [Editable figure](docs/figures/soc.drawio)

| Engineering question | What the repository demonstrates | Evidence |
|---|---|---|
| Does the decoder match its fixed-point reference? | **0 mismatched logits** out of **1,146,880** per head precision | [INT8 and INT10 runs](results/taalas_20261218_stories260k_int8_int10.json) |
| Can the host load the model and recover results? | **35/35** CSR offsets agree. VCS tmerge passed T1–T8, including eight reference tokens. | [SoC regression](docs/taalas_soc77_20261227.md#what-actually-ran) · [Receipt](results/taalas_soc77_front_20261227.json) |
| Did the complete SoC survive synthesis? | **77/77 SRAMs** retained through ABC. OpenROAD placed the **1,004,246-cell** design with all macros locked. | [Index fix](docs/taalas_soc77_20261227.md#why-two-banks-vanished) · [Netlist counts](results/taalas_soc77_mapped_20261227.json) · [Global placement](results/taalas_soc77_gpl_20261227.json) |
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

## Inside the decoder

The host loads the model once, then submits a length command and prompt IDs. One datapath visits all five layers. Four MAC rows each consume 16 activations per beat. During greedy generation, the selected token goes straight back to the embedding lookup. The host can stall the result streams without supplying the next answer.

![Decoder layer with Q, K and V projections, RoPE on Q and K, four Flash Decode groups, two residual paths and a second panel showing internal token feedback.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@50fd06ac96985e5506636020cb09818c64f15545/docs/figures/decoder.svg)

**Figure 2 · From prompt to next token.** The upper panel follows mathematical dependencies. The lower panel shows hardware reuse. Only the vocabulary head changes precision. The Transformer matrices stay INT8. [Decoder RTL](rtl_v3/taalas_stories260k_top.sv) · [Flash Decode](rtl_v3/taalas_flash_decode_attention.sv) · [Pipeline](docs/stories_pipeline.md) · [Original SVG](docs/figures/decoder.svg) · [Editable figure](docs/figures/decoder.drawio)

### Numerical agreement

The RTL is compared bit for bit with the fixed-point reference. Agreement with FP32 is a separate accuracy measurement.

| Experiment | INT8 head | INT10 head |
|---|---:|---:|
| Fixed-point logit mismatches, 2,240 positions | 0 / 1,146,880 | 0 / 1,146,880 |
| FP32 top-1 matches, all four suites | 2,215 / 2,240 (98.88%) | 2,221 / 2,240 (99.15%) |
| FP32 top-1 matches, quality subset | 1,523 / 1,536 (99.15%) | 1,529 / 1,536 (99.54%) |

The INT10 run also shared a 235-token prefix with FP32 in a separate 512-position autoregressive test. The [verification report](docs/taalas_engineering_closure_20261218.md) separates these runs from the [five-format software quantization study](results/taalas_20261218_stories260k_quant_benchmark.json).

## Fixed-weight compute

Take the first 16 output rows of the first layer's query matrix. Across 64 inputs, the mixed 3/6-bit encoding produces **264 zero coefficients**, compared with 11 for INT8. Fixed zeros remove arithmetic. Repeated terms can share an adder through common subexpression elimination (CSE).

![The real 16 by 64 matrix shape, an illustrative shared sum and a chart of die area and cycles for four detailed-routed IHP designs.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@50fd06ac96985e5506636020cb09818c64f15545/docs/figures/weights.svg)

**Figure 3 · Area versus cycles.** Four IHP implementations evaluate the same shape with different encodings and schedules. The fixed circuit takes one cycle per slice, the mask ROM design takes 64. Panel b uses a teaching example. Panel c uses the [original comparison run](results/taalas_20261218_weight_arch_sg13g2.json). Its 2.2801 mm² CSE floorplan precedes the 2.3716 mm² hardened design. [Generator](experiments/weight_arch_compare/gen_architectures.py) · [Original SVG](docs/figures/weights.svg) · [Editable figure](docs/figures/weights.drawio)

## Physical implementation

![Measured macro coordinates on a square 1,080 micrometre die, a count breakdown and the byte-lane and depth mapping of one dedicated MBIST bank.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@50fd06ac96985e5506636020cb09818c64f15545/docs/figures/memory.svg)

**Figure 4 · The 77-macro plan.** The floorplan uses the [checked coordinates](pnr/asap7/soc_macros.tsv). The upper-right strip counts instances, independent of area. The 16 dedicated test macros exercise March C− and byte writes. They do **not** test the 61 inference macros through a production test mux. [Full placement](docs/taalas_soc77_20261223.svg) · [MBIST mapping](docs/taalas_soc77_20261223.md) · [Original SVG](docs/figures/memory.svg) · [Editable figure](docs/figures/memory.drawio)

| Design and process | Published checkpoint | Remaining boundary |
|---|---|---|
| 77-macro SoC · ASAP7 | [Real netlist, power grid and global placement](docs/taalas_soc77_20261227.md#physical-handoff) on 1.1664 mm². All 12,798 macro signal pins on track. | Placement overflow **0.099123** measures density. [CTS setup repair](docs/taalas_soc77_20261227.md#clock-tree-and-setup-repair-entry) began with 9,704 violating endpoints. A [memory guard](results/taalas_soc77_cts_stop_20261227.json) stopped that attempt before the CTS checkpoint. Routing and timing closure remain open. |
| 53-macro decoder · ASAP7 | Global route, 4,096 exact gate-level logits and 48,321 passing Formality points from mapped to GRT logic. [Report](docs/taalas_asap7_7nm_physical_signoff_20261220.md) | Estimated RC, nominal SRAM timing, negative setup or hold slack on several paths. |
| 118-macro decoder · IHP SG13G2 | [T6 global-route baseline](results/taalas_20261218_t6_shift320_grt_baseline.json) and [routing analysis](results/taalas_20261218_fullchip_drc_forensics.json) | Full-chip detailed-route closure remains unconfirmed. |
| MBIST controller · ASAP7 | [600 ps block](docs/taalas_mb600_20261223.md) with extracted three-corner timing, SDF tests and 247 matching Formality points | Controller-only result. Full-SoC scan and fault coverage need separate evidence. |

The [27 December IHP routing snapshot](results/taalas_t6_drt_progress_20261227.json) records **679,931** markers in T6 at 30% of optimization iteration 4. The earlier balance run reached 10% of iteration 7 with 385,489 markers. Both are in-progress samples. The [24 December snapshot](results/taalas_20261224_soc_map.json) preserves the separate 53-macro decoder map and the earlier state of the SoC. [Implementation stages](docs/taalas_soc_map_20261224.md#build) · [Scan and timing evidence](docs/architecture.md#reading-the-physical-results)

### Energy of the fixed projection

| Platform | Routed die area | TT SDF activity point | Energy per MAC |
|---|---:|---:|---:|
| [IHP SG13G2, 130 nm](results/taalas_20261219_commercial_readiness.json) | 2.3716 mm² | 67.8 mW at 50 MHz | 1.324 pJ |
| [ASAP7, predictive 7 nm](results/taalas_20261220_asap7_7nm_signoff.json) | 0.020612 mm² | 42.9 mW at 714 MHz | 58.7 fJ |

These are simulation-based power estimates using annotated switching activity for **one 1,024-MAC block**. The IHP analysis covers 49,228 pins, the ASAP7 analysis 41,717. See the [power and timing notes](docs/architecture.md#reading-the-physical-results) for the measurement conditions. The ASAP7 block has negative setup slack at its 1 ns target, including −346 ps at TT. Neither row measures energy per generated token. The ASAP7 SRAM views use a single nominal corner across the three logic corners.

## Multi-die experiments

![The HC1 partition test with four groups of eight tiles, KV wrap at slot four and the separately instantiated HC2 hop with replay, SRAM, routing and arithmetic side paths.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@50fd06ac96985e5506636020cb09818c64f15545/docs/figures/fabric.svg)

**Figure 5 · Two independent RTL experiments.** The HC1 test retired 1,105 live tokens across four partitions. The HC2 model forwards a 64-bit payload and exposes arithmetic results separately. These digital tests do not establish physical SerDes performance or an end-to-end four-die Stories260K implementation. [Partition test](uvm_tb/vcs/hc1_multidie4x8_depth1024/) · [HC2 top](rtl_hc2/taalas_hc2_multichip_cluster_top.sv) · [Original SVG](docs/figures/fabric.svg) · [Editable figure](docs/figures/fabric.drawio)

## Engineering index

- [Architecture guide and module map](docs/architecture.md) · [Figure sources and design references](docs/figures/README.md)
- [Verification and DFT audit](docs/taalas_commercial_readiness_audit_20261219.md) · [Commercial front end](docs/taalas_commercial_front_20261223.md) · [Post-route checks](docs/taalas_post_route_20261223.md)
- [Compiler](compiler/) · [Golden models](golden_model/) · [Host HAL](sw/) · [Formal](formal/) · [All machine-readable results](results/)
- [Earlier engineering compendium](https://github.com/docluka77/taalas-hc1-hc2-asic/blob/2c6f83ed969faa42b0b803d1f5342529c74d8f8f/README.md) · [Historical manuscript](paper/taalas_hc1_arch_verif.pdf)

**Next milestones.** First, take the decoder and SoC through detailed routing, extracted timing, gate-level inference and RTL-to-route equivalence. Then integrate a complete fixed-weight layer into the decoder and repeat those checks.

[MIT license](LICENSE) for the project. Obtain external weights, process libraries and commercial tools separately.

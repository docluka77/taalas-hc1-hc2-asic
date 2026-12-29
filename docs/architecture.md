# Architecture guide

[项目首页](../README.md) · [English overview](../README.en.md) · [Fixed projection study](fixed/README.md) · [Nine-page research atlas](atlas/README.md) · [Host to core](#host-to-core) · [One token](#one-token-through-the-machine) · [Physical evidence](#reading-the-physical-results) · [RTL map](#rtl-map)

## Public design references

The [HC1 announcement](https://taalas.com/the-path-to-ubiquitous-ai/) describes a fixed Llama 3.1 8B model with mixed 3-bit and 6-bit parameters, a configurable context window and LoRA support. The [product page](https://taalas.com/products/) gives the vendor's workload and operating figures. Those numbers apply to the vendor system. The experiments in this repository have different models, interfaces and process assumptions.

![Conceptual diagrams of candidate product selection and separate storage for base parameters and fine-tuning parameters.](https://cdn.jsdelivr.net/gh/docluka77/taalas-hc1-hc2-asic@50fd06ac96985e5506636020cb09818c64f15545/docs/figures/reference.svg)

**Two ideas from public patent applications.** Both panels are original explanatory drawings. They illustrate possible implementations, with no assertion about the exact circuitry in a shipped device. [Original SVG](figures/reference.svg) · [Editable source](figures/reference.drawio)

- **a · Encoded weights.** For a teaching example, take the coefficient table [−1, 0, 2]. Given one scalar x, compute three candidate products. Codes [0, 2, 2, 1, 0] select [−x, 2x, 2x, 0, −x]. A filled junction marks the selected candidate on each row. The published design describes a read circuit driving the selection network. [US20250225198A1, Fig. 1](https://patents.google.com/patent/US20250225198A1/en)
- **b · Adaptation.** The model core holds the base parameters and a separate store supplies the fine-tuning parameters. The diagram leaves the scheduling and fusion arithmetic open. [US20250238726A1, Fig. 1](https://patents.google.com/patent/US20250238726A1/en)

| Design question | This repository | Integration boundary |
|---|---|---|
| Where do coefficients live? | The [Stories SRAM wrapper](../rtl_v3/taalas_stories_sram.sv) accepts configuration writes. The [fixed-weight study](fixed/README.md) specializes twelve independent layer-0 slices. Only Q0 has routed netlists. | The decoder still loads a model image. The CSE circuit shares arithmetic terms, a different mechanism from panel a. |
| How are updates applied? | The [HC1 tile](../rtl_v3/taalas_hc1_layer_tile.sv) instantiates a 16-in, 16-out [overlay](../rtl_v3/taalas_lora_sram_overlay_engine.sv) with `MAX_RANK=8` and an SRAM write interface. | A rank-16 overlay on the full decoder is a future experiment. |
| How does the system scale? | A [partition harness](../uvm_tb/vcs/hc1_multidie4x8_depth1024/) exercises a 32-tile path. A separate [HC2 top](../rtl_hc2/taalas_hc2_multichip_cluster_top.sv) models link traffic, routing and arithmetic. | Neither test determines the physical topology of a Taalas product. |

## Host to core

[Open the SoC diagram](figures/soc.svg) · [SoC source](../rtl_v3/taalas_stories260k_soc_top.sv) · [CSR map](../sw/taalas_csr_map.json) · [Driver](../sw/taalas_driver.py)

The five dual-clock FIFOs in the functional interface carry different records. The direction is relative to the host. Width includes metadata and check bits.

| Instance | Direction | Width × entries | Meaning of one entry |
|---|---|---:|---|
| `u_dma_cdc_fifo` | To core | 163 × 16 | 128 payload + 16 address + 3 space + two 8-bit SECDED fields |
| `u_cmd_cdc_fifo` | To core | 30 × 8 | Low 30 bits of the command write |
| `u_tok_in_cdc_fifo` | To core | 20 × 16 | Input record, checked against the 512-token vocabulary |
| `u_tok_out_cdc_fifo` | To host | 20 × 16 | 9 token + 9 position + answer and last flags |
| `u_logit_cdc_fifo` | To host | 41 × 16 | 9 vocabulary index + 32 signed score |

1. **Load.** A stream beat or a register-assembled word enters the same DMA path. SECDED covers the two payload halves. The core also maintains a word count and CRC-32. The [77-macro run](taalas_soc77_20261223.md) loaded 58,905 words with CRC `0x0f61720f`.
2. **Start.** The host submits lengths and prompt IDs. The engine clock is gated by the [ICG](../rtl_v3/taalas_icg_cell.sv). The test controller runs on the ungated core clock. The [TAP](../rtl_v3/taalas_jtag_tap_ctrl.sv) crosses its MBIST start event through a toggle synchronizer.
3. **Observe.** Logits and retired tokens have independent backpressure. T1–T8 exercise the control plane, test access, MBIST, DMA protection, inference, watchdog recovery, thermal control and KV error injection. [Testbench](../uvm_tb/vcs/commercial_soc/tb_commercial_soc.sv) · [Coverage scope and open host diagnostic](taalas_soc77_20261223.md)

**Coverage scope.** The [combined report](../results/taalas_20261223_soc77.json) includes both the live T1–T8 test and a full-depth MBIST run. URG reports 94.46% line coverage across module definitions and 87.84% for the SoC top. VCS used tmerge and simulation wrappers for the 128-bit compute SRAMs. Both builds logged a host-shell `Bad fd number` diagnostic that remains open. These tests used no SDF.

The [27 December RTL regression](taalas_soc77_20261227.md#what-actually-ran) measured 92.41% line coverage at the testbench hierarchy. Its seven-bit IRQ status register returns zero in all 25 reserved bits. The regression retains the shell diagnostic in its [receipt](../results/taalas_soc77_gpl_20261227.json).

The [SDC](../pnr/asap7/soc.sdc) groups HOST, CORE and TCK as asynchronous in functional mode. The review view retains crossing paths. Clock groups by themselves cannot verify the synchronizers or the FIFO protocol.

## One token through the machine

[Open the decoder diagram](figures/decoder.svg) · [State machine](../rtl_v3/taalas_stories260k_top.sv) · [Pipeline timing](stories_pipeline.md)

| Operation | Data shape or state | Checkpoint to inspect |
|---|---|---|
| Embedding and normalization | 64 signed Q16.16 values. The square root can use radix 4. | `EMBED_PRIME`, `NORM_SUM`, `ROOT`, `RECIP`, `NORM_APPLY` |
| Projection | Four rows × 16 activations per beat, with a shared Q24 rescaler | `FETCH`, `DOT`, `EMIT` and the retiring row tags |
| Attention | Q has 64 components, K and V each have 32. RoPE rotates Q and K. Four groups each serve two query heads sharing a KV head of dimension 8. | `ROTATE`, `STORE`, `SCAN`, `WAIT_ATTN` and [streaming attention](../rtl_v3/taalas_flash_decode_attention.sv) |
| Feed-forward | Gate and up each emit 172 active values. Four zeros pad the input to 176 for 16-wide beats. | `ACT` and the `DOWN` projection |
| Output | After layer 4, the final normalization feeds a 512-row head. Logits stream out while the running maximum selects the greedy result. | `HEAD`, `RETIRE` and [feedback checks](stories_feedback.md) |

**KV width.** One group stores 5 × 512 positions. Each position contains 256 data bits. Enabling SECDED produces four 72-bit codewords per group, or 288 stored bits. Four groups yield 16 protected lanes. The separate 1,024-slot experiment below uses a different ring and address space.

**Accuracy.** Compare the [RTL runs](../results/taalas_20261218_stories260k_int8_int10.json) against the matching fixed-point model. The [five-format study](../results/taalas_20261218_stories260k_quant_benchmark.json) is a separate software experiment. On its 1,536 positions, mixed 3/6-bit PTQ matched FP32 top-1 on 1,218 positions (79.30%). The high agreement of the INT10-head decoder cannot be assigned to the low-bit kernel.

## Reading the physical results

The 77-macro SoC reached a [saved CTS database](../results/taalas_soc77_split_cts_20261228.json) on the first legalized setup repair. The [comparison](atlas/repair.svg) explains why the candidate with six fewer failing endpoints was rejected. The first FF global route stopped under the memory guard before it produced a guide. The [29 December IHP traces](atlas/routing.svg) concern two separate 130 nm decoder layouts.

[Open the floorplan](figures/memory.svg) · [Open the weight study](figures/weights.svg) · [Implementation stages](taalas_soc_map_20261224.md)

| Macro type | Count | Allocation |
|---|---:|---|
| 2,048 × 128 | 21 | 12 KV, 8 weights, 1 rotation table |
| 512 × 128 | 12 | Remaining KV depths |
| 2,048 × 39 | 36 | 16 embeddings, 2 scales, gamma, sigmoid and 16 MBIST |
| 256 × 32 | 8 | Extra head bit planes |

The 53-macro raw decoder gains eight KV macros with ECC. Adding the 16 test macros gives 77. The [coordinate file](../pnr/asap7/soc_macros.tsv) uses nanometres from the lower left. Pin sides face inward. The [fixture](../pnr/asap7/soc_floorplan.tcl) tests positions and constraints. The [mapped design entry point](../pnr/asap7/soc_pdn.tcl) requires functional logic before building the power grid.

- **Three-clock SoC.** The [mapped inventory](../results/taalas_soc77_mapped_20261227.json) contains all 77 SRAMs, including four per dedicated MBIST bank. The [functional design](taalas_soc77_20261227.md#physical-handoff) passed netlist link, PDN generation and global placement. The snapshot preserves the hashes connecting each of those stages.
- **IHP.** The [four-layout sweep](../results/taalas_20261218_weight_arch_sg13g2.json) and [18 December route](../results/taalas_20261218_arch5b_full_signoff.json) use different floorplans. The latter supplies the [density maps](fixed/layout.svg) and [bit-11 logic cone](fixed/cones.svg). Its earlier 272 mW estimate predates the hardened VCD analysis. The [subsequent VCD audit](../results/taalas_20261219_commercial_readiness.json) reports 35.7 mW with port-only annotation and 67.8 mW after annotating 49,228 pins. Use the latter for activity-based comparisons.
- **ASAP7.** The [post-route receipt](../results/taalas_20261220_asap7_7nm_signoff.json) records a TT SDF activity point at 714.286 MHz. Dividing 42.9 mW by 1,024 MACs per cycle and that rate gives about 58.7 fJ/MAC at full issue. The 1 ns target still misses setup at all three logic corners. The SS check also misses recovery. A clean DRC count and functional SDF vectors do not prove timing closure at 1 GHz.
- **Equivalence.** The 48,321-point decoder proof compares `mapped.v` to `grt_logic.v` with SRAMs treated as black boxes. A full-SoC RTL-to-routed comparison, scan coverage and extracted timing remain separate deliverables.

### Scan and equivalence

[Design Compiler and Formality](../results/taalas_20261219_commercial_readiness.json) used the `class.db` library for these scan experiments. Both blocks reported zero post-DFT rule violations, zero failures, zero aborted points and zero waivers.

| Standalone block | Scan cells | Chains | RTL to scan netlist |
|---|---:|---:|---:|
| MBIST controller | 91 / 91 | 2 | 206 passing points |
| Link trainer | 1,627 / 1,627 | 4 | 1,888 passing points |

These counts describe scan insertion and functional equivalence. ATPG fault coverage needs a separate measurement. The [600 ps ASAP7 MBIST run](taalas_mb600_20261223.md) has a different implementation and comparison point count.

## Multi-die transaction paths

[Open the scale studies](figures/fabric.svg) · [Retirement protocol](c2c_partition_retirement.md) · [Fault isolation](kv_clear_and_ecc_review.md)

In the [HC1 four-partition test](../results/taalas_20261218_multidie4x8_depth1024.json), each die owns eight layer tiles. For user 63, slots 0–3 remain pinned. Positions 1,024 and 1,025 replace slots 4 and 5, then the write pointer advances to 6. The test injects a single-bit error at die 3, layer 31 and a double-bit error at die 2, layer 23. It checks containment and continued progress for user 62.

In the [HC2 cluster](../rtl_hc2/taalas_hc2_multichip_cluster_top.sv), a hop pops a flit only when the transmit side can accept it and outstanding acknowledgements have cleared. The [link controller](../rtl_hc2/taalas_hc2_c2c_llr_serdes_ctrl.sv) carries a 64-bit payload, 8-bit sequence and 16-bit CRC. A double-error indication forces the forwarded payload to zero. The MXFP4 lanes expose FP32 outputs independently. The [link trainer](../rtl_hc2/taalas_c2c_link_trainer.sv) has its own [verification harness](../uvm_tb/vcs/c2c_link_trainer/).

## RTL map

The following index groups source files by role. It does not imply that a single elaborated hierarchy contains every unit.

- **Inference**

  [stories260k top](../rtl_v3/taalas_stories260k_top.sv) · [stories sram](../rtl_v3/taalas_stories_sram.sv) · [flash decode attention](../rtl_v3/taalas_flash_decode_attention.sv) · [int8 dot](../rtl_v3/taalas_int8_dot.sv) · [scaled argmax](../rtl_v3/taalas_scaled_argmax.sv) · [vocab projection](../rtl_v3/taalas_vocab_projection.sv) · [vocab projection4](../rtl_v3/taalas_vocab_projection4.sv)
- **Host and protection**

  [stories260k soc top](../rtl_v3/taalas_stories260k_soc_top.sv) · [async cdc fifo](../rtl_v3/taalas_async_cdc_fifo.sv) · [reset sync](../rtl_v3/taalas_reset_sync.sv) · [sram secded ecc](../rtl_v3/taalas_sram_secded_ecc.sv) · [icg cell](../rtl_v3/taalas_icg_cell.sv) · [sram mbist ctrl](../rtl_v3/taalas_sram_mbist_ctrl.sv) · [jtag tap ctrl](../rtl_v3/taalas_jtag_tap_ctrl.sv) · [dvfs pvt controller](../rtl_v3/taalas_dvfs_pvt_controller.sv)
- **Layer compute**

  [via mask rom macro](../rtl_v3/taalas_via_mask_rom_macro.sv) · [3b6b wired mac array](../rtl_v3/taalas_3b6b_wired_mac_array.sv) · [mxfp4 hc2 mac lane](../rtl_v3/taalas_mxfp4_hc2_mac_lane.sv) · [group dequant scale unit](../rtl_v3/taalas_group_dequant_scale_unit.sv) · [lora sram overlay engine](../rtl_v3/taalas_lora_sram_overlay_engine.sv) · [rmsnorm engine](../rtl_v3/taalas_rmsnorm_engine.sv) · [rope cordic unit](../rtl_v3/taalas_rope_cordic_unit.sv) · [swiglu ffn pipe](../rtl_v3/taalas_swiglu_ffn_pipe.sv)
- **State and transport**

  [kv cache manager](../rtl_v3/taalas_kv_cache_manager.sv) · [kv sram bank sg13g2](../rtl_v3/taalas_kv_sram_bank_sg13g2.sv) · [sram 6t banked macro](../rtl_v3/taalas_sram_6t_banked_macro.sv) · [ecc bist scrubber](../rtl_v3/taalas_ecc_bist_scrubber.sv) · [token pipe noc router](../rtl_v3/taalas_token_pipe_noc_router.sv) · [pcie csr ctrl](../rtl_v3/taalas_pcie_csr_ctrl.sv)
- **HC1 integration**

  [hc1 layer tile](../rtl_v3/taalas_hc1_layer_tile.sv) · [hc1 chip top](../rtl_v3/taalas_hc1_chip_top.sv) · [hc1 32layer reticle top](../rtl_v3/taalas_hc1_32layer_reticle_top.sv) · [stage20 soak top](../rtl_v3/taalas_stage20_soak_top.sv)
- **HC2 and link blocks**

  [hc2 multichip cluster top](../rtl_hc2/taalas_hc2_multichip_cluster_top.sv) · [hc2 disagg sram fabric](../rtl_hc2/taalas_hc2_disagg_sram_fabric.sv) · [hc2 c2c llr serdes ctrl](../rtl_hc2/taalas_hc2_c2c_llr_serdes_ctrl.sv) · [hc2 moe mla router](../rtl_hc2/taalas_hc2_moe_mla_router.sv) · [c2c link trainer](../rtl_hc2/taalas_c2c_link_trainer.sv)

[Return to the project](../README.md) · [Figure sources and regeneration](figures/README.md)

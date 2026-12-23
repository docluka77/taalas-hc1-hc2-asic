# Stories260K INT10 commercial front end on a shared server

The [measurement record](../results/taalas_20261223_commercial_front.json) uses source commit `62cd5bc`. DC elaborated the single-clock decoder with `MAC_ROWS=4`, `HEAD_BITS=10`, `OPT_KV_ECC=0` and `OPT_SQRT_RADIX4=0`. The original [600 ps MBIST run](taalas_mb600_20261223.md) and the staged full-chip routing queue remain separate.

## Input validation

The [NLDM check](../pnr/asap7/check_stories_nldm.py) reads the 15 individual RVT files and the four nominal RAM files. It checks the cell sets, bus types, bounds, signal directions, clock references and timing groups. Each of the three RVT corners has the same 202 cell names. Standard cells use ps. The SRAM libraries use ns at 0.70 V and 25 °C in all three views. The public INVBUF filenames end in `220122`, but the internal Liberty group names end in `211120` at every corner. Look up the group declared in the view. The [negative tests](../pnr/asap7/test_stories_nldm.py) reject 28 corruptions of the RAM views, including a missing hold arc and an incorrect related clock. All mutations stay in memory.

| Master | Planned instances | Address width | Data width |
|---|---:|---:|---:|
| fakeram_2048x128 | 17 | 11 | 128 |
| fakeram_512x128 | 8 | 9 | 128 |
| fakeram7_2048x39 | 20 | 11 | 39 |
| fakeram7_256x32 | 8 | 8 | 32 |

The plan accounts for 4,885 non-clock input pins, 4,236 output pins and 53 clocks, totaling 9,174. The receipt separates this static check from the instance counts obtained by elaborating the design.

## Commercial tool results

DC X-2025.06-SP4 initialized and listed `read_lib`, `write_lib`, `compile_ultra` and `insert_dft`. The [conversion test](../pnr/asap7/probe_dc_lib.tcl) used the SS INVBUF view. DC reported `LCSH-3`, loaded zero libraries and emitted no DB despite an exit status of zero. The first attempt used the filename stem for lookup. A second attempt parsed the internal group, confirmed the `211120` suffix, encountered the same `LCSH-3` and returned status 2. The probe requires 37 INVBUF cells and a nonempty DB. The [front-end pass](../pnr/asap7/dc_stories_front.tcl) uses technology-independent logic with four explicit memory interfaces. It never selects substitute cells for ASAP7 mapping.

DC analyzed and linked the design and emitted a technology-independent DDC after 710.7 seconds of wall time, including ten pauses. It reported 204 top input bits and 68 output bits. The [instance check](../pnr/asap7/check_dc_macro_names.py) matched all 53 paths, masters and pin counts with the [layout table](../pnr/asap7/stories_macros.tsv) using only hierarchy separator normalization. It does not alter any design names or provide matching directives to Formality.

The DC design report still contains 31 feedthroughs, 109 non-driving cells, 76 power or ground connections, eight same-cell multiple-pin connections, four black-box declarations and 285 unloaded nets. The receipt retains the analysis warnings, including 52 signedness conversions and two assignments to the local input argument of the division function. Review these diagnostics during mapping. The DDC preserves explicit SRAM interfaces and contains no mapped timing evidence.

ICC2, ICC2 Library Manager and Fusion Compiler X-2025.06-SP1-T-20250922 initialized. The [command listing](../pnr/asap7/probe_physical.tcl) establishes shell availability only. An initial FC launch lacked the Cyrus SASL runtime. The repeat used the matching open-source runtime in the job's library search path. The commercial installation and license settings remained unchanged. The [Library Manager probe](../pnr/asap7/probe_lm_lib.tcl) confirmed the missing Library Compiler executable with `LMUI-018`. The separate technology LEF attempt in an empty workspace returned `LEFR-012`. A usable physical technology workspace remains unverified.

## VCS and URG X-2025.06-SP1

The [decoder regression](../pnr/asap7/check_stories_vcs.sh) used the existing reference image and scored every logit at eight positions. All 58,905 words loaded. Eight tokens, 4,096 logits and 8,704 cycles of backpressure matched. The simulation used 100 fs resolution without SDF.

The [three-clock SoC test](../pnr/asap7/check_soc_asap7.sh) exercised `OPT_KV_ECC=1`, the ASAP7 RVT clock gate and simulated SRAM. The new [testbench branches](../uvm_tb/vcs/commercial_soc/tb_commercial_soc.sv) flip the same stored bits in the first 128-bit bank as the existing SG13 and portable tests. The partial run stopped after T3. The full run completed T1 through T8 with 35 matching CSRs, 29 driver operations and zero reported timing violations. The DMA image CRC-32 was `0x0f61720f`. Three single-bit errors were corrected and one double-bit error was blocked. The generated tokens were 403, 407, 261, 378, 432, 383, 286 and 261. During T8 the cache corrected two reads and signaled one double error through IRQ 5. The four MBIST banks in this configuration are behavioral arrays.

The [URG hierarchy audit](../pnr/asap7/check_soc_urg.py) found 61 compute RAM paths. A 288-bit ECC row requires three 128-bit banks, compared with two for the 256-bit raw row. The four KV groups each gain one 2048-deep and one 512-deep bank. This yields counts of 21, 12, 20 and 8 in the table's order. Four in-memory corruptions covering missing, duplicate, wrong-size and wrong-parent instances were rejected. A future SoC floorplan needs separate placement for the additional banks. No inferred coordinates are assigned here.

The C2C section of the [commercial regression](../scripts/run_commercial_vcs.sh) sent and received 96 frames with six replays, five CRC detections, one retrain at each end and zero residual errors.

| Test | X-Prop tmerge assignments | RTL records marked NO | Hierarchy line | Module definition line | Top RTL module line |
|---|---:|---:|---:|---:|---:|
| SoC | 1,224 / 1,253 | 0 | 93.26% | 94.76% | 88.61% |
| C2C | 110 / 114 | 0 | 81.84% | 89.60% | 85.19% |

The three SoC and one C2C records marked NO belong to the testbenches. Assignment counts and source records have different denominators. Each VCS build also emitted a host-shell `Bad fd number` diagnostic. All three clean directories produced runnable binaries. The verdicts require the simulator results, explicit pass markers and expected counts. The warning remains open. The URG reports cover one full test per design. They provide no timing or physical signoff.

The software-only HIL run checked 35 registers against RTL with zero mismatches and exercised 12 driver operations. No hardware-assisted HIL claim is made for that run.

## Scheduling and scope

The 14 supervised attempts, including failures, ran in an isolated Linux project on NFS. The launcher restricted each process tree to one logical CPU on a 384-CPU host and serialized EDA invocations with a file lock. It disabled GPU access for the jobs, set nested parallelism and build jobs to one, and kept temporary outputs under the project. The supervisor checks load, available memory, memory stalls, swapping, idle time and I/O wait. It defers launches at a one-minute load of 307.2 or more or less than 30% idle CPU. An early implementation stopped two elaborations on pressure. The subsequent launcher pauses its own process group on short excursions and resumes after recovery. Prolonged pressure or an RSS trip terminates the job. Group RSS is sampled, so a configured trip level is not a kernel memory reservation. Each process also has an 8 GiB virtual address-space ceiling.

The maximum sampled process group RSS was 1,683,860 KiB. The largest child high-water mark was 1,716,752 KiB. The supervisor found no remaining active session members after any attempt. The evidence is limited to the stages shown in the receipt. The predictive ASAP7 platform and nominal RAM timing views do not establish foundry signoff. No new technology-mapped full-chip netlist, inserted scan chain, ATPG coverage, extracted timing or physical signoff is claimed here.

## Reproduction

Use a separate empty directory for each commercial shell and a configured external tool environment. Keep libraries, test vectors and tool products outside the checkout. The project-specific launcher supplies the CPU affinity, log and cache paths, and resource monitoring. The repository scripts below use portable environment variables in place of host paths. They retain the measured inputs and test criteria.

```bash
export P1_REPO=/absolute/path/to/repo
export ASAP7=/absolute/path/to/ORFS/flow/platforms/asap7
export P1_VECTORS=/absolute/path/to/reference_files
export P1_INVBUF="$ASAP7/lib/NLDM/asap7sc7p5t_INVBUF_RVT_SS_nldm_220122.lib"
F="$P1_REPO/pnr/asap7"
python3 -B "$F/check_stories_nldm.py" "$ASAP7/lib/NLDM"
python3 -B "$F/test_stories_nldm.py" "$ASAP7/lib/NLDM"
export P1_RVT_TIMING="$ASAP7/verilog/asap7_rvt_vcs_timing.v"
mkdir db_probe dc_front lm_probe lm_import fc_probe icc2_probe rtl_test soc_test
(cd db_probe && dc_shell -f "$F/probe_dc_lib.tcl")
(cd dc_front && dc_shell -f "$F/dc_stories_front.tcl")
python3 -B "$F/check_dc_macro_names.py" dc_front/macros.tsv
(cd lm_import && icc2_lm_shell -f "$F/probe_lm_lib.tcl")
(cd lm_probe && icc2_lm_shell -f "$F/probe_physical.tcl")
(cd fc_probe && fc_shell -f "$F/probe_physical.tcl")
(cd icc2_probe && icc2_shell -f "$F/probe_physical.tcl")
(cd rtl_test && bash "$F/check_stories_vcs.sh")
(cd soc_test && bash "$F/check_soc_asap7.sh")
python3 -B "$F/check_soc_urg.py" soc_test/urgReport/hierarchy.txt
```

The VCS runner verifies the hashes of the image, token stream, full logits and the two external RAM models before compilation. The three DC macro declarations come from the platform's SystemVerilog views. The fourth declaration is taken from the existing [mapping recipe](../pnr/asap7/synth_stories.sh). The generated interface was compared byte for byte with the one used by DC.

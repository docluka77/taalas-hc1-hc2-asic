# ASAP7 INT10 SoC synthesis and staged implementation

## Scope

The two jobs have different tops. The completed 53-macro decoder map contains 964,513 cells. Yosys reported 117,841.771080 µm² for logic, with all four SRAM areas unknown. The 77-macro job uses the full three-clock SoC, the ECC-enabled core, four 4096 × 16 MBIST banks and one native RVT clock gate. See the [machine receipt](../results/taalas_20261224_soc_map.json) for the observed stage boundaries. The [previous placement fixture](taalas_soc77_20261223.md) exercised the macro geometry and constraints only.

## Tool check

The 24 December ICT probe verified the 24 tool files and 32 platform files against their staging manifests. Yosys 0.53+81 (86282027c) loaded the slang plug-in and printed the SystemVerilog front-end options. ABC 1.01 and OpenROAD v2.0-17598-ga008522d8 started successfully. This checks executable and plug-in loading. Synthesis requires an independent mapped-netlist receipt.

## Build

Use the pinned ORFS platform at `67451f6d240b9b2f66367c4e80b6fbc99d8d62b9`. Set `ASAP7` to its platform directory and `OPENROAD` to the executable. Put compatible `yosys` and `yosys-abc` on PATH and install the matching slang plugin. Use an external build root with sufficient storage and a fresh directory per step. On a shared host, run each command under the project's resource supervisor.

1. Check versions with `yosys -V`, `yosys-abc -s -c version`, `yosys -m slang -Q -p 'help read_slang'` and `"$OPENROAD" -version`. Set `FLOW` to the absolute path of [pnr/asap7](../pnr/asap7/). Run `python3 -B "$FLOW/test_soc_stage.py"` with an external temporary directory to exercise the file and metadata checks.
2. Run `python3 -B "$FLOW/synth_soc.py" pilot` in the pilot directory. The default MBIST controller exercises the same front end, reset mapping, joined SS Liberty and ABC flow. Its cell count does not describe the full SoC.
3. Run `python3 -B "$FLOW/synth_soc.py" elaborate` and then `python3 -B "$FLOW/synth_soc.py" map` in separate directories. Both use `MAC_ROWS=4`, `HEAD_BITS=10`, `OPT_KV_ECC=1`, `OPT_SQRT_RADIX4=1`, `MBIST_NUM_BANKS=4`, `MBIST_ADDR_W=12` and `TAALAS_STORIES_ASAP7`. They compare the RAM instance names and masters against the [placement plan](../pnr/asap7/soc_macros.tsv). The counts are 21 × 2048×128, 12 × 512×128, 36 × 2048×39 and 8 × 256×32.
4. In each subsequent directory run `python3 -B "$FLOW/soc_stage.py" STAGE ABSOLUTE_PARENT_DIRECTORY` with the predecessor from the table. Use the same GRT checkpoint for all corners and DRT. Keep logs, netlists, libraries and physical databases outside Git.

| Stage | Parent | Main outputs |
|---|---|---|
| floorplan | map | linked design, placement and power grid in `floorplan_pdn.odb` |
| gpl | floorplan | `gpl.odb` |
| cts | gpl | `placed_cts.odb` and clock report |
| grt | cts | `grt.odb`, route segments and guides after FF hold repair |
| sta_ss, sta_tt, sta_ff | grt | max, min and SRAM input hold reports using estimated RC |
| drt | grt | `routed.odb` and `routed.v` only on complete routing with zero markers and an empty DRC report |

## Checks and interpretation

[Synthesis](../pnr/asap7/synth_soc.py) counts assertion monitors before removing them from the hardware pass. It uses `synth -noabc`, `dfflegalize`, the [polarity-correct DFF map](../pnr/asap7/asap7_dff_techmap.v) and the decoder's [light ABC script](../pnr/asap7/synth_stories.sh). The receipt records source and netlist digests. [Stage handoff](../pnr/asap7/soc_stage.py) checks the expected top, mapping, hashes and predecessor. [Physical import](../pnr/asap7/soc_pdn.tcl) checks 77 macro positions, 12,798 signal pins, 154 power pins and three clocks. The [functional SDC](../pnr/asap7/soc.sdc) keeps reset release timed. Implementation uses HOST 5000 ps, CORE 2500 ps, TCK 20000 ps and 0.95/1.05 derates. Routing uses M2–M7 for signals and M3–M7 for clocks with the existing 0.25 capacity reduction.

A completed timing report may contain violations. GRT estimates do not establish extracted timing. ASAP7 is predictive and all three RVT corners share nominal SRAM models. Full-chip scan, zero-waiver equivalence, post-route extraction, SDF inference, activity-based power and IR/EM each require separate evidence.

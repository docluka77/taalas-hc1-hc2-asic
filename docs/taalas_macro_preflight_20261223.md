# Stories260K physical preflight on rgsver, 23 December 2026

The [run receipt](../results/taalas_20261223_macro_preflight.json) records a geometry check and a seven-cell timing probe. Whole-chip mapping was still waiting for resources at the snapshot. The experiment used the Tier 1 INT10 design with four MAC rows from `5f2dcb7`. The existing job kept its original checkout. The earlier [GRT study](taalas_asap7_7nm_physical_signoff_20261220.md) concerns a different revision.

## What changed

The [placement table](../pnr/asap7/stories_macros.tsv) preserves both Y coordinates in nanometres. Slang elaboration recovered all 53 instance names and masters. The [geometry checker](../pnr/asap7/check_macro_plan.py) compares them one to one, reads each signal rectangle from the official LEFs, and checks the entire set of 1,378 macro pairs with 2.16 micrometre halos. All signal pins are on M4. The horizontal track centres follow `12 + 48n` nm. A 540 nm placement step does not preserve this phase.

Three bands moved up by 1,080 nm. The shift is two placement steps and 22.5 track pitches. The X coordinates, orientations, core area and routing capacity are unchanged.

| Legacy Y (nm) | New Y (nm) | Macros | Formerly off-centre signal pins |
| ---: | ---: | ---: | ---: |
| 27,000 | 28,080 | 8 | 2,160 |
| 469,800 | 470,880 | 8 | 1,372 |
| 664,200 | 665,280 | 10 | 920 |

OpenROAD independently read back 9,174 signal centres from the transformed ITerms and the actual M4 track grid. Off-centre counts fell from 4,452 to zero. Both layouts had a minimum core margin of 16.20 micrometres, minimum pairwise separation of 18.64 micrometres in the maximum-axis metric and minimum halo gap of 14.32 micrometres. The previous coordinates failed the same checker. A substituted SS log at the TT input was rejected.

All 106 VDD/VSS terminals had the expected net names after global connection. These checks establish geometric alignment and logical supply binding. They do not establish routable access points, physical supply connectivity, PDN integrity or DRC closure.

## Corner isolation

One combined load of the unmodified views emitted 28 STA-1111 conditional arc mismatches and eight STA-1140 duplicate memory library warnings. The [corner loader](../pnr/asap7/stories_corners.tcl) now starts from one RVT corner per process and reuses the one nominal 0.70 V, 25 C SRAM view. It uses the official FF SIMPLE 250407 target. The 211120 filename in the pinned platform is a link. No Liberty timing tables were edited.

The fixture connects only the clock of each macro. A separate diagnostic path from input a to output y traverses all seven implicated XOR, XNOR and half-adder types. The [SDC](../pnr/asap7/stories.sdc) uses ps and fF, 2,500 ps period, 35/15 ps uncertainty, 250 ps IO delays and 0.95/1.05 derates. The following are input-to-output arrival times including input delay, with an ideal clock and no extracted RC.

| Process | Max arrival (ps) | Min arrival (ps) | STA-1111 | STA-1140 | STA-1212 |
| --- | ---: | ---: | ---: | ---: | ---: |
| SS | 840.775 | 483.226 | 0 | 0 | 10 |
| TT | 630.356 | 405.474 | 0 | 0 | 10 |
| FF | 515.286 | 358.936 | 0 | 0 | 10 |

Each process retained seven output-origin arc warnings in FAx1 and three in HAxp5. Their relevance to the mapped and routed designs requires checking actual cell use and arc coverage. The probe tests the existence of the exercised paths only. No full-chip timing or frequency conclusion follows. The failed first relative Tcl include was corrected using an explicit flow directory.

## Reproduction

Use the [pinned ASAP7 platform](../pnr/asap7/README.md), Yosys with Slang and OpenROAD. From the repository root set `ASAP7` to an absolute platform path and `RUN` to an existing, empty external directory. Launch from a single allocated CPU. Run each OpenROAD stage in a fresh directory.

```bash
set -euo pipefail
export STORIES_FLOW="$PWD/pnr/asap7"
export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 MKL_NUM_THREADS=1 NUMEXPR_NUM_THREADS=1
unset MAPPED_V
"$STORIES_FLOW/synth_stories.sh" "$RUN/elab" elaborate
python3 -B "$STORIES_FLOW/check_macro_plan.py" "$ASAP7" "$RUN/elab" "$RUN/plan"
export MACRO_PLAN="$RUN/plan/plan.tsv"
for c in ss tt ff; do
    mkdir "$RUN/$c"
    (cd "$RUN/$c" && STORIES_CORNER="$c" openroad -threads 1 -no_init -exit "$STORIES_FLOW/stories_floorplan.tcl" >openroad.log 2>&1)
done
mkdir "$RUN/legacy"
awk 'BEGIN{OFS="\t"} !/^#/ {print $1,$2,$3,$4,$6}' "$STORIES_FLOW/stories_macros.tsv" >"$RUN/legacy/plan.tsv"
if (cd "$RUN/legacy" && STORIES_CORNER=ss MACRO_PLAN="$PWD/plan.tsv" openroad -threads 1 -no_init -exit "$STORIES_FLOW/stories_floorplan.tcl" >openroad.log 2>&1); then
    exit 1
fi
python3 -B "$STORIES_FLOW/check_stories_views.py" "$RUN"/{ss,tt,ff,legacy}/openroad.log
```

The separate full-netlist branch of [stories_floorplan.tcl](../pnr/asap7/stories_floorplan.tcl) requires `MAPPED_V` set to the complete mapped Verilog. Set `STORIES_CORNER=ss` for that first floorplan. It checks all 53 actual block names and masters, cuts rows, places IO pins, inserts taps and generates the PDN before writing `floorplan_pdn.odb`. This branch has not run on the pending map. A macro-only fixture never exports an ODB. Preserve separate processes for subsequent placement, CTS, GRT, DRT and extracted per-corner STA.

## Concurrent IHP work

The surviving T6 job reached 10% **within optimization iteration 2** with 1,753,092 interim markers. The last complete pass ended at 1,759,504, down from 2,512,094. Fixed-width parsing reproduced both totals exactly, including adjacent Via1 and Metal2 fields. Metal2 had 1,386,256 markers after pass 1. Its shorts dropped from 1,299,470 to 1,042,932 while spacing violations rose from 306,763 to 343,192. These are router diagnostics during optimization. No final DRC or completion time is inferred.

The one-CPU name extraction and sequential geometry probes shared CPU 62 with the existing two-CPU route. OpenROAD probes were limited to 0.3 CPU and 1 GiB. The original mapping queue retained its separate resource gate. Verilator passed eight commercial modules with zero warnings and the software-only CSR check matched 35 of 35 registers. No new VCS HIL or GPU run was performed.

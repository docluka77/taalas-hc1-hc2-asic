# Stories260K INT10 physical implementation after PDN

The [driver](../pnr/asap7/run_stages.py) and [OpenROAD commands](../pnr/asap7/stories_stage.tcl) extend the [53-macro floorplan](taalas_macro_preflight_20261223.md). Each row runs in a fresh OpenROAD process. The original input and the completed attempts remain intact. The [run receipt](../results/taalas_20261223_staged_route.json) separates an MBIST tool regression, a 53-macro lookup check, and the pending million-cell design.

| Step | Input | Work and saved handoff |
| --- | --- | --- |
| GPL | `floorplan_pdn.odb` | SS placement at density 0.55 with one site of left and right padding. Save `gpl.odb`. |
| CTS | `gpl.odb` | SS detailed placement, legalization, repair, CTS, propagated clock, setup repair. Save `placed_cts.odb` and `cts.rpt`. |
| GRT | `placed_cts.odb` | FF global routing, estimated-RC hold repair with a 15 ps margin, legalization, fresh global routing. Save `grt.odb`, `route.guide` and `route.segments`. |
| GRT STA | `grt.odb` and `route.segments` | SS, TT and FF in three separate processes. Restore propagated clock and estimated parasitics. Keep max, min and SRAM input min reports. |
| DRT | `grt.odb` and `route.guide` | Reload guides and run pin access, track assignment and detailed routing. Check full routing and final router marker count. Insert filler, reconnect supplies and check placement and connectivity. Export `routed.odb` and `routed.v`. |

## What lets a step advance

The driver checks the return status, correct design, corner, time units, completion markers and mandatory outputs. Each success receipt records input ancestry, SHA-256 digests, warning counts and measured results. A nonzero exit leaves a failure record in a separate attempt directory. Repeating the same command verifies the completed prefix and retries from the first incomplete stage. A changed artifact, context or source stops the run. Use an independent run directory for a changed design or flow.

The design retains the [Tier 1 SDC](../pnr/asap7/stories.sdc), 0.95/1.05 derates, M2 through M7 signal layers, M3 through M7 clock layers and the original 0.25 routing resource reduction. Both GRT reports must have zero horizontal, vertical and total overflow. The driver verifies the identity of every net across the guide and segment files and checks nonzero same-layer wire segments. Vias can terminate at M1 pins. The global placement overflow metric is distinct from router overflow.

The Stories path checks the locations, orientations, locked status, masters and supply connections of all 53 SRAMs. A live fixture on the pinned LEFs showed that a combined wildcard property filter incorrectly returned 4,938 input pins. Explicit per-instance enumeration now validates 4,236 write-data, 543 address and 106 control pins. Each of the 53 clock pins is excluded from the RAM data timing group. The fixture cannot stand in for a mapped or routed design.

An empty, existing DRC report, zero final DRT-0199 markers, a zero router violation count from `detailed_route_num_drvs` and a true `design_is_routed` result are required. A missing report fails. Timing results remain visible even when negative. The routing experiment may proceed with negative estimated slack to obtain physical evidence. A completed route has `signoff=false`. Post-route extraction, STA, SRAM timing coverage, external DRC/LVS, SDF, VCD power, IR/EM and equivalence remain independent acceptance steps.

## Running and resuming

Use the pinned predictive ASAP7 platform and OpenROAD v2.0-17598-ga008522d8. The RVT corner changes between processes. Each process uses the same nominal SRAM library at 0.70 V and 25 C. Verify the externally supplied floorplan hash against its successful producer receipt before use. Run from the repository root in a resource-controlled Linux environment with absolute external paths.

```bash
export ASAP7=/path/to/flow/platforms/asap7
export OMP_NUM_THREADS=1 MKL_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 NUMEXPR_NUM_THREADS=1
python3 -B pnr/asap7/run_stages.py stories "$FP/floorplan_pdn.odb" "$RUN/route" \
  --plan "$PLAN/plan.tsv" --expected-hash "$FP_SHA256"
```

The input basename is checked. The `mbist` regression mode accepts an external `mapped.v` for `taalas_sram_mbist_ctrl` and adds an initial floorplan and PDN step. The [replay tests](../pnr/asap7/test_stage_guards.py) use copies of the actual outputs arranged as `seed/`, `gpl/`, `cts/`, `grt/`, `sta_ss/`, `sta_tt/`, `sta_ff/` and `drt/` under a separate external directory. They inject errors only in temporary copies.

```bash
python3 -B pnr/asap7/run_stages.py mbist "$MB/mapped.v" "$RUN/mbist"
python3 -B pnr/asap7/test_stage_guards.py "$MB/mapped.v" "$RECORDED" "$SCRATCH"
```

## Server handoff

The host-specific supervisor stays outside Git in the rgsver project. It waits for the locked mapping and UVM queue and the existing floorplan producer. It checks their identities, successful states, source versions, plan, mapped netlist and floorplan hashes. It reuses upstream leases and takes a separate exclusive route lock. Only one new OpenROAD process runs at a time. On this host, each full run uses CPU 49, one worker, a read-only root filesystem, no network and no GPU. The memory limit is 18 GiB per process and 24 GiB for DRT. Admission requires another 10 GiB of available RAM beyond that limit, at least 18 GiB free disk and the existing CPU and job-count checks. Resource samples and pauses are logged. The host watcher is specific to this queue and is separate from the portable driver.

## Regression evidence

The MBIST regression used a saved 67 KiB mapped netlist, the module's 600 ps clock and 90 ps IO delays. The shared-host test was bound to CPU 62 with a 0.3 CPU quota and 1 GiB memory limit. The earlier 240 second limit interrupted DRT at 80% of its initial pass. The retry started from the same GRT database, guides and segments with a longer test-only timeout. No routing or timing check was relaxed.

CTS reported one clock root, 93 sinks and nine inserted buffers. The two global routes reported 719 and 720 nets respectively, both with zero overflow. All 720 final guide and segment net names matched. Placement overflow was 0.097945. The original limit on repair wire length triggered RSZ-0065. The remaining SS setup failures triggered RSZ-0062. The existing warnings for output-origin timing arcs (STA-1212) remain in the logs.

| GRT estimate | Worst max (ps) | Worst min (ps) | Max TNS (ps) |
| --- | ---: | ---: | ---: |
| SS | -248.191 | -71.682 | -14059.000 |
| TT | +22.737 | -17.532 | 0.000 |
| FF | +172.204 | +12.616 | 0.000 |

SS has a failing register-to-register setup path. The worst min paths in all three reports are reset removal checks originating at `rst_n_i`. The MBIST regression contains no SRAM macros. These estimates cannot establish Stories260K clock frequency or SRAM hold closure.

### Detailed route outcome

OpenROAD reported settled MBIST marker counts of 249 to 27 to 21 to 0 across the routing iterations. The final router count was zero, the DRC report existed and was empty, and OpenDB confirmed routing before and after filler insertion. The regression produced both a routed ODB and a Verilog export. These are router checks on the predictive platform. The residual estimated timing violations above remain open.

The seed floorplan snapped the core origin to 4.050 micrometres on the site grid (IFP-0028). The DRT process warned that guide files alone cannot estimate parasitics (GRT-0008). Only the three separate STA processes estimate RC, using the restored segments. It also reported a 102-pin mask net (DRT-0120). None of these warnings was suppressed.

The external test harness launched the physical steps in separate restricted containers. The Python controller then replayed the recorded outputs and passed 12 checks, including an interrupted stage, resume without rerunning its predecessors, changed database, missing guides, incorrect net identity, congestion, wrong timing corner, missing or nonempty DRC file, residual markers and incomplete routing. This replay does not count as a second physical run. The whole-chip scheduler waits for the real mapped-design PDN checkpoint.

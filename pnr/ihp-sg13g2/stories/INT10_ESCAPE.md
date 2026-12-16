# INT10 Flash branches and SRAM routing experiments

This experiment targets the four-row Stories260K implementation on SG13G2
at 20 ns. The attached int10_escape.json covers the legal placement, VCS
traces, and small routing experiments. It does not establish 50 MHz operation
after full-chip routing. No synthesizable RTL changed.

## Capacity and timing

A previous global route advertised 16,738,644 usable Metal4 resources.
Thirteen reductions from zero yielded 65,531 and six yielded 65,532.
The usable count exceeded the valid baseline of 15,494,269 by 1,244,375.
That run reported zero overflow. Reject both its capacity claim and its use
as timing evidence. The ordinary folded route reported five units of
overflow. The two runs are included as negative controls.

The previous report exposed a shared Flash branch from net58678 to
prior_acc_q. Three remote loads were 1,143 to 1,212 um away in Manhattan
distance. The ECO keeps the 26.87 um local branch and adds three
non-inverting repeaters on each remote leg. It checks the driver, four
sinks and exact cell types before disconnecting a load. The normalized
connectivity audit found zero disconnected terminals and matching signal
graphs after contracting identity cells. This check cannot prove timing or
replace sequential equivalence checking.

Area increased from 52.693804 to 52.694212 mm2 in OpenROAD. The maximum
legalization displacement was 8.2 um. The propagated clocks at placement
cover 118 SRAM and 43,303 register clocks. These are placement RC estimates.

| Liberty corner | Setup slack (ns) | Hold slack (ns) |
| --- | ---: | ---: |
| SS | 1.0590 | 0.1567 |
| TT | 4.8673 | 0.0879 |
| FF | 6.4498 | 0.0435 |

For a fresh output directory containing the matching ports checkpoint,
floor input manifest and ports.ss.max.rpt, use the standard environment in
README.md. Run from the directory containing run.sh.

    bash run.sh 10 handshake fold_flash
    bash run.sh 10 pins handshake
    bash run.sh 10 audit_power handshake
    bash run.sh 10 route_global handshake strict_m4
    python3 -B route_capacity.py "$OUT/route_global.export.log"

The folded ECO is specific to this mapped checkpoint. Keep the graph,
supply, clock and endpoint checks in the normal flow. Strict routing uses
the baseline regional adjustment and up to 75 congestion iterations.
Allowing congested exports retains guides, segments and routed estimates
for diagnosis. Any underflow, inflated usable count, missing layer, or
nonzero final overflow invalidates the strict result. Detailed routing
requires the matching export checksums and replay log. An empty final DRC
report and complete connectivity gate extraction. Inspect all three Liberty
corners with the same nominal extracted RC model. The coverage report must
have zero unannotated and zero partially annotated drivers.

## Activities and UVM

Add stories_activity.sv to the normal four-row INT10 IHP FUNCTIONAL
Stories UVM compile with tb_stories as top. No new DUT ports are needed.
Keep the normal image, case order and seeds 8600 through 8603. For each
case save sim.log and events.txt under a directory named for the case.

    for c in smoke greedy long quality
    do
        python3 -B activity_pins.py "$RUN/$c/sim.log" "$RUN/$c/activity.tsv" > "$RUN/$c/activity.json"
    done
    python3 -B trace_receipt.py "$RUN" "$VERIFIED_STORIES_RTL"

The trace check compares each full event stream against an existing replay
and checks request counts, logits, layer outputs and terminal scoreboard
status. This run reuses the previous model reference. It does not rerun
training, PyTorch inference or a gate-level simulation.

The activity monitor samples the inference window on clock edges. It
covers 203 host inputs and the functional controls, addresses, read and
write data of 118 SRAMs. Each toggle rate uses adjacent pairs of known
samples only. Unknown-only pins are omitted. A partially observed workload
can pass event replay while remaining unsuitable for power analysis.
The smoke run has complete observations on 5,881 pins over 375,673 cycles.
Greedy and quality each have 32 unobserved outputs. Long has 3,018 partially sampled pins.

## Local escape trials

Each pilot connects one port per signal in lateral order with short escapes
to a die edge. The no-grid and grid versions have different core margins
and y coordinates. Only compare shifts within a version and orientation.
The grid version includes the core ring, power stripes and macro connections.
The neighborhood contains no other logic or competing signal traffic.

To reproduce one powered trial from a fresh working directory, set SCRIPTS
to this source directory and VIEWS to the same SG13G2 view directory.

    export SCRIPTS VIEWS
    python3 -B "$SCRIPTS/access_trial.py" "$VIEWS" narrow R0 0 --trace "$RUN/smoke" --instance 'rows[0].weights.depth[0].width_bank[0].narrow.ram' > input.log
    openroad -no_init -threads 1 -exit pilot.tcl > run.log 2>&1
    python3 -B "$SCRIPTS/access_receipt.py" .

Omit both optional arguments for the no-grid pilot. For the wide macro
use wide R0 and embeddings.depth[0].width_bank[0].wide.ram. The low-activity
narrow control uses kv_group[0].cache.depth[0].width_bank[8].narrow.ram.
There are six no-grid trials followed by seven powered trials in the JSON.
The first powered trial is the low-activity control. One wide trial stopped
under a 560 MiB limit and was rerun to completion with 960 MiB.

| Powered SRAM | Shift (nm) | M2 off-center | DRC by iteration | Wire (um) |
| --- | ---: | ---: | --- | ---: |
| 4Kx16 R0 | 0 | 45 | 3, 1, 1, 0 | 9061 |
| 4Kx16 R0 | 160 | 47 | 3, 3, 3, 0 | 9064 |
| 4Kx16 R180 | 0 | 45 | 3, 2, 0 | 6561 |
| 4Kx16 R180 | -160 | 47 | 5, 0 | 6545 |
| 8Kx32 R0 | 0 | 52 | 4, 5, 2, 0 | 6524 |
| 8Kx32 R0 | -80 | 26 | 2, 1, 0 | 6524 |

All powered trials passed the local route, supply connectivity, and
nominal SPEF coverage checks including 114 or 82 signal nets per trial.
OpenROAD skipped some LEF58 enclosure checks (DRT-0349). Independent
foundry DRC and LVS remain necessary. The complete top retains the original
macro locations. The wide shift is a future floorplan experiment only.

The legacy detailed-route samples in the JSON were classified using
marker_nets.py with the matching balance.pins.tsv. Marker reports are
capped. Each marker is classified once, with supplies and unresolved
names taking precedence. The fourth sample included 7,009 M2 shorts.
6,414 involved ordinary signals of at most ten connected terminals per net.
These counts describe a different older netlist. They cannot establish
a full-design distribution or identify the root cause of each marker.

## Power and supply interpretation

Use only complete activity files. Copy the chosen activity.tsv and
activity.json into the independent routing output directory. Use each
power stage once per output directory, after the routing gates pass.

    bash run.sh 10 power_VDD route_detail
    bash run.sh 10 power_VSS route_detail

A route_global checkpoint uses estimated wire RC instead. The post-detail
power stages use the nominal SPEF. A separate instance report is required
because this Liberty setup can group SRAM power under Combinational.
The SRAM subtotal is part of the reported total. Do not add it a second time.

Assumptions include 1.20 V at TT, 20 ns, idealized 140 um bump pitches,
70 um size and bump interval 3. PDNSim reports a static drop per supply
and resistor currents. The local KV and weight traces yielded 23.50 and
966.36 uW for the same narrow macro. VDD drop changed from 0.137 to
5.62 uV. The pilot holds non-observed inputs at zero activity. Internal
switching is estimated by STA. Clock-edge samples omit glitches, package
impedance, dynamic droop and capacitance outside the test structure.
The EM data are currents without a foundry reliability limit. No full-chip
IR, EM, energy or timing signoff follows from these pilots.

## Checking intermediate congestion

    python3 -B congestion.py "$OUT"/congestion-*.rpt

Read only completed marker reports. The first folded route had 10,971
listed regions at iteration 5 with summed excess 13,433. Fifteen regions
included net58678. At iteration 50 three regions remained, then 29 at
iteration 55. The final marker file listed two regions with excess one
each while the final layer table showed five units. These metrics serve
different purposes. The strict acceptance check uses the layer tables,
never the sum from the intermediate marker reports.

## Executed checks

Both VDD and VSS passed the full placement connectivity audit on the
same post-ECO database. The next global route reproduced all seven
baseline capacities, totaling 68,553,480. Final routed timing and
overflow are intentionally absent from this placement receipt.

All four instrumented INT10 runs matched both archived traces byte for
byte, including the independently replayed baseline. UVM reported no
errors or fatals. The 40 requests included 2,240 evaluated positions,
11,200 layer outputs, 412,016,640 stage bits and 1,146,880 logits.
The long request uses 256 prompt and 257 generated tokens. It evaluates
512 positions with 256 decode intervals. All 13 pilot inputs were
regenerated byte for byte. The scripts passed 48 Python tests, five Tcl
test files and positive and negative checks on archived routing logs.

    python3 -B -m unittest discover
    for t in test_*.tcl
    do
        tclsh "$t"
    done

Set TMPDIR to an existing project scratch directory before these tests.

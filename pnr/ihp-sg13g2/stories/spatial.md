# Stories260K INT10 spatial clock tree

The implementation uses the four-row top at RTL revision `39d139b`,
118 IHP SG13G2 SRAM instances and a 9 mm square outline. The clock period
is 20 ns. Input and output delay remain zero, output load is 5 fF and the
existing asynchronous reset exception remains in place. These assumptions
need review against the eventual board and reset contract.

## Clock distribution

The original leaf taps left the bottom millimetre without a tap for its
1,258 registers. A local reassignment still left 4,646 registers farther
than 500 µm from their driver. The spatial tree starts from the legal
pre-CTS repair database. It alternates horizontal and vertical splits,
repeats the upper branches, moves planned branch points out of SRAM
interiors and serves groups of at most 12 registers from a local buffer.
Each SRAM has its own buffer. The root feed follows the fixed clock port.

The connectivity audit traced 40,357 register and 118 SRAM clocks through
9,402 non-inverting buffers. Every path has 48 buffers. Depth alone says
nothing about electrical skew. Check the propagated timing reports after
each physical change. The audit also compared all original nonclock pins
and checked the legalized signal graph after contracting identity buffers.

## Data paths and hold

The `drive` step searches the 12,000 worst slow setup endpoints within
1 ns of the constraint. It isolates weak gates driving high capacitance.
The `span` step also examines nets that never appeared on those paths.
The 230 µm cutoff corresponds to about 40 fF under the placement RC model.
The hold steps insert identity delays on the selected sink branch only.
Check setup again after every such change.

The first-pair report restricts both ends, from the numerator accumulator
to the reused divider state. The broader partial report also includes
feedback and control paths. The key report includes every source reaching
the key register bank. All three use the complete top and propagated clocks.
The separate `path_groups.py` mapped-netlist experiment omits physical
wire delay and measures endpoint groups only.

## Measured placement results

All entries are in ns with the same propagated 20 ns clock. Each row
uses the worst path in its own group, so the limiting pins can change.
The [receipts](spatial_results.json) include startpoints, endpoints, area,
map hashes and per-corner clock checks.

| Checkpoint | SS setup | TT setup | FF setup | SS first pair | SS feedback | SS key |
|---|---:|---:|---:|---:|---:|---:|
| Spatial tree | −26.6749 | −9.2057 | −2.0716 | −26.6749 | −18.5346 | −8.9104 |
| Isolate 3,948 weak drivers | −14.4687 | −5.4457 | −0.8064 | −8.6568 | −14.2341 | −2.3817 |
| First hold batch, then isolate 25,642 long nets | −13.4377 | −4.6892 | −0.8060 | −4.1039 | −5.6829 | −1.3439 |
| Rebuild deep data trees and repeat hold repair | −7.6168 | −1.1303 | +1.4897 | −4.1795 | −2.9131 | −0.7102 |
| Shorten the matrix tree and isolate register outputs | −4.7624 | −0.1293 | +1.4908 | −4.0646 | −2.4545 | −0.7102 |

The deep-tree step removed 32,160 identity buffers and inserted 43,088 in
158 data trees. Before this step the longest branch from history_valid
passed through 68 buffers. Its 2,149 loads now use a tree split along
the longer spatial dimension at each median. The limiting slow path
moved to matrix[7] feeding sums[2][47]. First-pair slack regressed by
75.6 ps in this last comparison. The complete top still misses setup.

OpenROAD found all VDD shapes connected and all VSS shapes connected at
the final placement. The normalized signal graph matched the pre-repair
clock tree after the final delay insertions.

The first hold batch added 2,208 delays to 687 branches. After the data
tree rebuild the second batch added 157 to 138 branches. At batch2, placement
hold slack is +0.0275 / +0.0871 / +0.0269 ns at SS / TT / FF. The cell
and macro area sum grew from 50.856632 to 52.768144 mm². The die outline
remains 81 mm². This area tradeoff bought 19.0581 ns of slow setup slack.

| Corner | Register max slew (ns) | SRAM max slew (ns) | SRAM allowed interval (ns) |
|---|---:|---:|---:|
| SS | 0.060594 | 0.036840 | 0.010–0.5952 |
| TT | 0.040822 | 0.024438 | 0.010–0.4760 |
| FF | 0.029641 | 0.016962 | 0.010–0.3800 |

All 484,284 register observations met the common standard-cell CLK
maximum transition of 2.5074 ns. All 1,416 SRAM observations were within
the intersected Liberty table ranges. These checks cover clock pins only.
The FF libraries use −40 °C for logic and −55 °C for SRAM.

The older map at `a169678c` finished global routing with zero overflow
and 128,879,862 µm of wire. Its global-route hold slack was negative at
all three corners despite positive placement hold. Keep its database,
guides and timing reports separate. A historical detailed routing probe
read the guides and reached pin access, with off-grid warnings on SRAM
pins. It was stopped to allocate the host to the current design.

## Preferred placement

The `shorten` checkpoint replaces 96 buffers on matrix[7] with 145
spatially grouped buffers serving 214 loads. It also isolates 3,457
register outputs with at least one load farther than 420 µm. Compared
with batch2, the cell and macro sum rises by 0.083936 mm² to 52.852080
mm². Worst hold remains +0.0275 / +0.0871 / +0.0269 ns. All clock
observations, the signal graph comparison and both supply connectivity
checks pass again. Slow setup now runs from `_2103405_` to `_2083487_`.
The 20 ns target remains open at SS and TT.

Two alternatives were rejected. Moving gates along critical paths and
adding repeaters yielded SS setup −7.8089 ns and hold −0.3439 ns.
Adding repeaters broadly to branches above 1.45 mm on the preferred
placement improved first-pair slack to −3.0780 ns but drove SS hold to
−4.0742 ns. The worst short path entered the gamma SRAM from cfg_data_i.

## Reproduction

Set MAP, VIEWS, CORNERS, OUT, OPENROAD and THREADS as in the base flow.
Start with the matching repair.odb and floor.inputs.json in a new OUT.
Use a separate directory for a different candidate. Run from the repository
root. The audit also needs repair.odb and retap.odb in OUT.

```bash
flow=$PWD/pnr/ihp-sg13g2/stories
bash "$flow/run.sh" 10 spatial
bash "$flow/run.sh" 10 drive
bash "$flow/run.sh" 10 batch1 drive
bash "$flow/run.sh" 10 span batch1
bash "$flow/run.sh" 10 fanout
bash "$flow/run.sh" 10 batch2 fanout
bash "$flow/run.sh" 10 shorten
checkpoint=shorten
bash "$flow/audit_releaf.sh" 10 "$checkpoint"
bash "$flow/run.sh" 10 audit_power "$checkpoint"
bash "$flow/close.sh" 10 "$checkpoint"
```

Set checkpoint to the saved stage to audit. For a placement-only run,
create compare_before_route before invoking close.sh. The measured path
continued from fanout to batch2. Use `run.sh 10 audit_power batch2` to
check VDD and VSS connectivity and dump the same signal pins. A power
connectivity check does not measure IR drop or electromigration.

On node02 the placement experiments used two disjoint sets of three
logical CPUs with nested library threads limited to one. OpenROAD was
v2.0-17598-ga008522d8. No RTL changed. Both archived INT8 and INT10
model replays were rechecked against the previous event streams, with
matching input manifests. No new VCS simulation was needed for these
physical edits. The graph check compares signal connectivity modulo
verified identity buffers and delay gates. It does not model gate delays.

The continuation script
checks stage completion and clock coverage, runs remaining placement hold
batches as needed, then requests global routing, detailed routing and
extraction. A file named compare_before_route in OUT stops it after
placement hold passes. Start routing explicitly after comparing options.
Global route estimates can reopen hold. Detailed routing must be complete
with an empty router DRC report before extraction. The available rule deck
produces one nominal interconnect SPEF for all three Liberty corners.
Foundry signoff requires further physical and timing checks.

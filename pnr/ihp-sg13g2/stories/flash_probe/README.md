# Flash branch routing experiment

At iteration 5 of the whole INT10 route, nine new buffers on three
parallel legs appeared in 42 local congestion markers. The corresponding
original net appeared in 15 markers at the same iteration of the earlier
folded run. Summed excess across the design changed from 13,433 to
13,533. The capacity baseline was identical across the seven layers.
Intermediate markers cannot determine final timing or route quality.

This small block compares a shared turn in the vertical channel at
x = 1796 um with the independent legs. It keeps the three adjacent
4Kx16 SRAM obstacles, the standard-cell driver and four loads, SG13G2
PDN recipe, orientation, and local track phase. The source and sink pin
coordinates come from the folded INT10 design. The local origin is at
(1209.6, 1814.4) um. Cells are legalized independently for each variant.

## Results

OpenROAD v2.0-17598-ga008522d8 ran on rgsver with one thread and a
1,100 MiB container limit for each local run. All six designs finished
with zero OpenROAD DRC markers and connected VDD/VSS. The repeat run
matched the entire results file, including DEF hashes, exactly.

| Topology | Added buffers | All signal wire (um) | Worst SS (ns) | TT (ns) | FF (ns) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Direct | 0 | 2220 | 0.50633 | 0.35051 | 0.24763 |
| Three parallel legs | 9 | 4606 | 0.83134 | 0.55814 | 0.38610 |
| Shared turn | 1 | 2222 | 0.59910 | 0.40826 | 0.28445 |
| Shared pair | 2 | 2230 | 0.69703 | 0.46970 | 0.32465 |
| Shared triple | 3 | 2243 | 0.80162 | 0.53775 | 0.37103 |
| Shared trunk | 4 | 2265 | 0.90584 | 0.60502 | 0.41663 |

Arrival time is measured from the input port through the actual driver,
branch and sink cell to the slowest of three remote output ports. All
cases use a virtual clock, 80 ps input transition, 5 fF external load
and a single nominal RC extraction read with three Liberty libraries.
The nearby buffer is also checked and reported in results.json. This
is a local interconnect experiment. It excludes other signal traffic,
the real launch and capture trees, and the rest of the logic cone.
The AOI side inputs are open. These are timing arcs only.

The direct path wins in the sparse local block. The full design exposed
a long detour on that same net. The single turn adds a physical waypoint
between the driver and the three remote taps. It deserves a full-chip
comparison because it uses 51.8% less signal wire and has 27.9% less
worst SS delay than the nine-buffer split in this test. Do not promote
the single turn without whole-design routing and STA.

The three SRAMs are physical obstacles with nine connected PG pins.
No SRAM data ports in this block have signal nets. The coverage check
allows exactly the 48 isolated SRAM A_DOUT bits and requires zero
partially annotated drivers. Every routed connection is checked by net,
instance and pin in the SPEF. This exception applies only to this block.
The full-chip coverage requirement remains zero missing drivers.
OpenROAD warns that it skips some LEF58 enclosure rules. This is not a
foundry DRC or LVS result.

## Reproduction

Use a fresh OUT, the standard VIEWS and CORNERS directories, and the
same OpenROAD build as the primary Stories flow. Run in flash_probe.

    python3 -B -m unittest test_measure
    bash run.sh
    cmp "$OUT/results.json" results.json

For a separate full placement probe, start with an empty directory
containing the checked, folded, pre-route database named folded.odb.
Use the parent Stories script directory for SCRIPTS. The following
command writes bend.odb and bend.pins.tsv in that directory.

    START=bend openroad -no_init -threads 1 -exit "$SCRIPTS/apply_bend.tcl"

The probe accepts only the expected driver, four exact taps, mapped
cell types and coordinates. It requires an empty branch name and a clear
channel. Compare normalized connectivity with graph.py against the
original folded pin dump, using the same three Liberty libraries as the
parent experiment. Keep all subsequent clock, timing, route and supply
checks separate from the nine-buffer run.

## Whole-design placement check

The placement-only run in top_probe.json used one thread on rgsver. A
first attempt at 3,200 MiB did not complete. A fresh 6,144 MiB run
completed. The buffer output landed at (1792.797, 2005.331) um. Legalization
moved cells 53.0 um in total, at most 11.5 um for one cell. OpenROAD
reported 52,693,848 square micrometres. The two new supply pins were
bound to their respective nets. This does not measure rail resistance.

The candidate has 1,228,240 signal-dump rows. The original has 1,228,239.
The only new instance is common_leg_1. Only _1326742_/B1, _1326869_/A2
and _1327120_/A2 changed nets. The driver, nearby tap, cell masters,
other signal connections and port records matched byte for byte. A
second comparison contracted the checked identity cells across three
Liberty views. Both graphs had zero disconnected terminals.

    python3 -B -m unittest test_measure test_exact_delta
    python3 -B exact_delta.py "$FOLDED/handshake.pins.tsv" "$OUT/bend.pins.tsv"

This comparison expects identical export ordering on the same OpenROAD
build. A reorder fails the check. Whole-design routing, extracted timing
and power for this branch remain unverified.

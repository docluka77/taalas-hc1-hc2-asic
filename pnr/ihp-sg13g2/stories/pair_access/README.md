# Two facing INT10 KV banks on SG13G2

The test places the actual 4K x 16 KV SRAM masters for bank 0 and bank 8
of group 0 in their original orientations. It checks the source coordinates
in the full floor log. The local origin moves by 151.2 um on x to preserve
the Metal2 phase. A local core ring feeds both banks and the 228 buffer
cells. Each of the 228 signal pins, including BIST pins, connects to one
SG13G2 buffer and a boundary port. This is a controlled access stress test.
The buffer load and port arrangement are synthetic. The real neighbors
and the traffic outside this corridor are absent.

The run uses the four-row INT10 Stories smoke trace at a 20 ns period.
The activity loader checks the source hash and full pin coverage and
selects 47 functional signals per bank. It applies each measured rate
to the macro terminal and the corresponding buffer input. Unobserved
inputs get zero activity. The two banks use independent test clocks.
The quoted arrival for each bank uses only its own clock group and
includes the propagated clock, SRAM output arc, buffer and extracted
interconnect to the boundary. These times cannot establish top-level WNS.

## Measured on rgsver (node02)

OpenROAD v2.0-17598-ga008522d8 used one thread on CPU 62 with a 1,300 MiB
container limit per trial. Every case used the same connectivity and trace.
Cases ran serially. There was concurrent host work, including RTL
simulation, so wall time is excluded. Rebuilding all 11 cases reproduced
the tested Verilog, placement commands, trace and routing Tcl byte for byte.

| Case | Requested rows | Shift per bank (nm) | Initial DRC | M2 (um) | Total (um) | SS (ns) | VDD drop (uV) | VSS rise (uV) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| t0 | 2 | 0 | 39 | 21829 | 90977 | 9.41441 | 22.9 | 48.9 |
| t1 | 2 | 160 | 48 | 21773 | 90970 | 9.38547 | 23.7 | 50.6 |
| t2 | 2 | 70 | 42 | 21813 | 90983 | 9.41755 | 22.9 | 48.8 |
| t3 | 8 | 0 | 55 | 21494 | 90947 | 9.30700 | 24.8 | 65.1 |
| t4 | 8 | 160 | 72 | 21379 | 90975 | 9.29848 | 24.7 | 64.3 |
| t5 | 4 | 0 | 40 | 21363 | 90914 | 9.32494 | 11.9 | 57.8 |
| t6 | 4 | 160 | 45 | 21329 | 90889 | 9.32411 | 11.5 | 55.9 |
| t7 | 6 | 0 | 125 | 21218 | 90891 | 9.41273 | 21.6 | 69.1 |
| t8 | 6 | 160 | 129 | 21213 | 90903 | 9.41510 | 21.6 | 62.9 |
| t9 | 4 | 160 | 62 | 21314 | 90885 | 9.35093 | 20.1 | 58.3 |
| t10 | 4 | 160 | 63 | 21330 | 90871 | 9.36340 | 18.7 | 54.1 |

The R180 bank moves left and R0 moves right. The 160 nm shifts place
A_CLK, A_MEN, A_REN and A_WEN on track centers. The 70 nm shifts
minimize the total number of pins without a track center in their
Metal2 rectangles. The counts in the DEF after legalization distinguish
the requested rows from the actual rows. In particular both two-row
seeds expanded to four rows per side. Cases t9 and t10 move the t6
buffer rows by one site height (3.78 um) toward the center and toward
the banks respectively.

All 11 detailed routes ended at zero OpenROAD markers and passed
design_is_routed. The SPEF checker matches both endpoints of each of
456 nets and rejects incomplete or missing RC. All three Liberty corners
use one nominal extraction. The power reports use TT at 1.20 V, static
analysis and idealized 140 um sources. Inspect results.json for both
rails, branch current maxima, all six per-case arrivals, DRC iterations
and DEF hashes. LEF58 enclosure rules skipped by OpenROAD still require
independent DRC. No foundry current-density limit was applied.

The four-row control-aligned case t6 reduces Metal2 length by 500 um
and the worst SS output arrival by 90.30 ps against t0. VDD drop falls
by 11.4 uV while the worst VSS rise increases by 7.0 uV. The faster t4
has more initial violations and higher worst rail drops. The full-chip
floorplan is unchanged pending an integrated comparison.

## Reproduction

Use the VIEWS and CORNERS of the parent Stories run. Set FLOOR_LOG to
the full INT10 floor.log and TRACE to the complete smoke folder with
activity.tsv and activity.json. Use fresh output directories.

    python3 -B -m unittest test_measure
    OUT="$RUN/paired" bash run.sh
    PAIR_ODB="$RUN/paired/t0/pdn.odb" OUT="$RUN/order" bash order.sh

The order check reads the same t0 checkpoint three times. It runs a
default global route and two net-order trials with seed 1701 and zero
capacity perturbation. Every run had 981,493 usable resources across
the same seven layers and zero overflow. Global wire length was
95,652 um by default and 95,589 um for both seeded trials. Both seeded
guides and segment files matched byte for byte. This small control
establishes that the router can change its output without changing
the layer capacity totals. It gives no assurance that the top will
achieve zero overflow. The local test fixes the iteration limit at
24. The independent full-chip contingency uses a limit of 110.


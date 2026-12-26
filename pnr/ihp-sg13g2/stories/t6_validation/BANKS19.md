# KV group 1 pin access at the last global-route hotspot

Both [iteration 60 markers](edge.json) overlap bank 9 of group 1 in the nine-buffer parent. This cut reproduces that bank and its facing bank 1 using the placed coordinates, 94 functional leaf masters and placements, and their own RTL activity. The crop is translated by 4,860 µm relative to the original group 0 fixture, exactly 10,125 Metal2 pitches. The test pins and external ports use the original synthetic fixture. The four long transit nets identified by the full-top audit are outside this cut. The test measures pin access and local routing cost.

## Independent effects of macro phase and four-row placement

[Raw results and input digests](banks19.json) come from four independent runs of OpenROAD v2.0-17598-ga008522d8 on rgsver, one worker on CPU 62 at a time with a 1,050 MiB memory cap. The four runs share seed 1701, zero capacity perturbation, the netlist, input activity and all 134 fixture cells. The original pair has 981,493 usable global resources. Shifting the macros by +320 and −320 nm changes that figure to 981,496. Each row-only change must preserve all seven layer capacities at the same phase. The checker rejects underflow, layer overflow and changes in any of the seven expected counts.

| Placement | Metal2 shorts by iteration | Detailed wire (µm) | Active net C (pF) | SS / TT / FF bank arrival (ns) | VDD / VSS drop (µV) |
| --- | --- | ---: | ---: | --- | --- |
| Original | 13, 4, 3, 0 | 96,550 | 0.966999 | 9.68007 / 5.82837 / 3.61506 | 23.5 / 75.5 |
| Macro shift | 8, 4, 2, 0 | 96,549 | 0.968535 | 9.66651 / 5.81972 / 3.60913 | 24.3 / 74.4 |
| Four rows | 44, 7, 3, 0, 0 | 92,004 | 0.245160 | 9.58789 / 5.77105 / 3.57763 | 22.6 / 73.9 |
| T6, both changes | 26, 3, 2, 0 | 92,014 | 0.250630 | 9.59109 / 5.77361 / 3.57904 | 22.7 / 75.8 |

All runs ended with routed signals, zero final DRC markers and 456 SPEF-annotated nets. Relative to the original, T6 reduced the SS arrival time by 88.98 ps and the sum of 94 active-net capacitances by 74.1%. Four rows alone were 3.20 ps faster at SS. Adding the macro shift aligned every control pin, lowered initial Metal2 shorts from 44 to 26 and saved one repair iteration. Two markers in the second T6 repair involved bank 1 A_ADDR[3] and the synthetic A_BIST_ADDR[6] driver. They cleared on the third repair.

The timing measurement runs from each local clock to the fixture outputs using a common extracted RC network. It cannot establish full-chip slack. The static TT estimate for T6 uses the smoke trace, with peak VDD and VSS branch currents of 1.564 and 0.8973 µA. Foundry current density limits and full-chip activity are still needed for EM qualification.

## Reproduce

Use the same VIEWS, CORNERS, FLOOR_LOG, TRACE and PLAN as the [T6 flow](../kv_t6/README.md). Set OUT to a fresh directory for each run. The first command rebuilds inputs only. The second runs the four routes. Both commands use the same placed top and library views.

```bash
OUT="$SCRATCH/inputs" bash run_banks19.sh --inputs-only
OUT="$SCRATCH/results" bash run_banks19.sh
python3 -B banks19.py "$SCRATCH/results"
python3 -B -m unittest test_banks19
```


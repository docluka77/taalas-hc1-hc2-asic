# INT10 timing investigation and integer square root

On the existing 20 ns handshake global route the SS path starts at
_2007821_ (root_bit[1]) and ends at _2024298_ (root[4]), with slack
−2.8678 ns. Instance names were resolved through handshake.pins.tsv.
The old ROOT cycle formed a bit-indexed trial root and squared it before
a comparison and mux. The revised RTL consumes the two high radicand
bits on every iteration, shifts the radicand and compares one widened
subtraction. It reuses the reciprocal divider's remainder while the
divider is idle. No cycle was added to the 32-step recurrence.

## Exactness

Suppose the prefix consumed is r²+u, with 0 ≤ u ≤ 2r. Appending two
bits d gives (2r)²+4u+d. Increment the shifted root exactly when 4u+d
is at least 4r+1. Subtract that increment cost only in the taken case.
The next residue stays between zero and twice the next root. Starting
with zero gives floor(sqrt(x)) after 32 iterations for a 64-bit x.
The old division rounding term was root[31:1] before deciding the low
bit. With the new shifting encoding, floor(sqrt(x)/2) is the entire
31-bit prefix before the last step.

Run bash formal/sqrt_step/run.sh PROOF from the repository root.
It extracts the actual RTL step. The checker leaves the 31-bit prefix,
32-bit remainder and incoming digit symbolic, assumes the invariant
and checks both branches plus the residual bound. Covers include zero
and the largest possible root and remainder. This proves the local
step, with the state sequencing tested separately by VCS.

## Standalone implementation

Run bash pnr/ihp-sg13g2/stories/root_step/synth.sh MAPPED with absolute
VIEWS (nominal SG13) and CORNERS (slow and fast SG13) directories and
Yosys/slang and OpenSTA on PATH. The two register-bounded blocks have
the same external interface. The new version instantiates the extracted
RTL step. The harness isolates the root loop and excludes reciprocal
division, controller, placement and routed capacitance.

| Measurement | Trial square | Shift/subtract |
|---|---:|---:|
| Mapped area µm² | 59,376.58 | 10,091.69 |
| SS setup slack ns | 2.6859 | 11.7000 |
| TT setup slack ns | 8.9171 | 14.6424 |
| FF setup slack ns | 12.6401 | 16.4592 |
| Minimum hold slack ns | 0.0584 | 0.0562 |

STA uses a 20 ns ideal clock, 0.1 ns input slew, zero I/O delays and
5 fF output load. This experiment cannot establish full-chip closure.
Remap and re-place the full top before judging the new critical path.
The archived handshake ODB and ongoing balance DRT predate this RTL.

## Full-model VCS/UVM comparison

Run the following from the repository root, with STORIES_MODEL set
to the Stories260K assets and VIEWS to the SG13 functional models.
Keep separate output directories for the previous and revised RTL.

```sh
for bits in 8 10
do
    python3 -B uvm_tb/vcs/run.py stories_rtl --jobs 1 --stories-rows 4 \
        --head-bits "$bits" --stories-sg13 "$VIEWS" --out "new$bits"
done
```

For each precision, the fixed-point replay passed smoke, greedy, long
and quality. Each events.txt matched the corresponding pre-change
trace byte for byte, including cycle numbers, as did model, tokenizer,
image, corpus and macro identifiers. Each configuration covered 2,240
positions, 11,200 layer outputs, 412,016,640 stage bits and 1,146,880
logits. The long request consumed 6,871,040 command-to-final cycles
for 512 positions. Its 256 decode intervals averaged 14,059.5 cycles.
This measures RTL cycles and does not establish an operating frequency.

| Comparison with independent FP32 model | INT8 | INT10 |
|---|---:|---:|
| Top-1 agreements on the 2,240 positions | 2,215 | 2,221 |
| Matching greedy prefix, two 64-token answers | 46, 64 | 64, 64 |
| Next-token correct on 1,536 targets | 1,046 | 1,047 |
| Perplexity on the same targets | 3.121357 | 3.120426 |

FP32 scored 1,048 correct and perplexity 3.121736. The INT8 divergence
at answer token 47 is also present in the reference run before the
change. Floating-point agreement and bit-exact integer replay are
different checks. These four workloads are independent of the longer
64-user partition simulations. See ../pressure/promotion.md for the
separate pre-change routing experiment.

## Full-top remap with 118 SRAMs

The [paired result](full_top.json) uses the complete four-row Stories260K
INT10 netlist. The mapper used Yosys/slang, the SG13G2 cell and macro
views, the same input delays and a 20 ns ideal clock. OpenSTA reloaded
each slow-corner design to check the worst path into every mapped root
and remainder register group. The script rejects differences in shared
input hashes, constraints, macro counts or global slack measurements.
It also verifies the mapped netlist digest against the original reports.

| SS path group | Trial square slack ns | Shift/subtract slack ns |
|---|---:|---:|
| Into root | 3.04290 | 11.80673 |
| Into remainder | 15.25197 | 11.60541 |
| Across full top | 0.42251 | 2.09123 |

The shared remainder now carries part of the calculation. Taking the
worse of the first two groups, the loop gained 8.56251 ns. Both mapped
tops were limited by Flash Decode. In the new netlist the worst SS path
runs from group 3 controls_q[0] bit 23 to run_denom_q bit 64. The ABC
mapping also changed outside the root loop. The full-top improvement
cannot be attributed entirely to the arithmetic rewrite.

| Corner | Old setup / hold ns | New setup / hold ns |
|---|---:|---:|
| SS | 0.4225 / 0.0911 | 2.0912 / 0.0902 |
| TT | 7.3297 / 0.0576 | 8.4277 / 0.0570 |
| FF | 11.6309 / 0.0387 | 12.3672 / 0.0383 |

Setup TNS was zero in each run. No slew or capacitance failures were
reported. The endpoint audit checked 7,231 tied endpoints at each
corner. Logic including boundary cells decreased from 12.606175 to
12.591514 mm². Macro area held at 33.127030 mm². Combined mapped area
decreased from 45.733205 to 45.718544 mm², about 0.032%. This is a cell
area sum within a 9 mm square outline. The earlier standalone root area
reduction does not scale to the whole chip.

The new mapped inputs match the RTL hash retained for the prior
four-suite VCS replay. The events, model, corpus, tokenizer and image
hashes were rechecked. There is no new functional change to the
Stories datapath in this remap. OpenROAD loaded the same boundary
and isolated netlists and placed all 118 macros. PDN connected
354 macro supply pins and both VDD and VSS. The failed-via check
passed. These are pre-route measurements. The older balance and
handshake databases cannot establish timing on this netlist.

For a new comparison use two distinct maps from stories_map.py and
a fresh work directory. Use absolute paths and set the same Liberty
directories as in the original maps.

```sh
P=pnr/ihp-sg13g2/stories/root_step
python3 -B "$P/probe.py" prepare "$WORK" "$OLD" "$NEW"
for side in old new
do
    sta -threads 1 -no_init -exit "$WORK/$side.tcl" >"$WORK/$side.log" 2>&1
done
python3 -B "$P/probe.py" collect "$WORK" "$OLD" "$NEW"
```

The separate partition8_users64 harness now allows 172,800 seconds,
matching partition32_users64. A 43,200 second wall limit ended a run
after the 960-position checkpoint. Keep all 64 users and 1,024 positions
and require the complete receipt before marking a run passed.

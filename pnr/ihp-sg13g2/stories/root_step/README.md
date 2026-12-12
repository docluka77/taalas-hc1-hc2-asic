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

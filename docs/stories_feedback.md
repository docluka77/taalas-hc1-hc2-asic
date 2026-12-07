# Stories260K projection drain and Flash feedback

[Regression and mapping data](benchmark_data/stories_feedback.json) ·
[Physical experiment on the preceding map](../pnr/ihp-sg13g2/stories/clock_repair.md)

## Changes

The last V issue primes the synchronous phase SRAM. Its three remaining
retirement cycles now overlap RoPE. Registers separate the product sum,
Q16 rounding and saturation, and Q8 rounding and saturation. The first
pair retires at index 5 and the last at 52. The phase order, integer
rounding order and STORE cycle are unchanged. V never stalls on the
logit interface. A future change to projection drain latency must also
update this schedule.

For a single outstanding sequence, Flash now computes the two numerator
updates in parallel and selects the result after arithmetic. Let A be the
signed 49-bit history, V the signed 16-bit value and F the unsigned weight.
The keep-history branch returns the low 49 bits of A + V × F. The other
branch takes bits 63 through 15 of A × F + V × 2³⁰ + 2¹⁴. This adds V in
the same units as the unrounded product. Arithmetic shift followed by
truncation gives the same bits for negative products. Other clients
retain the shared multiplier implementation.

## Tests

Both four-row heads passed all four Stories VCS/UVM cases with functional
SRAM models. All eight event files matched the prior revision byte for
byte. Across 4,480 positions, independent integer replay checked 824,033,280
intermediate bits and 73,400,320 logit bits. The long decode still averages
14,059.5 cycles per token. FP32 quality agreement remains 1523/1536 for
INT8 and 1529/1536 for INT10. No board speed is inferred.

The arithmetic test extracts the single-sequence expression from the RTL.
It compares 770 directed combinations and 100,000 seeded random combinations
against Python signed integer arithmetic in VCS. Shared Flash tests, the
128-sequence reuse test with resets and the serial INT10 and portable INT8
variant checks also passed. The arithmetic test samples the input space.

## Pre-layout comparison

These measurements use the same IHP views and ideal 20 ns constraints.
The sum includes mapped logic, boundary cells and SRAM footprints.

| Head | Old area (mm²) | New area (mm²) | Old SS setup (ns) | New SS setup (ns) | New TT / FF setup (ns) |
|---|---:|---:|---:|---:|---|
| INT8 | 42.8128 | 43.5774 | +2.9251 | +3.0639 | +9.1339 / +12.8326 |
| INT10 | 45.2105 | 45.9913 | +1.4021 | +0.9778 | +7.8034 / +11.9786 |

Parallel arithmetic costs area in both maps. The INT10 worst pre-layout
margin decreases. Physical timing must be checked on the new placement.
The preceding map's repaired hold margins apply only to that database.

## Reproduce

Use the model, VCS and mapping environment in the
[previous pipeline run](stories_pipeline.md#reproduction). Run the same
two four-row suites and maps on this revision. Save the original four-row
event files as OLD. Run the additional checks from the repository root.

```bash
s=uvm_tb/vcs/stories_rtl
flow=pnr/ihp-sg13g2/stories
python3 -B "$s/check_feedback.py" "$RUN/feedback"
bash "$s/check_flash_reuse.sh" "$RUN/flash"
python3 -B uvm_tb/vcs/run.py flash_pipeline torch_flash_stream --out "$RUN/shared"
bash "$s/check_variants.sh" "$VIEWS" "$RUN/variants"
for bits in 8 10; do
    python3 -B "$flow/verify.py" --bits "$bits" --views "$VIEWS" --corners "$CORNERS" \
        --mapped "$RUN/map$bits" --new "$RUN/v$bits/stories_rtl" --old "$OLD/v$bits/stories_rtl"
done
```

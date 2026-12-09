# Stories260K datapath and full-model replay

The [measurements](datapath_results.json) compare the RTL used for the
[balance route](routing.md) with the new datapath. Both maps use four
rows, IHP SG13G2, 20 ns, 5 fF output loads, ideal wires and ideal clocks.
The baseline RTL is available at 8b1c720. Physical checkpoints from that
revision remain separate. A new placement, routed clock check and
extracted timing run are required for the changed netlist.

## What changed

* RMS captures the selected X entry before squaring. Index 64 consumes
  lane 63 and VARIANCE adds its square before shifting. This uses the
  existing drain interval and preserves the original epsilon.
* Each MAC registers four groups of four products. The drain edge
  captures the final groups. They remain stable while lanes issue,
  including under output backpressure. The row mux follows the final
  addition. A residual read now uses the preceding pipeline tag.
* Flash computes four initial remainders using carry-save reduction and
  a split carry-select sum. The first-pair proof checks the actual RTL
  against a wider signed threshold search for every numerator and divisor.
* The single-sequence feedback multiplier predecodes eight radix-four
  digits on the weight edge. Sign-bit bias cancellation and the unsigned
  top correction preserve the full product modulo 2^64. Rounding occurs
  once before taking bits 63 through 15. The streaming mode retains its
  previous recurrence.

## Matched results

All entries in the timing tables are slack in ns. Positive values meet
the specified check under the stated wire and clock assumptions.
Area includes memory, boundary cells and mapped logic before placement.

| Map | Area mm² | SS setup | TT setup | FF setup | SS hold | TT hold | FF hold |
|---|---:|---:|---:|---:|---:|---:|---:|
| INT10 baseline | 45.9913 | 0.9778 | 7.8034 | 11.9786 | 0.1018 | 0.0638 | 0.0429 |
| INT10 revised | 45.7332 | 0.4225 | 7.3297 | 11.6309 | 0.0911 | 0.0576 | 0.0387 |
| INT8 baseline | 43.5774 | 3.0639 | 9.1339 | 12.8326 | 0.1152 | 0.0725 | 0.0484 |
| INT8 revised | 43.3456 | 1.0925 | 7.7808 | 11.9425 | 0.0806 | 0.0510 | 0.0345 |

| Slow endpoint or path | INT10 before | INT10 after | INT8 before | INT8 after |
|---|---:|---:|---:|---:|
| Selected square operand | — | 16.7195 | — | 16.9043 |
| Square | 2.7401 | 6.0288 | 3.7607 | 6.4805 |
| Four-product group | — | 6.2149 | — | 8.2948 |
| Running row sum | 3.6792 | 7.5590 | 4.4190 | 7.6121 |
| Selected row total | 15.8036 | 7.3173 | 17.3259 | 7.4613 |
| Flash accumulator to first pair | 5.7587 | 9.2048 | 6.0642 | 9.1551 |
| All partial remainder paths | 5.7587 | 7.1266 | 6.0141 | 7.0889 |
| Flash feedback | 4.9204 | 0.6302 | 4.7549 | 1.4163 |

The complete mapped top lost setup margin in both precisions. The worst
INT10 factor-to-denominator path traverses 46 buffers with 16.34 ns of
cell delay. The placement flow rebuilds deep trees. Track flash_denom,
flash_feedback and first_pair separately after rebuilding. The
intermediate revision 6e41a4f still used a conventional feedback multiply
and a late residual read. Its INT10 area was 46.4602 mm² and its worst
slack was 0.2218 ns.

## Verification

VCS/UVM ran smoke, greedy, long and quality with the SG13 functional
SRAM models for both head widths. Per width the 2,240 positions include
11,200 layer outputs, 412,016,640 intermediate bits and 36,700,160
logit bits. All eight event files match the corresponding baseline
byte for byte. Per-request generation and cycle statistics match too.
The long case uses 512 positions and averages 14,059.5 cycles per decode
interval. At an assumed 50 MHz this gives 3,556 tokens/s. Achievable
frequency still depends on physical timing.

Quality top-1 agreement against FP32 remains 1,529/1,536 for INT10 and
1,523/1,536 for INT8. Fixed-point perplexities are 3.12043 and 3.12136.
The bit comparisons use the fixed-point reference. Each precision also
rejected all 12 scoreboard mutations and passed 16,914 wrapper checks.
Additional runs covered the serial INT10 and portable INT8 variants,
shared Flash pipeline, two PyTorch stream seeds, and divider reuse
including 10 resets. The feedback check exercised 166,306 vectors,
including every weight code. The standalone MAC checked 4,096 beats,
including 2,172 disabled edges.

## Reproduction

Use the VCS and mapping commands in the Stories README with fresh output
directories. From the repository root run the additional checks below.
BASE and RUN contain map8, map10, v8 and v10. BASE_RTL points to the
baseline rtl_v3 directory. OUT below is a fresh scratch directory.

```sh
s=uvm_tb/vcs/stories_rtl
f=pnr/ihp-sg13g2/stories
python3 -B "$s/prove_flash_first.py" "$OUT/first"
python3 -B "$s/prove_flash_pair.py" "$OUT/pairs"
python3 -B "$s/check_feedback.py" "$OUT/feedback"
bash "$s/check_mac_groups.sh" "$OUT/mac"
for b in 10 8; do
  python3 -B "$s/test_checker.py" "$RUN/v$b/stories_rtl"
  bash "$s/check_boundary.sh" "$VIEWS" "$RUN/map$b/boundary.v" "$OUT/boundary$b"
  python3 -B "$f/path_groups.py" "$BASE/map$b" "$RUN/before$b" --sta "$STA"
  python3 -B "$f/path_groups.py" "$RUN/map$b" "$RUN/after$b" --sta "$STA"
done
python3 -B "$f/compare_datapath.py" --before "$BASE" --after "$RUN" \
  --baseline-rtl "$BASE_RTL" --views "$VIEWS" --corners "$CORNERS"
```

After clean detail and extraction, append `--extracted` to the
`routed_receipt.py` command in routing.md. The optional report checks
matched stage inputs, the router DRC file, complete SPEF net sections,
three short-path lists and clock transition limits. It records the
nominal RC rule and SPEF hashes. All three Liberty corners share that
nominal interconnect model. Separate foundry DRC, LVS and interconnect
corner checks remain necessary.

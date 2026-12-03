# Online Softmax and interleaved HC1 execution

The [measurement record](online_softmax.json) includes source hashes, per-layer overlap counts, timing, traffic and regression totals. The tested top revision is `79ab1b8`.

## Measured retirement rates

Each row uses eight continuously supplied slots, 65 positions each, and 520 checked retirements. The short control has the old two-cycle divider. Off and on use the new ten-cycle Flash with the scheduler disabled and enabled, respectively. Rates use the 100 MHz test clock and include pipeline fill and drain.

| Top | Mode | First latency (cycles) | Retirement span (cycles) | Total cycles | Tokens/s at 100 MHz | Peak in flight |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| HC1 | short | 246 | 47,972 | 48,219 | 1,078,413 | 6 |
| HC1 | off | 278 | 52,124 | 52,403 | 992,310 | 6 |
| HC1 | on | 278 | 47,963 | 48,242 | 1,077,899 | 6 |
| Reticle | short | 1,898 | 49,764 | 51,663 | 1,006,523 | 33 |
| Reticle | off | 2,154 | 53,916 | 56,071 | 927,396 | 33 |
| Reticle | on | 2,154 | 49,671 | 51,826 | 1,003,357 | 36 |

HC1 recovers 8.017 cycles per retirement interval and gains 8.63% in end-to-end throughput versus off. Including fill and drain it takes 23 more cycles than the short control.

The reticle recovers 8.179 cycles per retirement interval and gains 8.19% in end-to-end throughput versus off. Including fill and drain it takes 163 more cycles than the short control. Differences slightly above eight include changes in routing stalls.

## Closed-loop decoding and long contexts

Feedback runs issue 16 positions per user with at most one outstanding token per user. Long streams supply 513 known positions per user. Compare rates only within a traffic pattern.

| Top | Traffic | Tokens | Total cycles | Tokens/s at 100 MHz | Peak in flight |
| --- | --- | ---: | ---: | ---: | ---: |
| HC1 | feedback, off | 128 | 9,920 | 1,290,323 | 6 |
| HC1 | feedback, on | 128 | 8,895 | 1,439,011 | 6 |
| HC1 | 513 positions, on | 4,104 | 1,298,610 | 316,030 | 6 |
| Reticle | feedback, off | 128 | 38,901 | 329,040 | 8 |
| Reticle | feedback, on | 128 | 37,405 | 342,200 | 8 |
| Reticle | 513 positions, on | 4,104 | 1,314,738 | 312,153 | 36 |

With feedback, HC1 gains 11.52% and the reticle gains 4.00%. The first tile covers all eight extra edges on 127 of 127 HC1 transitions and only 7 of 127 reticle transitions. Eight independent feedback streams cannot fill 32 layers continuously. The saturated number should not be used as a closed-loop decode rate.

| Eight × 513 | K/V beats checked | RoPE lanes | Flash lanes | Peak RoPE / Flash deviation (codes) |
| --- | ---: | ---: | ---: | ---: |
| HC1 | 4,218,912 | 262,656 | 1,050,624 | 4 / 3 |
| Reticle | 33,751,296 | 2,101,248 | 8,404,992 | 4 / 4 |

Both runs checked every fixed-point output exactly and met the mathematical tolerances. The independent single-slot 513-token tests also matched the preceding revision, including testbench elapsed cycles of 674,599 and 5,311,606.

## Mapped timing and area

Yosys/slang, buffered ABC and OpenSTA use Nangate45 typical and a 1.333 ns ideal clock without extracted routing. The HC1-bound Flash comparison uses identical wrappers, loads and library hashes.

| Flash revision | Area (µm²) | Period minus setup slack (ns) | WNS (ns) | TNS (ns) |
| --- | ---: | ---: | ---: | ---: |
| 1fadad0 | 275,461.088 | 5.2400 | −3.9070 | −17,096.8047 |
| f6ec74a | 269,637.816 | 4.6525 | −3.3195 | −16,394.9414 |

Area drops 2.11% and the critical delay drops 11.21%. The previous worst path ran from a score register to the numerator. It now runs from the registered weight to the first normalization partial. The 1.333 ns target remains unmet. The normalization endpoint group worsens from −3.0312 to −3.3195 ns WNS. The remaining endpoints improve from −3.9070 to −3.0526 ns WNS. The next arithmetic target is the multiply, rounded accumulation and first division step on the same path.

The [scheduler flow](scheduler.py) keeps the CSR, routers, layer sequencers, inter-layer links and top logic. It exposes the pins of compute and memory blocks as ports. This isolates the cost of control and routing. Both data columns cover register-to-register setup paths. Active mode holds external reset high and the CSR soft-reset bit low. Raw mode includes data paths controlled by reset. The last column includes asynchronous checks, notably high-fanout reset recovery without a physical reset tree. The JSON also records unconstrained endpoints at the cut boundary. These runs cannot establish a whole-chip clock or die area.

| Top | Control revision | Area (µm²) | Active data period (ns) | Raw data period (ns) | Worst slack incl. asynchronous checks (ns) |
| --- | --- | ---: | ---: | ---: | ---: |
| HC1 | 1fadad0 | 121,236.948 | 2.2074 | 2.2074 | -88.7104 |
| HC1 | off | 124,900.832 | 2.1151 | 86.0220 | -88.7255 |
| HC1 | on | 134,665.692 | 2.0899 | 86.3082 | -88.8082 |
| Reticle | 1fadad0 | 892,576.832 | 2.1559 | 2.1559 | -710.5264 |
| Reticle | off | 893,450.110 | 2.0559 | 2.0559 | -710.5264 |
| Reticle | on | 988,655.766 | 2.0741 | 639.3716 | -713.0492 |

Relative to the tagged top with scheduling disabled, the extra control area is 9,764.860 µm² on HC1 and 95,205.656 µm² on the reticle. These costs exclude the separately measured Flash savings. The change in active control delay is −0.0252 ns on HC1 and +0.0182 ns on the reticle.

Reset distribution requires physical work. In the mapped reticle with scheduling enabled, one reset buffer alone contributes 580.6631 ns on the worst raw register path. The active analysis excludes reset transitions. A distributed reset tree, recovery/removal checks and post-route timing are needed before assigning a clock limit. The cut design also has unconstrained boundary outputs, including tied ports. The flow rejects unconstrained D, CK, RN or SN register pins.

## Regression evidence

The VCS/UVM 1.2 manifest covers 19 suites. All 65 positive cases passed and all 11 intentional failures triggered their designated checkers. Four additional PyTorch replays passed and nine additional corruptions were detected, including a one-bit error in the final HC1 layer at position 512. Raw simulator logs were checked for assertion failures. The legacy Verilator audit passed 150,565 transactions.

Paired Flash simulations matched 141,253 recursive updates and 774 output vectors (49,536 lanes). The paired test also exercised 256 consecutive singleton results, reset flushing and 2,807 boundary ratios. This is trace evidence over the exercised cases.

## Arithmetic contract

Each head compares the incoming score with the running maximum using
widened signed differences. One exponential is exactly 1, so one Q15
exponential lookup suffices. For a rising maximum the hardware rescales
history, rounds it, and adds the unweighted new value. Otherwise it keeps
history and weights the new value. A first beat selects the rescale case
with zero history weight. Equal maxima take the second path. The signed
numerator and unsigned denominator retain their original widths. No
intermediate rounding moves across an addition.

The maximum and denominator advance first. Registered weights, direction
and V feed a shared product per lane on the next edge. The divider takes
the completed numerator on its write edge, aligned with the denominator
for that beat. The interface accepts one K/V per cycle. Step telemetry
appears at T+1 and a final beat at T produces output at T+10.

## Scheduling and ownership

HC1 snapshots the CSR slot and position on enqueue and carries them through
embedding, layer transfers and sampling. Reticle keeps round-robin admission
and per-slot positions. In both tops a one-entry fall-through buffer between
neighboring tiles holds the entire flit and its sideband tags on a stall.
Credit returns only when the receiving router consumes the entry.

With the default `INTERLEAVE=1`, a tile can use the idle pre-attention RMSNorm
for the next distinct slot while the previous token finishes. This starts
at T+3 if data is waiting, otherwise on a later valid offer. A preview never
advances a K/V pointer or consumes a credit. Local delivery checks the complete
flit before reusing the result. Same-slot inputs follow the normal path.
Setting `INTERLEAVE=0` disables preview and inter-layer buffering while
retaining correct context tagging. Standalone tiles default to unmanaged input.

A full overlap window counts eight actual busy/start edges in T+3 through
T+10. Only the ingress tile consistently has the next payload this early.
For both saturated lengths, ingress covers every transition (519 or
4,103). No later tile records a complete eight-edge window. Later tiles
overlap their front end with routing and the previous tail. The retirement counters measure the combined effect across the chain.
An isolated token still pays eight extra cycles per layer compared with the
historical two-cycle divider.

## Slow host regression

The older tops could pulse retirement when the 16-entry host FIFO was full.
With reads held off, both instances at `b916b81` raised `FIFO_DROP` on
sample 17 under the new checker. The fix reserves a free entry before
starting final normalization. An uncommitted sample also blocks admission.
The normal regression holds the seventeenth result for 32 cycles, resumes
reads and checks all 32 results. Direct C2C forwarding retains its own ready
handshake.

## Reproduction

Run from the repository root with the same VCS/UVM 1.2, Python + CPU
PyTorch, Yosys/slang, ABC and OpenSTA environment. Use new output paths.
The short control substitutes just the historical Flash RTL in a private
source copy. Both controls retain the current tagged top. All three arms
use the same seed, host tokens, reference stages and handshakes.

```sh
python3 -B uvm_tb/vcs/flash_pipeline/compare_revisions.py --before 1fadad0 --after f6ec74a --before-latency 10 --out runs/paired
python3 -B uvm_tb/vcs/run_interleaved.py --positions 65 --short-control --out runs/short
python3 -B uvm_tb/vcs/run_interleaved.py --positions 65 --serial-front --out runs/off
python3 -B uvm_tb/vcs/run.py hc1_interleaved reticle_interleaved --out runs/on
python3 -B uvm_tb/vcs/compare_interleaved.py runs/short/run runs/off/run runs/on
python3 -B uvm_tb/vcs/run_interleaved.py --positions 513 --out runs/eight513
python3 -B uvm_tb/vcs/run_interleaved.py --positions 16 --feedback --out runs/feedback
python3 -B uvm_tb/vcs/run_interleaved.py --positions 16 --feedback --serial-front --out runs/feedback_off
python3 -B uvm_tb/vcs/run.py hc1_long_context reticle_long_context --out runs/single513
python3 -B uvm_tb/vcs/check_long_reference.py runs/single513
python3 -B synth/hc1_datapath/compare.py --before 1fadad0 --after f6ec74a --operator flash --mapping buffered --out runs/flash
python3 -B synth/hc1_datapath/scheduler.py --out runs/control4
python3 -B synth/hc1_datapath/scheduler.py --reticle --out runs/control32
python3 -B synth/hc1_datapath/active_timing.py runs/control4
python3 -B synth/hc1_datapath/active_timing.py runs/control32
python3 -B synth/hc1_datapath/flash_endpoints.py runs/flash
```

To rerun all manifest suites in Bash, including the two slow-host tests,
use a fresh output directory. The 513-position multi-user extension and
feedback controls above are separate runs.

```bash
suites=()
for f in uvm_tb/vcs/*/tests.tsv; do
    suite=${f%/*}
    suites+=("${suite##*/}")
done
python3 -B uvm_tb/vcs/run.py "${suites[@]}" --jobs 2 --out runs/all
```

The saturated test supplies known inputs and can have several tokens of a
slot in flight. The optional `--feedback` mode seeds each slot once and waits
for that slot's actual sampled ID before issuing its next token. The oracle
computes its own next ID. Both tests check each layer's 256-bit vector and
128-bit flit, RoPE and Flash lanes, physical SRAM addresses, every retained
K/V beat, sampler IDs, slot, position and host FIFO order. Bit equality is
against the fixed-point model. The independent float64 PyTorch calculation
uses bounded per-lane error in integer output codes.

Elapsed cycles include the first accepted issue and last sampled retirement.
The mean retirement interval divides the time from the first retirement
to the last by the number of gaps. Rates at the 10 ns test clock are simulated
rates. They do not establish a silicon frequency, model quality, or Llama
throughput. The repository tops implement a reduced-width datapath with
synthetic ROM contents.

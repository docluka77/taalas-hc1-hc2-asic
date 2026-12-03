# Exact pipelined Flash Decode normalization

The HC1 binding shares one query across four heads and consumes 16 output
lanes. The standalone unit also accepts four distinct queries. The accumulator
update and step telemetry keep their original cadence. A final K/V beat accepted
at edge t now produces a valid result at t+10, previously t+2. Both interfaces
accept one beat per cycle, even when every beat ends a sequence. Consumers must
use `out_valid_o`. Reset discards pending results. A sequence start preserves
older results still in the pipeline.

## Arithmetic and bounds

Let A be the final signed numerator and D the positive denominator. The required
signed output is the saturated value of floor((A + floor(D/2)) / D). This rounds
ties toward positive infinity. The implementation adds 32768 D to the biased
numerator in signed 51-bit arithmetic and clamps negative values to zero.
Eight stages greedily test two quotient bits each, most significant first.
An accepted subtraction removes exactly D times that bit's weight. After each
decision the chosen prefix is the largest representable prefix whose product
fits the dividend. The final unsigned quotient therefore saturates naturally
at 65535. XOR with 0x8000 removes the offset in two's complement.

The earlier reciprocal and correction compute the same integer for the
supported range of up to 131,072 beats and signed 16-bit values.

* The Q15 unit weight is S = 32768. D starts at S and stays between S and
  131072 S. Whenever the running maximum increases, the new weight is S.
* Write |A| ≤ 32768 D + E. With unit rescaling there is no added rounding
  error. Otherwise the largest non-unit table coefficient is 32676, and
  separately rounding the numerator and denominator gives
  E' ≤ E × 32676 / 32768 + 16384.5. Starting at zero gives E < 5835732.
  The numerator fits 49 signed bits, and the rounded magnitude fits the
  previous 17-bit quotient field.
* The previous unsigned magnitude bias is floor(D/2) for positive inputs
  and floor((D−1)/2) for negative inputs. This implements the same tie rule.
  The biased magnitude is below 2^49, so truncating the reciprocal at 49
  fractional bits underestimates the integer quotient by at most one.
  The old threshold comparison corrects that case.

## Matched synthesis

Both runs use the [buffered HC1 flow](README.md) with identical wrapper and
Liberty hashes. The target is 1.333 ns at Nangate45 typical, with ideal clocks
and no extracted wiring. The measurements cover one mapped Flash instance.
The two revisions are `a1d121e` and `7403cc0`. See the
[raw metrics and trace hashes](flash_pipeline.json).

| Metric | Earlier | Pipelined |
| --- | ---: | ---: |
| Standard cell area (µm²) | 443,509.514 | 275,461.088 |
| Worst setup slack (ns) | −32.0306 | −3.9070 |
| Total negative slack (ns) | −12,412.73 | −17,096.80 |
| Critical path period (ns) | 33.3636 | 5.2400 |
| Combinational cells on worst path | 658 | 104 |
| Normalization endpoints failing setup | 256 / 257 | 5,760 / 7,825 |
| Worst slack at a normalization endpoint (ns) | −32.0306 | −3.0312 |
| Estimated standalone clock (MHz) | 29.97 | 190.84 |

The critical path moves from denominator-to-output to score-to-accumulator.
The added pipeline registers increase the number of failing endpoints at
the 1.333 ns target. Both designs miss that target. The endpoint breakdown
groups the quotient pipeline, normalization valid bits and registered result
by their mapped Q net names. It counts one worst setup path per endpoint.

## Throughput and latency

VCS observed 256 consecutive output cycles for 256 consecutive single-beat
sequences in each revision. Four uninterrupted 513-beat sequences, including
pipeline drain, took 2,054 and 2,062 clocks. At a common clock the sustained
rate is one vector per 513 cycles for that workload. An isolated sequence
takes 515 and 523 clock slots respectively, counting the first accepted slot.

At each mapped operator's estimated limiting clock, continuous 513-beat
traffic corresponds to about 58,426 and 372,007 vectors/s. These estimates
assume uninterrupted input and no downstream stalls. The serial host-level
tests below measure the effect of waiting for each layer to finish.

## Host-level measurements

Both runs used the same clock-edge assertions, host traffic and independent
reference vectors. Only the Flash RTL was exchanged. Each run includes
reset, host setup, 513 serial requests on slot 7 and the final output FIFO
checks. The counts use VCS finish time divided by the 10 ns test clock.
All layer reference files and reports matched byte for byte.

| Top | Earlier cycles | Pipelined cycles | Earlier tokens per million cycles | Pipelined tokens per million cycles | Same-clock throughput change |
| --- | ---: | ---: | ---: | ---: | ---: |
| HC1, 4 layers | 658,183 | 674,599 | 779.42 | 760.45 | −2.43% |
| Reticle, 32 layers | 5,180,278 | 5,311,606 | 99.03 | 96.58 | −2.47% |

The extra cycles equal 8 × layers × 513 in each case. The tile waits for
the normalized result before starting its output projection. The synthesis
estimate applies to the isolated operator. The clock of a complete chip
also depends on its other compute paths, interconnect and memory macros.

The paired VCS test compared 141,253 step records and 774 vectors
(49,536 lanes) with the original RTL. It keeps the original order within
each channel and associates each result with its last input cycle. The
scoreboard also checks the first result after flushing a full pipeline.
Directed cases cover both ties, signed saturation, 2,807 full-width ratios
and a 131,072-beat sequence whose denominator reaches 2^32.

## Reproduction

Run from the repository root with the two revisions available locally.
Each invocation that writes a run directory expects a fresh path.

```sh
python3 -B synth/hc1_datapath/compare.py --operator flash --mapping buffered \
  --before a1d121e --after 7403cc0 --out /path/to/mapped
python3 -B synth/hc1_datapath/flash_endpoints.py /path/to/mapped
python3 -B uvm_tb/vcs/flash_pipeline/compare_revisions.py \
  --before a1d121e --after 7403cc0 --out /path/to/paired
python3 -B uvm_tb/vcs/run.py flash_pipeline hc1_long_context reticle_long_context \
  --jobs 2 --out /path/to/long
```


For the earlier host baseline, use a separate checkout of the same tested
revision and replace just `rtl_v3/taalas_flash_decode_attention.sv` there
with the file from `a1d121e`. Run `hc1_long_context` and
`reticle_long_context` in a new output directory. This keeps the assertion
sampling and log checks identical across the two measurements.

# Area and timing of the HC1 RoPE and Flash Decode paths

[Online Softmax and interleaved top-level scheduling](online_softmax.md). This report identifies the measured RTL revisions, test traffic and synthesis boundaries.

For the subsequent exact divider pipeline, see the
[Flash normalization timing and throughput comparison](flash_pipeline.md).
The tables on this page cover the earlier arithmetic widening.

[SG13G2 KV hard SRAM binding and physical results](sg13_kv/README.md)
cover the 64-user reticle, the pipelined ECC-to-Flash path and the
real-top VCS/UVM runs.

Run from the repository with Yosys (including the slang frontend and ABC) and
OpenSTA available. Both commit IDs must be in the local Git history.

```sh
python3 synth/hc1_datapath/compare.py \
  --mapping buffered \
  --before 96d0b585291a2a9bb4a6dee67b685e99b904e803 \
  --after d70ae79de48b18c2d09a20891a29eb4df39bb216 \
  --out /path/to/new-comparison
```

The script extracts each revision's operator RTL with `git show`. The same
wrappers, library and synthesis/STA scripts apply to both revisions. The
RoPE wrapper preserves the 16-lane, 12-bit-position HC1 interface and its
configurable NTK enable. The Flash wrapper uses the layer's shared query,
K/V lane conversion, scale of 92 and consumed 16-lane result. This permits
the mapper to remove unused logic exactly as those port bindings allow.

The reference flow uses Yosys 0.53+81 (86282027c), ABC from the same
distribution and OpenSTA 2.2.0. The Nangate 45 nm typical Liberty file in
this repository specifies 1.10 V and 25 C. The clock period is 1.333 ns,
external input/output delays are 0.1 ns, the input driver is BUF_X1 and
each output carries a 5 fF load. Reset is a false path. Each run directory
contains the mapping log, the mapped netlist, the complete constraint
script and the static timing report.

Cell areas below cover one mapped instance of each operator path. Timing is
pre-layout static timing without extracted interconnect. KV storage,
chip-level clock distribution and the rest of the tile are outside these
two measurements. The effective required period is the applied period
minus the worst setup slack for the mapped path.

The two revisions change arithmetic and normalization as well as widths.
The deltas include all these changes. The initial 513-token
integration at `a1d121e` used the later operator revision measured here.

### Mapping and timing

The default for this comparison, `--mapping buffered`, applies ABC dc2,
delay-targeted cut mapping, fanout buffering (including primary inputs,
target fanout 10), upsizing and downsizing. Use a fresh output directory
with `--mapping direct` to repeat the same cut mapping before buffering
and sizing. The script rejects OpenSTA warnings and errors. Its
`compare.json` includes the source, binding and library hashes.

The [machine-readable results](comparison.json) record both complete runs.

| Mapping | Operator | Revision | Area (µm²) | WNS (ns) | TNS (ns) | Period minus WNS (ns) |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| buffered | RoPE | before | 97,998.656 | -1.0880 | -449.1518 | 2.4210 |
| buffered | RoPE | after | 106,027.068 | -1.0275 | -463.7998 | 2.3605 |
| buffered | Flash Decode | before | 38,230.584 | -2.2743 | -1175.0999 | 3.6073 |
| buffered | Flash Decode | after | 443,509.514 | -32.0306 | -12412.7295 | 33.3636 |
| direct | RoPE | before | 94,602.634 | -4.3538 | -2539.9089 | 5.6868 |
| direct | RoPE | after | 102,034.408 | -3.3524 | -2436.0688 | 4.6854 |
| direct | Flash Decode | before | 36,299.158 | -10.6917 | -5585.9209 | 12.0247 |
| direct | Flash Decode | after | 412,740.496 | -87.8515 | -75695.8828 | 89.1845 |

With buffering, RoPE area grows 8.19% and its worst required period falls
2.50%. Its critical path moves from phase-to-cosine to cosine-to-rotation.
Both revisions miss the 1.333 ns target.

Buffered Flash area grows to 11.60 times the earlier area. The critical
path moves from score-to-accumulator (74 combinational cells) to
`run_denom_q` through final normalization to `attn_out_q` (658 cells).
The longest single cell delay on the latter path is 0.1602 ns. The RTL
forms a reciprocal, multiplies each biased magnitude and checks the
quotient correction before registering the output. Meeting the target
requires addressing this logic depth as well as fanout.

The unbuffered Flash result is especially sensitive to load. A NOR2_X1
on the path from `last_s2_q` to `attn_out_q` drives 930 input pins.
OpenSTA assigns 71.2208 ns to that cell alone. Use the buffered comparison
for the timing discussion. Both flows use ideal clock distribution.

### Context storage before the paired-SRAM integration

The separate capacity change from 32 to 1,024 positions affects two RTL
arrays in each tile. The KV manager declares eight users × eight heads ×
1,024 positions × 168 bits, including scales and zero points (1,344 KiB,
previously 42 KiB). The banked SRAM model declares 16 banks × 8,192 rows ×
72 bits including ECC (1,152 KiB, previously 9 KiB). These are declared
capacities before optimization. Physical memory area depends on the selected
macros and which arrays survive integration.

### Paired SRAM in the current HC1 and reticle tiles

Each tile uses two raw 72-bit single-port bank instances at a depth of
MAX_USERS × KV_CONTEXT_DEPTH. The logic netlist exposes those bank ports
and the masked-ROM ports. It retains the SECDED and K/V stream logic.
With `integrated.py --memory-netlist`, Yosys retains the inferred raw bank
memories and the hierarchy. Physical results need timing, area and power
views for the SRAM and ROM instances. The historical comparisons on this
page predate this storage integration.

The [SRAM22 KV ingress experiment](kv_macro/README.md) measures the actual
macro launch, the ECC boundary and the first Flash score and value
registers using a matched set of SKY130 views.

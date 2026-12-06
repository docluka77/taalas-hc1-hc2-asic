# Taalas HC1 KV SRAM on IHP SG13G2

The physical configuration uses two IHP 8192×32 SRAMs for the payload and
one 4096×16 SRAM for the ECC of every 8,192 logical rows in each K or V
bank. The high row bit selects the low or high eight ECC bits. Each write
masks the other half. The adapter registers the selected slice and ECC half
on the same edge as the vendor SRAM read. The HC1 ECC response register then
carries valid, last, K and V together into Flash. The Flash score register
uses valid as its capture enable. The tile samples the raw DED event before
the response register.

The IHP views come from [IHP Open PDK e73adb4](https://github.com/IHP-GmbH/IHP-Open-PDK/tree/e73adb4045731ddec21634146d536380057f6a26/ihp-sg13g2/libs.ref).
Technology routing scripts come from [ORFS 58710a4](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts/tree/58710a4b342a6f8b3e4b1a87b51def0e2121bcc6/flow/platforms/ihp-sg13g2).
Both SRAM macros have Verilog, Liberty, LEF and GDS views. The two macro
Liberties and the standard-cell library are typical at 1.20 V and 25 °C.
Both read outputs are timed on the rising edge. The functional model
requires A_DLY=1. The official model supplies no SRAM reset pin.
`runs/kv_sg13/public_views` on rgsver contains source URLs and checksums.

## Capacity and full-reticle floorplan

| Macro type | LEF dimensions (µm) | Instances for 32 layers | Macro footprint (mm²) |
| --- | ---: | ---: | ---: |
| 8192×32 data | 1520.16 × 618.30 | 1,024 | 962.473 |
| 4096×16 ECC | 416.64 × 618.30 | 512 | 131.896 |
| Total | | 1,536 | 1,094.368 |

The exact implemented capacity is 301,989,888 bits, comprising 32 MiB of
payload and 4 MiB of SECDED. At the repository's 26.00 × 31.35 mm reference
dimension, the IHP macros alone exceed the 815.10 mm² outline. The
OpenROAD-checked 32-layer SRAM-only floorplan spans 28.955680 × 41.871200 mm.
One eight-layer partition spans 14.527840 × 20.985600 mm, with 384 SRAMs
and 273.592 mm² of macro footprint. The partition geometry reserves room
for macrocells and channels. Logic, mask ROM, PDN and cross-partition
transport still need their own implementation and verification.

The linked one-layer reticle netlist implements 64 users at depth 1,024 with
all 48 SRAMs and the compute logic. Its standard-cell area is 10.356 mm²
and its SRAM footprint is 34.199 mm². OpenROAD reports 44.556 mm² of
instantiated area in a 7.55392 × 7.14640 mm floorplan. Mask ROM is a
boundary port. The one-layer checkpoint contains the SRAM placement.

## Same-corner timing and physical implementation

All numbers are slack in ns at a 20 ns clock, TT at 1.20 V and 25 °C.
The direct STA baseline uses the same hard macros, clock constraints and
standard-cell library. The optimized design adds one read response cycle.

| Pre-layout slice | Macro rows per K or V bank | Direct SRAM-to-Flash score setup | Optimized SRAM-to-ECC setup | Optimized ECC-to-Flash score setup | Optimized SRAM input setup / hold |
| --- | ---: | ---: | ---: | ---: | ---: |
| Eight-user | 8,192 | +0.1789 | +10.2783 | +9.3598 | +16.5667 / −0.1017 |
| 64-user | 65,536 | +0.0029 | +10.1600 | +9.8832 | +3.0729 / +0.4685 |

The six-macro slice has fixed SRAM placement, placed logic, a clock tree
and a signal global routing checkpoint. The channel between opposing
macro pin rows is 640 µm wide. The global-routing estimate gives
the following results after setup and hold repair.

| Global-routing estimate | Setup slack (ns) | Hold slack (ns) |
| --- | ---: | ---: |
| SRAM read arcs | +7.4724 | +5.7256 |
| Paths to SRAM inputs | +15.4214 | +0.0140 |
| All constrained paths | +5.3424 | +0.0140 |

The global router emitted a guide and reported 10,490 total overflow on
Metal2 through Metal5. The checkpoint requires congestion repair before
detailed routing and extracted, multi-corner timing. The original reference
outline rules out a monolithic 32-layer placement with these macros.
The eight-layer partition is an SRAM placement candidate for further
logic, clock, PDN and inter-die implementation.

## Real-top VCS/UVM verification

`--kv-sg13` compiles the official IHP functional Verilog and selects the
optimized ECC response stage in the actual four-layer HC1 and 32-layer
reticle. At every layer, the checker matches each accepted SRAM read to the
SRAM return on the following sample and the Flash input one sample later.
The stage and end-to-end scoreboards compare independent fixed-point and
PyTorch references where the respective suite supplies them.

| Suite | Applied workload | K/V pairs checked in the DUT |
| --- | --- | ---: |
| HC1 long context | 513 tokens, all four layers | 527,364 |
| Reticle long context | 513 tokens, all 32 layers | 4,218,912 |
| HC1 interleaved | 520 tokens, eight users | 68,640 |
| Reticle interleaved | 520 tokens, eight users | 549,120 |

Both 64-user cases pass. The mixed traffic case retires 387 tokens and the
feedback case retires 1,024. Every layer checks address and output data.
The independent model also checks the high slot entries and same-slot
ordering. With the new boundary the eight-user steady measurements are
93.414 and 96.705 cycles per token for HC1 and the reticle respectively.
The official macro model passes four raw-bank depth cases through 65,536
rows, including masked ECC half writes. The retimed HC1 and reticle also
pass six DED-injection cases on the logical SRAM array, covering token
error retirement, slot clear and recovery, and bit-exact retirement for
other slots. The isolated ECC response boundary passes its own UVM suite.

## Reproduction

From the source checkout, set `VIEWS` to the pinned public IHP views
directory and select a new `RUN` output directory. Activate VCS with the
license and the matching compiler and put Yosys with slang, OpenSTA and
OpenROAD on PATH. The runners accept explicit binary paths where needed.

```sh
python3 -B synth/hc1_datapath/kv_macro/verify_sg13g2_adapter.py \
  --views "$VIEWS" --out "$RUN/sram_model"
python3 -B uvm_tb/vcs/run.py hc1_long_context reticle_long_context \
  hc1_interleaved reticle_interleaved users64 \
  --kv-sg13 "$VIEWS" --out "$RUN/tops" --jobs 2
python3 -B uvm_tb/vcs/run.py hc1_kv_ded reticle_kv_ded \
  --kv-pipeline --out "$RUN/ded" --jobs 2
python3 -B uvm_tb/vcs/run.py kv_ecc_boundary --out "$RUN/boundary"

for users in 8 64; do
  python3 -B synth/hc1_datapath/kv_ingress_path.py \
    --out "$RUN/sta_direct_$users" --sg13-views "$VIEWS" --users "$users" \
    --depth 1024 --period 20
  python3 -B synth/hc1_datapath/kv_ingress_path.py \
    --out "$RUN/sta_$users" --sg13-views "$VIEWS" --users "$users" \
    --depth 1024 --period 20 --pipeline-ecc --live-score-inputs
done
python3 -B synth/hc1_datapath/integrated.py --reticle --layers 1 --users 64 \
  --context-depth 1024 --sg13-views "$VIEWS" --period-ns 20 \
  --out "$RUN/layer64_mapped"
```

Use [reticle_floorplan.py](reticle_floorplan.py) with two occurrences of
the data LEF, one ECC LEF and `--ecc-row-pack 2` to generate the SRAM-only
floorplans. [reticle_macro_floorplan.tcl](../../../pnr/ihp-sg13g2/reticle_macro_floorplan.tcl)
loads them in OpenROAD to check macro count and legal non-overlapping
placement. The [KV ingress Tcl](../../../pnr/ihp-sg13g2/kv_ingress.tcl)
implements the timing slice with clock-tree and signal global routing.
Set `KV_WORK` to the output directory, `KV_VIEWS` to the public views,
`KV_NETLIST` to the mapped Verilog, `KV_TOP=hc1_kv_ingress_path` and
`KV_PERIOD_NS=20`. Use `KV_PAIR_CHANNEL_UM=640 KV_GRT_ITERS=18` for the
six-macro global-route experiment. For a full-depth integrated layer, point at
that mapped Verilog, set `KV_TOP=taalas_hc1_32layer_reticle_top`, and use
`KV_FLOORPLAN_ONLY=1` to stop at the retained-macro floorplan.

The rgsver run is under
`/home/heyiran/docluka77-chip-verification/runs/kv_sg13`.
`real_tops/results.tsv`, `retimed_ded/results.tsv` and
`boundary_final/results.tsv` index the VCS logs. `sta_8users`,
`sta_64users` and `sta_direct_{8,64}` contain mapping and STA reports.
`opensg13_wide/global.odb`, `route.guide` and `run.log` contain the slice
checkpoint and global-route reports. `opensg13_layer64/floorplan.odb` contains
the linked layer. `reticle_floorplan/floorplans.json` records the
SRAM-only counts, exact measured dimensions and open-PDK LEF checksums.

## Slice routing and partition integration

Use `kv_slice_close.tcl` to route from the slice CTS checkpoint. The
experimental slice can use both top-metal layers for signals. The
partition floorplan uses these layers for the power grid and limits
signal routing to Metal2–Metal5.

Starting from the same 640 µm channel CTS checkpoint, signal global
routing over Metal2–TopMetal2 reached zero overflow. TritonRoute reduced
20,804 initial violations to zero and saved the detailed route. At 20 ns
the OpenRCX nominal SPEF yields the following worst slack in ns.

| Cell corner | Setup | Hold |
| --- | ---: | ---: |
| TT | +5.7520 | −0.0532 |
| SS | −2.3906 | −0.1341 |
| FF | +10.6640 | −0.0262 |

The limiting slow setup path starts at an ECC response register and
ends in the first Flash scoring stage. The SRAM read arc itself reaches
−1.0544 ns setup at SS, and the slow input-side SRAM hold path reaches
−0.1341 ns. Route DRC is clear. The extracted slacks leave the 20 ns
multi-corner timing target open.

The rgsver evidence is under
`/home/heyiran/docluka77-chip-verification/runs/kv_sg13_close`.
`rt_top/run.log`, `detail/run.log` and `extracted/run.log` report routing,
detailed DRC and extracted timing. `detail/routed.odb` and
`extracted/routed.spef` contain the routed checkpoint and parasitics.

```sh
export KV_VIEWS="$VIEWS"
KV_STAGE=global KV_WORK="$RUN/grt" KV_START_DB="$RUN/slice/cts.odb" \
  KV_START_SDC="$RUN/slice/cts.sdc" \
  openroad -exit pnr/ihp-sg13g2/kv_slice_close.tcl
KV_STAGE=detail KV_WORK="$RUN/drt" KV_START_DB="$RUN/grt/global.odb" \
  KV_START_SDC="$RUN/grt/global.sdc" KV_GUIDE="$RUN/grt/route.guide" \
  openroad -exit pnr/ihp-sg13g2/kv_slice_close.tcl
KV_WORK="$RUN/rcx" KV_START_DB="$RUN/drt/routed.odb" \
  KV_START_SDC="$RUN/grt/global.sdc" KV_CORNER_VIEWS="$CORNER_VIEWS" \
  openroad -exit pnr/ihp-sg13g2/kv_slice_corners.tcl
```

Create the output directories before launching OpenROAD. The corner
driver extracts nominal wire parasitics with the IHP OpenRCX rules
and uses TT, SS and FF Liberty data. The slow corner uses 1.08 V and
125 °C for both logic and SRAM. The available fast views use 1.32 V
at −40 °C for logic and −55 °C for SRAM.

Map and floorplan the eight-layer middle partition from an activated
Yosys/Slang and OpenROAD environment.

```sh
python3 -B synth/hc1_datapath/integrated.py --reticle --c2c-partition \
  --layer-base 8 --users 64 --context-depth 1024 --sg13-views "$VIEWS" \
  --out "$RUN/partition_mapped"
mkdir -p "$RUN/partition_floorplan" "$RUN/partition_pdn"
KV_WORK="$RUN/partition_floorplan" KV_VIEWS="$VIEWS" \
  KV_NETLIST="$RUN/partition_mapped/mapped.v" \
  openroad -exit pnr/ihp-sg13g2/partition8_floorplan.tcl
KV_WORK="$RUN/partition_pdn" KV_START_DB="$RUN/partition_floorplan/partition_macros.odb" \
  openroad -exit pnr/ihp-sg13g2/partition_pdn.tcl
```

The 24.520 × 26.320 mm partition floorplan places 384 SRAMs and
142 C2C ingress/egress signals on each of two opposite sides. The
digital link transfers a 128-bit flit and a 12-bit position with
synchronous ready/valid. Mask ROM is exposed as a synthesis boundary.
The mapped compute and control logic consumes 73.175 mm² of standard
cells. The 256 data SRAMs and 128 ECC SRAMs add 273.592 mm² of LEF
footprint. OpenROAD reports 346.774 mm² and 54% utilization from
the saved checkpoint. The PDN stage checks 1,152 SRAM supply terminals. OpenROAD verifies the VDD and VSS
metal grids are connected and saves `partition8_pdn/partition_pdn.odb`.
The generator retained 18,256 candidate via build or trim records in
`partition8_pdn/pdn_failed_vias.rpt`. The partition checkpoint is
before standard-cell placement, signal routing, and IR/EM signoff.

The full VCS/UVM run with the official SG13G2 functional models passes
all 65,536 C2C transactions. Each of the 64 contexts reaches position
1,023 at each of the eight layers. The independent scoreboards compare
33,587,200 K/V pairs per layer and reach SRAM row 65,535 in every layer.
The egress holds the flit and position during 951,036 cycles of
backpressure. The in-flight peak is 15 over a run of 38,470,909 cycles.
See the [VCS recipe](../../../uvm_tb/vcs/README.md) and the run's
`partition8_full/partition8_users64/partition8_receipt.json`.

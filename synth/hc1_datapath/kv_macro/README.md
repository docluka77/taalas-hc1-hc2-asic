# HC1 KV ingress with SKY130 SRAM22 hard macros

This fixture connects the HC1 ring, ECC, INT4 expansion and actual Flash
score/value capture logic, using the public SKY130HD standard cells and
SRAM22 macro views at TT, 1.8 V, 25 °C. It places one 1,024-row logical K
bank and one 1,024-row V bank. Each consists of a 64-bit data macro and
an 8-bit ECC macro. This is a signal-placement and global-routing slice.
Physical top integration needs the actual SRAM/ROM set, clock/reset
distribution, power grid, extracted detailed routes and process corners.

## Functional qualification

The raw bank adapter retains the rising-edge read cadence. For more than
1,024 rows it registers the selected depth slice along with the request.
The steady-state adapter ties the vendor reset pin inactive, since the
existing raw-bank boundary has no reset pin. A physical production binding
needs to connect the macro control-reset pin to the tile reset system.

`verify_adapter.py` compares the macro-backed pair to the original logical
pair and to applied writes using the upstream Verilog models. It covers
back-to-back reads across depth boundaries, the high address of a 65,536-row
bank, SEC and DED, and retention through pair reset.

`kv_ecc_boundary` checks the extra boundary register with the complete
Flash pipeline. The isolated and live-input variants both use the same
clock and registered K/V framing. All 64 result lanes, per-beat step
valid and final result valid match the reference one cycle later, across
2,211 applied K/V pairs in eight sequences. The explicit live-input option
removes pre-MAC valid muxes and retains the score register capture guard.

## Public views and reproduction

Use SRAM22 models and LEF/Liberty views at commit
`de0a9a7cdabf941c807a5ab35864f80d97fccfea`, and the Sky130HD platform
Liberty, LEFs, tracks and routing RC settings from ORFS commit
`58710a4b342a6f8b3e4b1a87b51def0e2121bcc6`. Store vendor files outside
the source checkout. The vendor Liberty files declare rising-edge
`clk` to `dout` arcs. The timing flow uses those arcs.

- [SRAM22 macro views](https://github.com/ucb-substrate/sram22_sky130_macros/tree/de0a9a7cdabf941c807a5ab35864f80d97fccfea)
- [ORFS Sky130HD platform](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts/tree/58710a4b342a6f8b3e4b1a87b51def0e2121bcc6/flow/platforms/sky130hd)

From the repository root with VCS/UVM, Yosys with slang, and OpenSTA
available, use fresh output directories. Set `VIEWS` to a directory
containing the pinned public views and `RUN` to the output root.

```sh
d=sram22_1024x64m4w8
e=sram22_1024x8m8w1
python3 -B synth/hc1_datapath/kv_macro/verify_adapter.py \
  --data-model "$VIEWS/$d.v" --ecc-model "$VIEWS/$e.v" --out "$RUN/macro_vcs"
python3 -B uvm_tb/vcs/run.py kv_ecc_boundary --out "$RUN/boundary_vcs"

for config in base pipe live; do
  flags=()
  case "$config" in
    pipe) flags=(--pipeline-ecc) ;;
    live) flags=(--pipeline-ecc --live-score-inputs) ;;
  esac
  python3 -B synth/hc1_datapath/kv_ingress_path.py \
    --out "$RUN/timing_$config" --users 1 --depth 1024 --period 20 \
    --stdcell-lib "$VIEWS/sky130_fd_sc_hd__tt_025C_1v80.lib" \
    --driver-cell sky130_fd_sc_hd__buf_1 \
    --bank-source synth/hc1_datapath/kv_macro/taalas_kv_sram_bank_sky130.sv \
    --sram22-model "$VIEWS/$d.v" --sram22-model "$VIEWS/$e.v" \
    --macro-lib "$VIEWS/${d}_tt_025C_1v80.lib" \
    --macro-lib "$VIEWS/${e}_tt_025C_1v80.lib" "${flags[@]}"
done
```

For each netlist, create a physical output directory and run
`pnr/sky130hd/kv_ingress.tcl` with OpenROAD. Set `KV_WORK` to that directory,
`KV_VIEWS` to the public views, `KV_NETLIST` to the matching `mapped.v`,
`KV_TOP=hc1_kv_ingress_path` and `KV_PERIOD_NS=20`. A second run on the
same output directory with `KV_CAPTURE_PINS` set to the generated
`mapped_capture_pins.tcl` replays the named timing groups on the physical
database. For a different clock constraint, set `KV_SDC` to a copy of the
global SDC with the chosen period. The replay regenerates global routing
segments before estimating RC.

## Measured timing

All configurations use the same two-bank SRAM22 binding, macro placement
recipe, SKY130HD typical library, 20 ns period and timing repair passes.
The physical columns include CTS and global-route estimated parasitics.
Area includes all four SRAM macros and standard cells.

| Configuration | Worst reported read setup before placement | Global setup WNS | Global hold WNS | Physical cell and macro area |
| --- | ---: | ---: | ---: | ---: |
| Direct macro → ECC → Flash | −3.1013 ns | −9.0788 ns | −0.0380 ns | 1.553650 mm² |
| ECC boundary register | +5.5652 ns | −2.5172 ns | +0.1148 ns | 1.579960 mm² |
| ECC boundary and live score operands | +4.7011 ns | +2.1690 ns | +0.1273 ns | 1.530465 mm² |

The routed direct case's limiting launch is from the V bank to the Flash
score through pair-level DED gating. With the ECC boundary, macro-to-ECC
and ECC key data-to-score each meet the 20 ns setup constraint. The
remaining violation starts at the registered valid signal and reaches the
score register through the operand-masking and MAC logic. The live-input
variant removes that path. Its limiting setup path is from registered
ECC key data to the Flash score. All three variants reach zero global
routing overflow. The intermediate ECC-boundary build on the same route
also passes a 25 ns timing replay with +2.4828 ns setup WNS and +0.1148 ns
hold WNS. These are global-route timing estimates for this four-macro
slice. See [measurements.json](measurements.json) for the named paths.

## Capacity

The LEF areas of the 64-bit and 8-bit SRAM22 slices are approximately
555,929 and 132,670 µm². The four macros in this physical fixture occupy
1.377 mm². Extending exactly this binding to 64 slots × 1,024 positions
× 32 layers requires 8,192 macros and approximately 2,820.5 mm² of macro
footprint before placement channels or logic. That footprint is a design
constraint on the choice of technology and memory geometry for the reticle.

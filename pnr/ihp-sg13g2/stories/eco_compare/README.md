# Whole-chip Flash routing comparison

Use the same folded port checkpoint, mapped INT10 netlist, 20 ns constraints,
PDN and seven layer capacities for both runs. Keep separate output directories.
The nine-buffer split and one-buffer shared turn drive the same three remote
AOIs. A local tap stays directly connected to the driver.

## Combinational equivalence

Run from an empty output folder. Set ECO to the absolute path of this
directory and the three pin dump paths to the corresponding placements.

    bash "$ECO/prove.sh" "$VIEWS/sg13g2_stdcell.v" "$ORIG" "$SPLIT" "$BEND"
    for CANDIDATE in split bend
    do
        export CANDIDATE
        fm_shell -f "$ECO/fm.tcl" > "$CANDIDATE.fm.log" 2>&1 || exit 1
        grep -qx 'FM_RESULT 1' "$CANDIDATE.fm.log" || exit 1
    done

The extractor follows the source of every remote input through the real
buffer chain. It rejects unexpected loads, loops, unconnected nets, missing
branches and changes in the external interface. It takes just the two gate
models from the SG13G2 Verilog library, omitting specify timing blocks for
logic-only SAT. Use the normal Liberty views and STA to evaluate delays.

The reference has 5 gates, the split has 14 and the shared version has 6.
Formality must match all four outputs under nine unconstrained inputs.
The second SAT run for each topology deliberately replaces B1 of _1326742_
with A1. A counterexample and the solver's FAIL message are required on
these two mutants. Review the complete normalized signal graph and the
exact pin changes separately. This proof covers only the selected cone.
The RTL property checks listed in formal.json use the existing individual
formal directories, including induction on the score stream.

## Routed measurements

Run the comparison after both real exports and the corresponding timing
replays. Check the exported manifests in each run before using them.

    for dir in "$SPLIT_PD" "$BEND_PD"
    do
        (cd "$dir" && sha256sum -c route_global.export.sha256) || exit 1
    done
    python3 -B "$ECO/compare.py" "$SPLIT_PD" "$BEND_PD" >compare.json

Both reports must use the original capacities on all seven layers, including
15,494,269 Metal4 resources. The parser reconciles every layer with the
final total. Missing layer reports, changed normalized graphs, mixed mappings
or missing STA evidence stop the comparison. A positive overflow remains
diagnostic. Do not feed that database to detailed routing.

The segment sums include every branch of the selected tree, including the
nearby tap. Via counts refer to transitions in global routing segments.
Worst feedback paths can start at different registers. Check the actual
startpoint, endpoint and driver flag in addition to worst slack.
The final clock, detailed-route and supply checks remain mandatory.

## INT10 workload replay

The new VCS X-2025.06-SP1_Full64 four-row smoke, greedy, long and quality
runs used the IHP functional memories, UVM 1.2 and seeds 8600 through 8603.
They ran serially on CPU 62 of node02. The event streams matched three
saved runs byte for byte, including the model-verified baseline. Activity
files also matched the preceding instrumented run. The stage bit counts
in replay.json come from the corresponding model replay with identical
events. There was no new PyTorch run or gate-level timing simulation.
Only smoke provided complete pin activity for the paired bank test.

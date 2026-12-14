# Fixed-lane RoPE writeback

The previous mapped design at 1cd01e5 had positive ideal-clock margin
but an idx to query path at -9.1334 ns SS in the critical placement
checkpoint. The path included arithmetic for a variable part-select,
decode and several long buffer chains. This change removes the variable
destination from the write data path. Seed one bit when rotating at
index 4, then shift through all 48 destinations, starting at 5 and
ending at 52. Query receives the first 32 pairs. Key receives the
last 16. The final write still precedes the STORE read. No latency
or new interface is introduced.

Advancement through DRAIN for V and ROTATE is continuous in this RTL.
Stalling that counter in a future implementation requires stalling the
mask as well. The full-model test checks the mask on every live clock
against the FSM and original counter, independently of the shift logic.

Run from the root with fresh output directories.

    bash formal/rotate_write/run.sh "$OUT/proof"
    python3 -B formal/rotate_write/receipt.py OLD_RUN NEW_RUN MODEL_LOGS

The proof uses two cuts. The first checks the full strobe vector against
a counter under arbitrary reset and request starts for 64 steps. It
covers a final key pair and reentry. The second checks all 48 actual
32-bit destinations for write and hold under arbitrary strobes and data
over three steps. Both assertion and cover runs passed with Yosys/slang
and Bitwuzla. A preliminary single combined query over a symbolic
destination timed out after 300 seconds. The published split checks do
not constitute an unbounded proof of the enclosing controller.

OLD_RUN and NEW_RUN hold map10 and compare from the same four-row SG13
flow and the path_groups.py endpoint report. MODEL_LOGS contains
build8 and build10 in the layout accepted by norm_writeback/audit.py.
Node02 VCS X-2025.06-SP1 passed smoke, greedy, long and quality at both
widths. All eight traces matched the preceding revision byte for byte.
The RMSNorm DC cut was extracted again and was unchanged. No new full
chip Formality result is implied. results.json compares ideal-clock maps.
Use a new floorplan, placement and routed timing run for physical claims.

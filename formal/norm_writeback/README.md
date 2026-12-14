# RMSNorm writeback pipeline

The four-row INT10 parent at d9fc5a705f175a166ef988fb157de41dcebc52e7
had -3.2850 ns SS setup from weighted_q to vec with global-route RC.
The physical reports under act_writeback describe that older design.
This candidate has passed functional tests. It needs a fresh map and
physical run before assigning timing, area or frequency to the change.

The signed 32-bit input is multiplied by three unsigned 16-bit digits
of the reciprocal, each prefixed by zero. Each product fits in 49
signed bits. The aligned sum wraps at 64 bits, as in the parent.
Rounding and saturation take place once after recombination. The
original monolithic expression drives only the simulation tap. Check
the synthesis fanout when remapping. Three successive destination
registers carry lane IDs together with their resettable validity.
Writes for 61, 62 and 63 overlap FETCH and DOT beats 0 and 1.
DOT reads those lanes at beat 3. No extra token cycles are required.

## Evidence and replay

* WSL2 Ubuntu 24.04, VCS X-2025.06-SP1, UVM 1.2, SG13 behavioral
  macros, four rows, both head widths. Compilation and simulation
  reported an unsupported WSL2 Linux kernel warning (6.18.58.1).
  Simulation used a four-CPU affinity set and one CPU per case.
* The unchanged model images and stimulus came from the parent
  stories_rtl runs. All eight complete producer traces, including
  cycles, have the same SHA-256 as the previous fixed-point-checked
  runs. The added monitor also checks the stored RTL lane. A separate
  INT10 smoke mutant flipping only stored lane 63 bit zero failed at
  NORM_WRITE even with the original producer tap intact.
* Each position has 704 RMSNorm writes and 860 activation writes.
  Smoke includes a reset after a blocked logit and a separate reset
  at the first attention scan. Those add 704 plus 64 RMSNorm writes
  and 860 activation writes outside the scored positions.
* Z3 4.8.12 in WSL and 4.15.1 on the build server checked the integer
  decomposition and product bounds. On rgsver, Yosys 0.53+81 with
  slang and Bitwuzla checked the extracted post-multiply pipeline for
  74 steps. Coverage reached the last write at step 70. This uses
  arbitrary product words, a modeled controller and arbitrary resets.
  It does not prove full-chip equivalence or liveness.

Run the standard stories_rtl suite twice using --stories-rows 4,
--stories-sg13 pointing to the macro models and --head-bits 8 or 10.
For audit.py arrange each run's sim.log and events.txt under
OUT/build8/CASE or OUT/build10/CASE. Use smoke, greedy, long, quality
in order with seeds 8600 through 8603. The audit rejects a trace or
write count mismatch, a missing pass marker and any UVM error.

    python3 -B formal/norm_writeback/audit.py "$OUT"
    bash formal/norm_writeback/run.sh "$OUT/proof"

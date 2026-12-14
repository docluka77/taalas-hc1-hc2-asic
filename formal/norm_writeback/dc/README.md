# Checking the output side of RMSNorm against the DC netlist

Set NORM_DB to the absolute path of an available technology database and run
`bash formal/norm_writeback/dc/run.sh /path/to/new-result-directory` from
the repository root. The tool environment must be active. No vendor files,
databases, setup files or generated netlists are included.

The cut starts at xi and gain after SRAM and includes the registered
weighted product, three reciprocal digit products, recombination, rounding,
saturation, lane and validity. It does not model the memory, reciprocal
generator, scheduling state machine or vector register file. Those are
exercised by the complete Stories runs.

On node02, DC X-2025.06-SP4 mapped this cut with lsi_10k.db. Direct
SG13 Liberty import was unavailable in that DC environment. The 20 ns
constraint produced -56.51 ns setup in this example library. It should
not be used for SG13 timing or silicon area. Formality X-2025.06 read
the exact same SV and mapped Verilog with the DC SVF. The first worker
failed to connect because the host name resolved off-machine. Repeating
only FM with process-local name resolution passed 39 output and 303 DFF
points with no black-box compare points, failures or unmatched compare
points. This uses Synopsys Auto Setup and synthesis handling of undriven
signals. FM reported 83 undriven implementation nets and 18 unread
reference points. The check concerns observable compare points, not all
internal wires. Arithmetic decomposition and hold/drain are separately
checked in the parent directory.

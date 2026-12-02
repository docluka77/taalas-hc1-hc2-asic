# HC1 layer and HC2 multi-die VCS/UVM regression

The golden models derive per-layer outputs, interlayer flits and sampled tokens from input tokens and the design's fixed coefficient layout. The runner generates the vectors in its output directory. HC1 and the reticle tests compare each 256-bit layer result and each 128-bit flit, then check the host FIFO. The reticle additionally checks the retired user and token position. The context suites cover interleaved users and sequential positions for one user. The embedding suites cover all 256 input ROM addresses in batches of sixteen.

HC2 sends the same 288 inputs through a clean cluster, first-link replay and last-link replay. The post-run check compares accepted inputs, both lanes of each of the four dies, and retired outputs across all three runs. Eight additional controls perturb one lane's expected FP32 result at a time. Passing a vector comparison establishes equality for the applied stimulus. In the audited 256-address sweep, bit 63 of reticle layers 25 through 31 held one value.

Run from the repository root with Synopsys VCS and its bundled UVM 1.2 configured on PATH, a working simulator license, compatible C/C++ compilers, and Python 3.7 or later. The launcher accepts an unused output directory. Set VCS_CC and VCS_CXX when your simulator needs explicit compiler paths. Each suite keeps its compile log and a simulation log for each seed. The top-level results.tsv records the outcome of each case. An expected fault must trigger its named UVM checker. The optional --coverage flag collects separate VCS databases for each case.

```bash
python3 -B uvm_tb/vcs/run.py hc1_host_samples reticle_host_samples hc2_host_replay --out build/vcs_directed --jobs 2
python3 -B uvm_tb/vcs/run.py hc1_embeddings reticle_embeddings --out build/vcs_extended --jobs 2 --coverage
```

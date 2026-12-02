# HC1 layer and HC2 multi-die VCS/UVM regression

The golden models derive per-layer outputs, interlayer flits and sampled tokens from input tokens and the design's fixed coefficient layout. The runner generates the vectors in its output directory. HC1 and the reticle tests compare each 256-bit layer result and each 128-bit flit, then check the host FIFO. The reticle additionally checks the retired user and token position. The context suites cover interleaved users and sequential positions for one user. The embedding suites cover all 256 input ROM addresses in batches of sixteen.

HC2 sends the same 288 inputs through a clean cluster, first-link replay and last-link replay. The post-run check compares accepted inputs, both lanes of each of the four dies, and retired outputs across all three runs. Eight additional controls perturb one lane's expected FP32 result at a time. Passing a vector comparison establishes equality for the applied stimulus. In the audited 256-address sweep, bit 63 of reticle layers 25 through 31 held one value.

Run from the repository root with Synopsys VCS and its bundled UVM 1.2 configured on PATH, a working simulator license, compatible C/C++ compilers, and Python 3.7 or later. The launcher accepts an unused output directory. Set VCS_CC and VCS_CXX when your simulator needs explicit compiler paths. Each suite keeps its compile log and a simulation log for each seed. The top-level results.tsv records the outcome of each case. An expected fault must trigger its named UVM checker. The optional --coverage flag collects separate VCS databases for each case.

```bash
python3 -B uvm_tb/vcs/run.py hc1_host_samples reticle_host_samples hc2_host_replay --out build/vcs_directed --jobs 2
python3 -B uvm_tb/vcs/run.py hc1_embeddings reticle_embeddings --out build/vcs_extended --jobs 2 --coverage
```

## Operator regressions

`group_dequant_modes` compares the 16-channel dequantizer with a Python integer model through 520 cycles. It checks result validity at each clock, all 16 rounded values, all 16 raw accumulator slices and the shared saturation flag at each group completion. Half-integer ties switch rounding mode in flight. Subsequent groups vary zero-point width, signed scales, LoRA, stalls and saturation.

`hc2_mx_scale_space` runs the 32-element, eight-lane MAC configuration. A Python oracle decodes E2M1 values, computes exact binary dot products and converts the scaled values to IEEE binary32 with `struct.pack`. The 8,192 blocks sweep all 65,536 pairs of raw E8M0 scale bytes across the eight lanes. The suite checks integer dots, combined exponents, NaN flags and binary32 results, including cancellation, signed underflow and overflow. Its negative case corrupts one expected bit of lane seven.

```sh
python3 -B uvm_tb/vcs/run.py group_dequant_modes hc2_mx_scale_space --out build/operator_checks
```

## External operator library regression

The CPU oracle runs PyTorch 2.4.1 functional RMSNorm in float64 and checks the Q16.16 floor mean of squares plus epsilon exactly at the DUT. Two instantiated engines process 48 or 64 signed Q8.8 channels in 16-lane chunks with input bubbles. Stimuli include small values, signed extrema, fixed patterns, random amplitudes, four epsilons and signed external gamma.

For every completed chunk the UVM checker verifies chunk framing, the reciprocal gain within one code of the clipped software floor, and each output bit given the validated gain. A separate comparison to the full floating-point PyTorch result uses the explicit bound for integer-mean truncation, reciprocal quantization and the two rounding stages. These dimensions are multiples of the hardware vector width.

The tested Python dependencies are listed in `uvm_tb/vcs/torch_rmsnorm/requirements.txt`. The following example runs three reproducible batches from the repository root. Each batch uses two different CPU seeds. Use an unused output directory for each run. The build directory retains the generated vectors and software seed/version receipt alongside the VCS logs.

```sh
set -e
for seed in 41021 41023 41025; do
  OPLIB_SEED="$seed" python3 -B uvm_tb/vcs/run.py torch_rmsnorm --out "build/torch_rmsnorm-$seed" --jobs 1
done
```

The companion `torch_mxfp4` suite checks the full-sized HC2 eight-lane, 32-element MAC. For each software seed, PyTorch independently decodes the E2M1 nibbles, evaluates batched matrix products in float64, applies their combined binary exponent in float64, and converts the result to binary32. The checker compares the integer dots, unbiased exponents, all FP32 bits and reserved-scale NaN flags over all 65,536 ordered scale-byte combinations. It uses the same VCS checker as the pure-Python MAC regression. Pass both suite names to run.py to verify normalization and the MAC in one invocation.

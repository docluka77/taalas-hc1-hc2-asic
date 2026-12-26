# Portable checkout and receipt conventions

[Project](../README.md) · [Audit record](../results/portability_50fd06a.json) · [Repository checks](../scripts/audit_portability.py) · [Command regression](../scripts/test_portability.py)

## Before running archived flows

Use a fresh Git checkout for experiments. Historical drivers can overwrite tracked reports, ROMs and synthesis scripts. Keep model files, PDK views and build products outside Git. Start in the repository root. Use a Linux workspace and a project-specific temporary directory with sufficient free space.

```sh
mkdir -p .build/tmp
export TMPDIR="$PWD/.build/tmp"
python3 -B scripts/audit_portability.py
python3 -B scripts/test_portability.py
make -j1 hil-bringup
```

The first command checks tracked files in the working tree, including edits. Stage new files before checking them. A full clone permits byte comparisons with the artwork's pinned Git objects. A shallow checkout reports unavailable pins separately. Credentials and private paths are checked with patterns. Review unusual files and logs manually before publishing. The regression writes command files in a temporary directory, intercepts the tool invocation and checks the paths. It never launches synthesis. The default host bring-up uses a scripted transport.

## Tools and views

| Setting | Meaning |
|---|---|
| `YOSYS`, `OPENROAD` | Executable name on PATH or an explicit executable path. Defaults are `yosys` and `openroad`. Put the matching ABC executable on PATH. |
| `TAALAS_SYNTH_JOBS` | Concurrent Stage 11 or 12 jobs, default 1. |
| `GBI_TEST_DIR` | External Stage 13/20 test harness containing `flow.tcl`, `helpers.tcl`, `flow_helpers.tcl`, `asap7/asap7.vars` and `sky130hd/sky130hd.vars` with their referenced views. |
| `ABC_SPEED_SCRIPT`, `ORFS_ROOT` | Explicit ABC script, or the OpenROAD-flow-scripts checkout used to find `flow/scripts/abc_speed.script`. The explicit setting wins. |
| `TAALAS_PNR_JOBS`, `TAALAS_PNR_THREADS` | Stage 13 process count and per-job OpenROAD threads. Both default to 1. Stage 20 uses the same thread setting. Account for their product before increasing either value. |
| `TAALAS_MODEL_ROOT` | Root for the optional historical checkpoint suites, default `models/` in this checkout. |

The old synthesis scripts expect external views under `synth/lib/` named `asap7_rvt_ff.lib`, `NangateOpenCellLibrary_typical.lib` and `sky130_fd_sc_hd__tt_025C_1v80.lib`. Supply them locally, for example via symlinks to the matching versions. Standalone Yosys scripts resolve relative to the **process working directory**. Enter the repository root and create the relevant output directories (`synth/netlists` and `synth/netlists_v3`) first. The Stage 11, 12 and 17 Python drivers create the directories and set the subprocess working directory automatically. Checkpoints and old logs in a reused tree can trigger cache reuse. Start in a fresh checkout when changing views. For the legacy OpenROAD harness use simple paths without whitespace or shell punctuation in the Yosys command strings.

Keep [the current ASAP7 flow](../pnr/asap7/README.md) separate from historical Stage 11–20 reproductions. Historical commands retain their original mapping passes. Use the [polarity-correct DFF map](../pnr/asap7/asap7_dff_techmap.v) and the current implementation scripts for new ASAP7 work. Archived benchmark scripts do not establish reset correctness or current timing closure.

## Model data and ROMs

The compiler and golden model look up the following paths under the model root. Stage 14 also requires the tokenizer and configuration in each of the first two model directories.

```text
official/HuggingFaceTB__SmolLM2-135M/model.safetensors
official/Qwen__Qwen2.5-Coder-0.5B/model.safetensors
qwen2.5-coder-7b-instruct/model-00001-of-00004.safetensors
```

An explicitly configured model root must exist. The historical suites have different behavior for missing optional inputs. Check the model list in each result before comparing it with a pretrained run. The synthetic Llama case is separate. Stories260K has its [own inputs and runner](../uvm_tb/vcs/stories_rtl/README.md).

Run simulations using the four generated ROMs from the repository root. For an out-of-tree simulator working directory, override the existing `ROM_INIT_FILE` string parameter at elaboration with the path to the corresponding HC1 hex file. The compiler now emits the same relative default as the tracked wrappers. No ROM contents changed.

## Interpreting the migration

The comparison baseline is Git commit `50fd06a`. The 102 tracked Yosys command files preserve every pass, option and ordering after stripping the historical checkout prefix. Three drivers produce 100 commands. Of these, 94 agree directly with the archived files. The six Stage 11 M14/M15 recipes across three platforms already used library submodules in the generator while the older files retained a flattened flow. The regression checks those six against the original generator digests and independently checks the entire archive. The other two files are standalone DVFS and ECC recipes.

A path starting with `rtl/`, `synth/`, `pnr/`, `paper/` or `compiler/` in a receipt is checkout-relative. Generated netlists and external views may be absent. `${UVM_HOME}`, `${VERILATOR_5_054}`, `${YOSYS}` and `${OPENROAD}` in historical JSON describe the original dependency roles. They are literal metadata and must never be evaluated as shell commands. `${TAALAS_WORKSPACE}` and `${TAALAS_RUNS}` in archived notes denote the external workspace and run directory. Host fields retain the public project host family without detailed node identifiers.

The migration preserves keys, list order, values outside the normalized text fields, tool versions, counts, measurement data and pass/fail outcomes. Logs and generated symbols may include paths in the middle of a string. Use the original Git revision for byte-level comparisons against earlier signed or hashed artifacts. The changes apply to the development branch tip. Prior objects and other branches retain their historical data.

#!/usr/bin/env python3
"""Run the historical Stage 33 scenario with assumed clock, scaling and power."""
import json
import os
import shlex
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def main():
    verilator_bin = os.environ.get("VERILATOR_BIN", shutil.which("verilator") or "verilator")
    # The Verilator Perl wrapper treats VERILATOR_BIN as its internal binary.
    # Passing the wrapper path back through that variable recurses.
    env = os.environ.copy()
    env.pop("VERILATOR_BIN", None)
    rtl_v3_files = sorted(str(p) for p in (ROOT / "rtl_v3").glob("*.sv"))
    rtl_hc2_files = sorted(str(p) for p in (ROOT / "rtl_hc2").glob("*.sv"))
    wrapper_sv = str(ROOT / "uvm_tb" / "tb_stage33_silicon_perf_wrapper.sv")
    cpp_tb = str(ROOT / "uvm_tb" / "tb_stage33_silicon_perf_energy_sim.cpp")
    obj_dir = str(ROOT / "uvm_tb" / "obj_dir_stage33_perf")

    cmd = [
        verilator_bin,
        "--cc",
        "--exe",
        "--build",
        "-j",
        "2",
        "-Wno-fatal",
        "--top-module",
        "tb_stage33_silicon_perf_wrapper",
        "--Mdir",
        obj_dir,
        *rtl_v3_files,
        *rtl_hc2_files,
        wrapper_sv,
        cpp_tb,
    ]
    print("[STAGE-33] Compiling historical scenario...")
    subprocess.run(cmd, cwd=str(ROOT), env=env, check=True)

    (ROOT / "results").mkdir(exist_ok=True)
    sim_bin = Path(obj_dir) / "Vtb_stage33_silicon_perf_wrapper"
    print("[STAGE-33] Evaluating assumptions for workloads A, B and C...")
    # A locally installed GCC may link against newer libraries than the
    # system loader finds. Keep this adjustment local to the simulator.
    if sys.platform.startswith("linux"):
        cxx = shlex.split(env.get("CXX") or "g++")
        if shutil.which(cxx[0]):
            query = subprocess.run(cxx+["-print-file-name=libatomic.so.1"],env=env,
                                   capture_output=True,text=True,timeout=10)
            lib = Path(query.stdout.strip())
            if query.returncode==0 and lib.is_absolute() and lib.is_file():
                directory = str(lib.resolve().parent)
                old = env.get("LD_LIBRARY_PATH")
                env["LD_LIBRARY_PATH"] = directory+(os.pathsep+old if old else "")
    subprocess.run([str(sim_bin)], cwd=str(ROOT), env=env, check=True)

    res_path = ROOT / "results" / "stage33_silicon_perf_energy_simulation.json"
    data = json.loads(res_path.read_text(encoding="utf-8"))
    if data["status"] != "SCENARIO_ONLY":
        raise ValueError("Expected a labelled scenario result")
    print(f"[STAGE-33] Scenario written to {res_path}")


if __name__ == "__main__":
    main()

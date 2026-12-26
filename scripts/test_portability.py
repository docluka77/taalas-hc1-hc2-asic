#!/usr/bin/env python3
"""Check legacy command generation in temporary checkouts. Never execute an EDA binary."""
import contextlib
import hashlib
import io
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]


# Original generator at 50fd06a, with only its absolute checkout prefix removed.
# The six older Stage 11 flat snapshots intentionally differ from that generator.
GENERATOR_DIGESTS = {
    "synth/taalas_hc1_layer_tile_asap7_7nm.ys": "e1202ee0ee327b7fcd64b15d91906ba264cd6520c37662718320627dd9796731",
    "synth/taalas_hc1_chip_top_asap7_7nm.ys": "3b3fdf87aa567c0e6c9d21e39035d3eb986f9c0fd6f803b99ce3509f7332f63c",
    "synth/taalas_hc1_layer_tile_nangate_45nm.ys": "600dcc6bc59c319657256f3d3902be89f2e0ae4add00fe92e64686529976a3cc",
    "synth/taalas_hc1_chip_top_nangate_45nm.ys": "80b6fddf77135a5631e3a9b574463cec650eae8898a84da9ef19f83a0fc03218",
    "synth/taalas_hc1_layer_tile_sky130_130nm.ys": "216040f792164fa7f84e8e16aa35c852d6bc244997ad8752e0b1e0e74d64267a",
    "synth/taalas_hc1_chip_top_sky130_130nm.ys": "9931c9facaaf3ac7ecb877a4f0d4b6d63393fdae8a84536c5068e07267afbd03",
}
ARCHIVE_DIGEST = "776ce65108b43f35e6b0f7253408a64eb05332a7203153843a869360599f5f8a"


class StopBeforeTool(Exception):
    pass


def require(condition, detail):
    if not condition:
        raise RuntimeError(detail)


def exercise(base):
    digest = hashlib.sha256()
    snapshots = list((ROOT / "synth").glob("*.ys")) + list((ROOT / "synth/ys_v3").glob("*.ys"))
    require(len(snapshots) == 102, "archive size")
    for path in sorted(snapshots, key=lambda p: p.relative_to(ROOT).as_posix()):
        name = path.relative_to(ROOT).as_posix()
        digest.update(name.encode() + b"\0" + path.read_text().encode() + b"\0")
    require(digest.hexdigest() == ARCHIVE_DIGEST, "normalized synthesis archive drift")
    # Use a directory with spaces and a different invocation directory.
    root = base / "portable checkout"
    root.mkdir()
    tool = base / "tool"
    scripts = ("scripts/run_multi_pdk_synth.py", "scripts/run_stage12_v3_synth.py",
               "synth/run_stage17_hc2_synth.py", "pnr/run_openroad_taalas.py")
    for f in scripts:
        (root / f).parent.mkdir(exist_ok=True)
        shutil.copyfile(ROOT / f, root / f)
    (root / "results").mkdir()
    seen = set()

    def intercept(cmd, **kw):
        require(Path(kw["cwd"]) == root and cmd[0] == str(tool), "YOSYS or cwd")
        require(cmd[1] == "-s" and not Path(cmd[2]).is_absolute(), cmd[1:])
        name = cmd[2]
        built = (root / name).read_text()
        require(str(root) not in built, "absolute checkout leaked")
        # Compare against the corresponding archived script below.
        require((ROOT / name).is_file(), "missing script " + name)
        if name in GENERATOR_DIGESTS:
            require(hashlib.sha256(built.encode()).hexdigest() == GENERATOR_DIGESTS[name], "drift " + name)
        else:
            require(built == (ROOT / name).read_text(), "script drift " + name)
        require(name not in seen, "duplicate " + name)
        seen.add(name)
        if name.startswith("synth/taalas_hc2_"):
            # Stage 17 runs four jobs at module scope. Stop at the last tool boundary.
            if len(seen) == 100:
                raise StopBeforeTool
            return subprocess.CompletedProcess(cmd, 0, "", "")
        raise StopBeforeTool

    with patch.dict(os.environ, {"YOSYS": "./tool"}), patch.object(subprocess, "run", side_effect=intercept):
        for f in scripts[:2]:
            driver = runpy.run_path(str(root / f))
            for pdk in driver["PDK_CONFIGS"]:
                for spec in driver["MODULES_SPEC"]:
                    try:
                        driver["run_single_synth"](pdk, spec)
                    except StopBeforeTool:
                        continue
                    raise RuntimeError("did not reach Yosys invocation")
        with contextlib.redirect_stdout(io.StringIO()):
            try:
                runpy.run_path(str(root / scripts[2]))
            except StopBeforeTool:
                pass
    require(len(seen) == 100, f"only {len(seen)} scripts generated")
    require(not list((root / "results").iterdir()), "test must not create receipts")
    require(GENERATOR_DIGESTS.keys() <= seen, "missing historical generator cases")
    print("Archive matches: 102. Stage 11/12/17 generation matches:", len(seen))

    # No RTL, Liberty or PDK is copied. Only the external file checks are exercised.
    env = {"ORFS_ROOT": "orfs", "GBI_TEST_DIR": "harness", "OPENROAD": "./tool", "YOSYS": "./tool"}
    with patch.dict(os.environ, env, clear=True):
        driver = runpy.run_path(str(root / scripts[3]))
        require(driver["OPENROAD_BIN"] == str(tool) == driver["YOSYS_BIN"], "tool path")
        try:
            driver["check_inputs"]("asap7")
        except FileNotFoundError:
            pass
        else:
            raise RuntimeError("missing test harness accepted")
        for name in ("harness/helpers.tcl", "harness/flow_helpers.tcl", "harness/flow.tcl",
                     "harness/asap7/asap7.vars", "harness/sky130hd/sky130hd.vars",
                     "orfs/flow/scripts/abc_speed.script"):
            (base / name).parent.mkdir(parents=True, exist_ok=True)
            (base / name).touch()
        for platform in ("asap7", "sky130hd"):
            driver["check_inputs"](platform)
        os.environ["ABC_SPEED_SCRIPT"] = "explicit.script"
        (base / "explicit.script").touch()
        driver = runpy.run_path(str(root / scripts[3]))
        require(driver["ABC_SPEED_SCRIPT"] == str(base / "explicit.script"), "explicit ABC override")
    print("Stage 13/20 path checks passed")


if __name__ == "__main__":
    previous = Path.cwd()
    with tempfile.TemporaryDirectory() as temp:
        try:
            os.chdir(temp)
            exercise(Path.cwd())
        finally:
            os.chdir(previous)

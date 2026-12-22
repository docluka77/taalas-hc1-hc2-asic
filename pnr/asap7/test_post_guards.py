"""Replay the MBIST run and reject incomplete evidence in a private scratch directory."""
import json
from pathlib import Path
import shutil
import sys
import tempfile
from post_activity import convert
from post_evidence import audit_fm, audit_gls, audit_openroad
from run_post import run
from run_stages import digest, require


def test_guards(route, recorded, scratch):
    r = json.loads((recorded / "receipt.json").read_text())
    require(r["mode"] == "mbist" and r["step"] == "done" and not r["signoff"], "Need MBIST evidence")
    checks = []

    def reject(name, call):
        try:
            call()
        except (RuntimeError, ValueError, FileNotFoundError):
            checks.append(name)
        else:
            raise RuntimeError("Accepted " + name)

    def corrupt(step, file, old, new, call):
        path = scratch / step / file
        contents = path.read_text()
        require(old in contents, "Cannot perturb " + file)
        path.write_text(contents.replace(old, new, 1))
        try:
            reject(step + "/" + file, call)
        finally:
            path.write_text(contents)

    hashes = dict(r["drt_sha256"], **{"routed.v": "0" * 64})
    reject("changed DRT netlist hash", lambda: run("mbist", route, hashes, scratch / "unexpected",
                                                   execute=lambda *_: sys.exit("Unexpected EDA launch")))
    require(not (scratch / "unexpected").exists(), "Late input check")
    for step, names in {
        "rcx": ["openroad.log", "routed.spef"],
        "sta_tt": ["openroad.log", "annotation.rpt", "max.rpt", "min.rpt", "routed.sdf"],
        "gls_tt": ["compile.log", "sdfAnnotateInfo", "run.log"],
        "power": ["openroad.log", "missing.tsv", "grid.VDD.currents.csv", "grid.VSS.currents.csv",
                  "grid.VDD.voltages.csv", "grid.VSS.voltages.csv"],
        "fm": ["fm.log"],
    }.items():
        (scratch / step).mkdir()
        for name in names:
            shutil.copyfile(recorded / step / name, scratch / step / name)
    for s in ("rcx", "sta_tt", "power"):
        audit_openroad(scratch / s, "mbist", s, "tt")
    require(audit_fm(scratch / "fm", "mbist")["passing"] == 208, "Formality baseline")
    gls = scratch / "gls_tt"
    require(audit_gls(gls, "mbist", 0)["runtime_clean"], "Expected passing TT")
    corrupt("rcx", "routed.spef", "*D_NET ", "*REMOVED ", lambda: audit_openroad(scratch / "rcx", "mbist", "rcx", "tt"))
    corrupt("sta_tt", "routed.sdf", "(TIMESCALE 1ps)", "(TIMESCALE 1ns)",
            lambda: audit_openroad(scratch / "sta_tt", "mbist", "sta_tt", "tt"))
    corrupt("gls_tt", "sdfAnnotateInfo", "Timing Checks", "ABSENT", lambda: audit_gls(gls, "mbist", 0))
    corrupt("power", "openroad.log", "clocks=1 missing=0", "clocks=1 missing=1",
            lambda: audit_openroad(scratch / "power", "mbist", "power", "tt"))
    corrupt("fm", "fm.log", "No unmatched points.", "1 unmatched point.", lambda: audit_fm(scratch / "fm", "mbist"))
    for label, replacement in (("false pass after fatal", "Fatal: test\nMBIST_POST_PASS"),
                               ("runtime violation", "Timing violation in dut\nMBIST_POST_PASS"),
                               ("no pass banner", "MISSING")):
        text = (recorded / "gls_tt/run.log").read_text()
        (gls / "run.log").write_text(text.replace("MBIST_POST_PASS", replacement))
        require(not audit_gls(gls, "mbist", 0)["runtime_clean"], label)
        checks.append(label)
    vcd = recorded / "gls_tt/active.vcd"
    convert(vcd, scratch, "mbist")
    require(digest(scratch / "activity.tsv") == r["results"]["activity"]["tsv_sha256"], "VCD replay changed")
    bad = scratch / "wrong.vcd"
    bad.write_text(vcd.read_text().replace("100fs", "1ns", 1))
    reject("wrong VCD precision", lambda: convert(bad, scratch, "mbist"))
    return checks


if __name__ == "__main__":
    drt, original, parent = map(Path, sys.argv[1:])
    with tempfile.TemporaryDirectory(dir=parent) as tmp:
        print(json.dumps(test_guards(drt, original, Path(tmp))))

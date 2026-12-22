#!/usr/bin/env python3
"""Exercise restart and rejection logic using an existing MBIST run. No EDA launch."""
from pathlib import Path
import argparse
import re
import json
import shutil
import tempfile

import run_stages as rs


def rejected(reason, call, message):
    try:
        call()
    except RuntimeError as exc:
        rs.require(message in str(exc), f"{reason} unexpected error: {exc}")
        return reason
    raise AssertionError(reason + " accepted")


def exercise(initial, recorded, work):
    called = []
    results = []
    chain = work / "chain"

    def replay(step, dest, env):
        called.append(step)
        if len(called) == 3:
            return 124
        corner, parent, files = rs.STEPS[step]
        rs.require(env["STORIES_MODE"] == "mbist" and env["STORIES_CORNER"] == corner, "wrong mode")
        inp = Path(env["STORIES_INPUT"])
        if parent is None:
            rs.require(inp == initial.resolve().parent, "seed input")
        else:
            source = json.loads((chain / (parent + ".json")).read_text())
            rs.require(inp == chain / source["attempt"], "checkpoint selection")
        for f in files + ["openroad.log"]:
            shutil.copyfile(recorded / step / f, dest / f)
        return 0

    def run():
        return rs.run_chain("mbist", initial, chain, execute=replay, metadata={"replay_only": True})

    results.append(rejected("timeout", run, "exit 124"))
    rs.require(called == ["seed", "gpl", "cts"] and not (chain / "cts.json").exists(),
               "Advanced after nonzero return")
    drt = run()
    rs.require(called == ["seed", "gpl", "cts"] + list(rs.STEPS)[2:], "Repeated earlier work")
    count = len(called)
    rs.require(run() == drt and len(called) == count, "Reran completed work")
    results += ["resume_from_cts", "skip_verified_chain"]

    def corrupt(step, file, change, label, error):
        directory = chain / json.loads((chain / (step + ".json")).read_text())["attempt"]
        path = directory / file
        before = path.read_bytes()
        try:
            if change is None:
                path.unlink()
            else:
                path.write_bytes(change(before))
            results.append(rejected(label, run, error))
        finally:
            path.write_bytes(before)

    corrupt("gpl", "gpl.odb", lambda b: b + b"x", "changed_odb", "Artifact drift gpl")
    corrupt("grt", "route.guide", lambda b: b"", "empty_guides", "Invalid size")
    corrupt("grt", "openroad.log", lambda b: re.sub(rb"(?m)^(Total\s+\d+\s+\d+\s+[\d.]+%\s+0\s*/\s*0\s*/\s*)0", rb"\g<1>1", b),
            "overflow", "Global routing overflow")
    corrupt("grt", "route.segments", lambda b: b"changed_" + b, "wrong_net", "Unexpected route segment net")
    corrupt("sta_tt", "openroad.log", lambda b: b.replace(b"corner=tt", b"corner=ss"),
            "wrong_corner", "Missing stage marker")
    corrupt("drt", "drc.rpt", None, "absent_drc", "Missing drc.rpt")
    corrupt("drt", "drc.rpt", lambda _: b"violation\n", "nonempty_drc", "Invalid size")
    corrupt("drt", "openroad.log", lambda b: b + b"\n[INFO DRT-0199] Number of violations = 7.\n",
            "residual_markers", "Nonzero or missing")
    corrupt("drt", "openroad.log", lambda b: re.sub(rb" routed=(1|true)", b" routed=0", b),
            "unrouted", "Incomplete detailed")
    rs.require(count == len(called), "Unexpected execution during rejection tests")
    return results


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("mapped", type=Path)
    ap.add_argument("recorded", type=Path, help="one directory per step named seed, gpl, cts, ...")
    ap.add_argument("scratch", type=Path, help="existing external scratch directory")
    args = ap.parse_args()
    with tempfile.TemporaryDirectory(dir=str(args.scratch.resolve(strict=True))) as tmp:
        passed = exercise(args.mapped, args.recorded, Path(tmp))
        print(json.dumps(dict(replay_only=True, checks=passed)))

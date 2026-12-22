#!/usr/bin/env python3
"""Run immutable, independently restartable OpenROAD steps. Python 3.8+."""
import argparse
from collections import Counter
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess

FLOW = Path(__file__).resolve().parent
STEPS = {
    # step: (corner, directory supplying inputs, required outputs)
    "seed": ("ss", None, ["floorplan_pdn.odb"]),
    "gpl": ("ss", "seed", ["gpl.odb"]),
    "cts": ("ss", "gpl", ["placed_cts.odb", "cts.rpt"]),
    "grt": ("ff", "cts", ["grt.odb", "route.guide", "route.segments"]),
    "sta_ss": ("ss", "grt", ["max.rpt", "min.rpt"]),
    "sta_tt": ("tt", "grt", ["max.rpt", "min.rpt"]),
    "sta_ff": ("ff", "grt", ["max.rpt", "min.rpt"]),
    "drt": ("ss", "grt", ["routed.odb", "routed.v", "coverage.csv", "drc.rpt"]),
}
TOP = {"stories": "taalas_stories260k_top", "mbist": "taalas_sram_mbist_ctrl"}


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def now():
    return datetime.datetime.now().astimezone().isoformat(timespec="seconds")


def digest(path):
    h = hashlib.sha256()
    require(path.is_file() and not path.is_symlink(), "Invalid file " + str(path))
    with path.open("rb") as fd:
        for block in iter(lambda: fd.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def put(path, data):
    temp = path.with_suffix(f".{os.getpid()}.next")
    with temp.open("x") as f:
        json.dump(data, f, indent=2, allow_nan=False)
        f.write("\n")
    temp.replace(path)


def netlist_header(path):
    with path.open() as f:
        return f.read(8192)


def audit_routes(work, total):
    """Compare net identities, not just file lengths. M1 via landings are legal."""
    layers = Counter()
    remaining = set()
    for file, fields in [("route.guide", 5), ("route.segments", 6)]:
        current, entries, count = None, 0, 0
        with (work / file).open() as f:
            for line in f:
                parts = line.split()
                if not parts:
                    continue
                if current is None:
                    require(len(parts) == 1 and parts[0] not in ("(", ")"), "Bad route header")
                    current = parts[0]
                    if fields == 5:
                        require(current not in remaining, "Duplicate route")
                        remaining.add(current)
                    else:
                        require(current in remaining, "Unexpected route segment net")
                        remaining.remove(current)
                    entries = -1
                elif entries == -1:
                    require(parts == ["("], "Missing route start")
                    entries = 0
                elif parts == [")"]:
                    require(entries > 0, "Empty route")
                    current = None
                    count += 1
                else:
                    require(len(parts) == fields, "Invalid routing record")
                    entries += 1
                    if fields == 6:
                        x, y, layer, u, v, other = parts
                        if layer == other and (x != u or y != v):
                            require(layer in ("M2", "M3", "M4", "M5", "M6", "M7"),
                                    "Out-of-range global wire " + layer)
                            layers[layer] += 1
        require(current is None and count == total, "Incomplete route list")
    require(not remaining and layers, "Route set mismatch")
    return dict(matched_nets=total, nonzero_wire_segments=dict(layers))


def metrics_for(work, mode, step):
    corner, _, required = STEPS[step]
    required = list(required)
    if mode == "stories" and step.startswith("sta_"):
        required.append("ram_hold.rpt")
    for item in required:
        f = work / item
        require(f.is_file() and not f.is_symlink(), "Missing " + item)
        require((f.stat().st_size == 0) == (item == "drc.rpt"), "Invalid size " + item)
    text = (work / "openroad.log").read_text(errors="replace")
    tag = f"mode={mode} step={step} top={TOP[mode]} corner={corner}"
    for marker in ("STORIES_BEGIN ", "STORIES_END "):
        require(text.splitlines().count(marker + tag) == 1, "Missing stage marker " + tag)
    require(not re.search(r"(?m)^(?:Error:|Fatal:|\[ERROR|\[FATAL)", text), "Tool error")
    require(re.findall(r"STORIES_VIEWS corner=(\w+) rvt=5 nominal_sram=4", text) == [corner],
            "Wrong or merged corners")
    require(" time 1ps" in text and " capacitance 1fF" in text, "Unexpected units")
    warnings = Counter(re.findall(r"(?m)^\[WARNING ([^]]+)\]", text))
    require(not ({"STA-1111", "STA-1140"} & set(warnings)), "Library collision")
    if mode == "stories":
        require("STORIES_RAM_LOCK count=53 pg=106" in text, "No SRAM evidence")
    data = dict(warnings=dict(warnings), signoff=False)
    if step == "gpl":
        end = re.findall(r"Finished with Overflow:\s*([0-9.eE+-]+)", text)
        require(end and 0 <= float(end[-1]) <= 0.10, "Placement did not converge")
        data["placement_overflow"] = float(end[-1])
    elif step == "cts":
        summary = (work / "cts.rpt").read_text()
        for field, label in [("roots", "Clock Roots"), ("buffers", "Buffers Inserted"), ("sinks", "Sinks")]:
            result = re.search(r"Total number of " + label + r":\s*(\d+)", summary)
            require(result and int(result[1]) > 0, "Empty CTS " + field)
            data[field] = int(result[1])
        require(data["roots"] == 1, "Unexpected clock roots")
    elif step == "grt":
        passes = text.split("[INFO GRT-0096] Final congestion report:")[1:]
        require(len(passes) == 2, "Missing initial or repaired congestion report")
        data["passes"] = []
        for report in passes:
            match = re.search(r"(?m)^Total\s+(\d+)\s+(\d+)\s+[\d.]+%\s+(\d+)\s*/\s*(\d+)\s*/\s*(\d+)\s*$", report)
            nets = re.search(r"GRT-0014\] Routed nets:\s*(\d+)", report)
            require(match and nets and int(nets[1]) > 0, "Incomplete GRT")
            capacity, demand, x, y, total = map(int, match.groups())
            require(capacity and demand and not (x or y or total), "Global routing overflow")
            data["passes"].append(dict(resource=capacity, demand=demand,
                                       overflow=total, nets=int(nets[1])))
        data.update(audit_routes(work, data["passes"][-1]["nets"]))
    elif step.startswith("sta_"):
        slacks = re.findall(r"(?m)^worst slack\s+(-?[\d.]+)$", text)
        tns = re.findall(r"(?m)^tns\s+(-?[\d.]+)$", text)
        require(len(slacks) == 2 and len(tns) == 1 and "STORIES_RC estimate_only=1" in text,
                "Missing GRT STA evidence")
        data.update(rc_estimate_only=True, worst_max_ps=float(slacks[0]),
                    worst_min_ps=float(slacks[1]), tns_max_ps=float(tns[0]))
        data["timing_violations"] = min(map(float, slacks)) < 0
        for report in required:
            timing = (work / report).read_text()
            values = re.findall(r"(?m)^\s*(-?[\d.]+)\s+slack \((?:MET|VIOLATED)\)", timing)
            require(values and "Startpoint:" in timing and "Endpoint:" in timing, "No path " + report)
            if report == "ram_hold.rpt":
                require("STORIES_RAM_INPUTS data=4236 address=543 controls=106 excluded_clocks=53" in text,
                        "Incorrect RAM pin set")
                data["worst_ram_min_ps"] = min(map(float, values))
    elif step == "drt":
        counts = re.findall(r"DRT-0199\]\s+Number of violations = (\d+)\.", text)
        require(counts and int(counts[-1]) == 0, "Nonzero or missing final DRT count")
        require(re.search(r"(?m)^STORIES_DRT violations=0 routed=(?:1|true)$", text),
                "Incomplete detailed routing")
        require(re.search(r"\bmodule\s+" + TOP[mode] + r"\b", netlist_header(work / "routed.v")),
                "Unexpected output top")
        data.update(router_markers=list(map(int, counts)), design_is_routed=True)
    return data, {item: digest(work / item) for item in required + ["openroad.log"]}


def local_execute(step, directory, env):
    with (directory / "openroad.log").open("x") as log:
        return subprocess.call(["openroad", "-threads", "1", "-no_init", "-exit",
                                str(FLOW / "stories_stage.tcl")], env=env, cwd=directory,
                               stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT)


def run_chain(mode, initial, root, plan=None, execute=local_execute, before=None,
              metadata=None, expected_hash=None):
    """Resume only a complete hash-verified prefix. Each attempt has a fresh directory."""
    initial, root = initial.resolve(strict=True), root.resolve()
    require(mode in TOP and (mode == "stories") == bool(plan), "Mode/plan mismatch")
    require(FLOW.parents[1] not in [root, *root.parents], "Use an external run directory")
    require(root != initial.parent and root not in initial.parents, "Use distinct inputs")
    require(initial.name == ("mapped.v" if mode == "mbist" else "floorplan_pdn.odb"),
            "Unexpected input name")
    root.mkdir(exist_ok=True)
    with (root / "chain.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        seed_hash = digest(initial)
        require(expected_hash is None or seed_hash == expected_hash, "Upstream SHA-256 mismatch")
        src = ["stories_stage.tcl", "stories_corners.tcl", "stories.sdc", "run_stages.py"]
        context = dict(mode=mode, top=TOP[mode], input_sha256=seed_hash,
                       plan_sha256=digest(plan) if plan else None,
                       sources={file: digest(FLOW / file) for file in src},
                       metadata=metadata or {})
        loc = {None: initial.parent, "seed": initial.parent}
        parent_hash = seed_hash
        for step, (corner, prev, _) in STEPS.items():
            if step == "seed" and mode == "stories":
                continue
            receipt = root / (step + ".json")
            key = dict(context=context, step=step, parent_receipt_or_seed=parent_hash, corner=corner)
            if receipt.exists():
                saved = json.loads(receipt.read_text())
                require(saved["key"] == key and saved["state"] == "complete", "Context drift " + step)
                directory = root / saved["attempt"]
                require(directory.resolve().parent == root and not directory.is_symlink(), "Unsafe attempt")
                values, hashes = metrics_for(directory, mode, step)
                require(values == saved["metrics"] and hashes == saved["sha256"], "Artifact drift " + step)
                print("VERIFIED", step, flush=True)
            else:
                if before:
                    before(step)
                if plan:
                    require(digest(plan) == context["plan_sha256"], "Macro plan changed")
                if prev is None or (mode == "stories" and prev == "seed"):
                    require(digest(initial) == seed_hash, "Seed changed during wait")
                else:
                    prior = json.loads((root / (prev + ".json")).read_text())
                    for file in STEPS[prev][2]:
                        require(digest(loc[prev] / file) == prior["sha256"][file], "Changed input " + file)
                directory = root / ("%s-%d" % (step, len(list(root.glob(step + "-*"))) + 1))
                directory.mkdir()
                data = dict(key=key, attempt=directory.name, started=now(), state="running")
                put(root / "status.json", data)
                try:
                    env = dict(os.environ, STORIES_MODE=mode, STORIES_STAGE=step,
                               STORIES_CORNER=corner, STORIES_FLOW=str(FLOW),
                               STORIES_INPUT=str(loc[prev]), TMPDIR=str(directory),
                               OMP_NUM_THREADS="1", MKL_NUM_THREADS="1", OPENBLAS_NUM_THREADS="1",
                               NUMEXPR_NUM_THREADS="1")
                    if plan:
                        env["MACRO_PLAN"] = str(plan.resolve(strict=True))
                    print("START", step, directory.name, flush=True)
                    rc = execute(step, directory, env)
                    require(rc == 0, f"OpenROAD {step} exit {rc}")
                    values, hashes = metrics_for(directory, mode, step)
                    data.update(state="complete", ended=now(), metrics=values, sha256=hashes)
                    put(receipt, data)
                except Exception as exc:
                    data.update(state="failed", ended=now(), error=str(exc))
                    put(directory / "failure.json", data)
                    put(root / "status.json", data)
                    raise
            loc[step] = directory
            parent_hash = digest(receipt)
        put(root / "status.json", dict(state="route_checked", time=now(), mode=mode,
                                       last_receipt_sha256=parent_hash, signoff=False))
        return loc["drt"]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=TOP)
    parser.add_argument("initial", type=Path)
    parser.add_argument("root", type=Path)
    parser.add_argument("--plan", type=Path)
    parser.add_argument("--expected-hash")
    a = parser.parse_args()
    platform = Path(os.environ["ASAP7"]).resolve(strict=True)
    os.environ["ASAP7"] = str(platform)
    tool = subprocess.check_output(["openroad", "-version"], text=True).strip()
    run_chain(a.mode, a.initial, a.root, a.plan, expected_hash=a.expected_hash,
              metadata=dict(platform=str(platform), openroad=tool))

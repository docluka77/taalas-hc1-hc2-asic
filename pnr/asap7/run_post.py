#!/usr/bin/env python3
"""Post-DRT evidence collection. Every run uses a fresh output directory."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
from post_evidence import audit_fm, audit_gls, audit_openroad
from run_stages import FLOW, digest, metrics_for, now, put, require

REPO = FLOW.parents[1]
CORNERS = ("ss", "tt", "ff")
VECTORS = {"IMG": "image.txt", "TOK": "ref.txt", "SCORES": "logits.txt"}


def stubs(work):
    with (work / "macros.v").open("x") as f:
        for master, width, addr in [("fakeram_2048x128", 128, 11), ("fakeram_512x128", 128, 9),
                                    ("fakeram7_2048x39", 39, 11), ("fakeram7_256x32", 32, 8)]:
            print(f"module {master}(rd_out,addr_in,we_in,wd_in,clk,ce_in);\n"
                  f" output [{width-1}:0] rd_out;\n input [{addr-1}:0] addr_in;\n"
                  f" input we_in;\n input [{width-1}:0] wd_in;\n input clk,ce_in;\nendmodule", file=f)


def local(step, work, env, cmd, log):
    with (work / log).open("x") as out:
        return subprocess.call(cmd, cwd=work, env=env, stdout=out, stderr=subprocess.STDOUT,
                               stdin=subprocess.DEVNULL)


def run(mode, route, expected, out, plan=None, vectors=None, execute=local, metadata=None):
    require(route == route.resolve(strict=True) and out == out.resolve(), "Unresolved paths")
    require(out != route and route not in out.parents, "Keep the DRT checkpoint immutable")
    metrics, hashes = metrics_for(route, mode, "drt")
    require(hashes == expected, "DRT receipt mismatch")
    env = dict(os.environ, POST_MODE=mode, POST_ROUTE=str(route), POST_INPUT=str(out),
               POST_REPO=str(REPO), STORIES_FLOW=str(FLOW), MAKEFLAGS="-j1",
               CUDA_VISIBLE_DEVICES="", OMP_NUM_THREADS="1", OPENBLAS_NUM_THREADS="1",
               MKL_NUM_THREADS="1", NUMEXPR_NUM_THREADS="1", PYTHONDONTWRITEBYTECODE="1")
    pdk = Path(env["ASAP7"]).resolve(strict=True)
    env["ASAP7"] = str(pdk)
    inputs = {name: digest(pdk / name) for name in
              ("rcx_patterns.rules", "verilog/asap7_rvt_vcs_timing.v", "verilog/asap7_rvt_formality.v")}
    sim = ["./simv", "-no_save", "+sdfverbose"]
    if mode == "stories":
        require(plan and vectors and plan.is_absolute() and vectors.is_absolute(), "Missing plan or vectors")
        env["MACRO_PLAN"] = str(plan)
        inputs["plan"] = digest(plan)
        for key, filename in VECTORS.items():
            inputs[filename] = digest(vectors / filename)
            sim.append(f"+{key}={vectors / filename}")
    out.mkdir()
    results, issues = {}, []
    record = dict(mode=mode, started=now(), metadata=metadata, drt=metrics, drt_sha256=hashes,
                  inputs=inputs, results=results, issues=issues, signoff=False, precision_fs=100,
                  predictive_pdk=True, nominal_sram_only=(mode == "stories"))

    def update(state, step):
        record.update(state=state, step=step, updated=now())
        put(out / "receipt.json", record)

    def launch(name, cmd, log, folder=None, **settings):
        update("running", name)
        w = folder or (out / name)
        if folder is None:
            w.mkdir()
        context = dict(env, TMPDIR=str(w), TMP=str(w), TEMP=str(w), XDG_CACHE_HOME=str(w), **settings)
        rc = execute(name, w, context, list(map(str, cmd)), log)
        put(w / (name + ".exit.json"), dict(status=rc, ended=now()))
        return rc

    def physical(step, c):
        if step != "rcx":
            require(results["rcx"]["spef_sha256"] == digest(out / "rcx/routed.spef"), "SPEF drift")
        rc = launch(step, ["openroad", "-threads", "1", "-no_init", "-exit", FLOW / "post_route.tcl"],
                    "openroad.log", POST_STEP=step, STORIES_CORNER=c)
        require(rc == 0, step + " process failure")
        results[step] = audit_openroad(out / step, mode, step, c)

    try:
        physical("rcx", "tt")
        for c in CORNERS:
            physical("sta_" + c, c)
            sta = results["sta_" + c]
            if not sta["timing_met"]:
                issues.append(c + ": STA violation")
            if sta["unannotated"] or sta["partially_unannotated"]:
                issues.append(c + ": review SPEF annotation")
        w = out / "fm"
        w.mkdir()
        if mode == "stories":
            stubs(w)
        rc = launch("fm", ["fm_shell", "-f", FLOW / "post_fm.tcl"], "fm.log", w)
        require(not rc, "Formality process failure")
        results["fm"] = audit_fm(w, mode)
        for c in CORNERS:
            step = "gls_" + c
            w = out / step
            require(digest(out / ("sta_" + c) / "routed.sdf") == results["sta_" + c]["sdf_sha256"], "SDF drift")
            rc = launch(step, ["bash", FLOW / "compile_post.sh", c], "build.log")
            require(not rc, step + " compile")
            rc = launch("sim_" + c, sim + (["+VCD=active.vcd"] if c == "tt" else []), "run.log", w)
            result = results[step] = audit_gls(w, mode, rc)
            if not result["runtime_clean"]:
                issues.append(c + ": GLS failed or timing violations")
            if any(k.startswith("SDF") or k == "DRTZ" for k in result["compile_warnings"]):
                issues.append(c + ": review SDF warnings")
            if mode == "mbist" and c == "ss" and not result["runtime_clean"]:
                rc = launch("diagnostic_ss", sim + ["+HALF_NS=1.000"], "diagnostic.log", w)
                results["diagnostic_ss"] = audit_gls(w, mode, rc, True)
        if results["gls_tt"]["runtime_clean"]:
            vcd = out / "gls_tt/active.vcd"
            rc = launch("activity", [sys.executable, "-B", FLOW / "post_activity.py", vcd, mode], "convert.log")
            require(not rc, "VCD conversion")
            activity = results["activity"] = json.loads((out / "activity/activity.json").read_text())
            activity.update(vcd_sha256=digest(vcd), tsv_sha256=digest(out / "activity/activity.tsv"))
            require(activity["cycles"] == (2167 if mode == "mbist" else 64), "Unexpected activity window")
            physical("power", "tt")
            issues.append("EM currents only, no qualified current limits")
        else:
            issues.append("TT runtime not clean, power and IR/EM blocked")
        require(hashes == metrics_for(route, mode, "drt")[1], "Routed checkpoint changed")
        update("evidence_with_gaps" if issues else "evidence_only", "done")
        return record
    except Exception as exc:
        record["error"] = str(exc)
        update("failed", record.get("step"))
        raise


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("mode", choices=["stories", "mbist"])
    for field in ["route", "receipt", "out"]:
        ap.add_argument(field, type=Path)
    ap.add_argument("--plan", type=Path)
    ap.add_argument("--vectors", type=Path)
    a = ap.parse_args()
    source = json.loads(a.receipt.read_text())
    if "mbist" in source and a.mode == "mbist":
        source = source["mbist"]["stages"]["drt"]
    else:
        require(source["state"] == "complete" and a.route.name == source["attempt"], "Wrong upstream")
    summary = run(a.mode, a.route, source["sha256"], a.out, a.plan, a.vectors)
    print(summary["state"], a.out / "receipt.json")
    sys.exit(2 if summary["issues"] else 0)

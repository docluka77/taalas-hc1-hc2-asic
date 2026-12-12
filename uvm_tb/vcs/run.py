"""Compile and run the selected repository UVM suites with Synopsys VCS."""
import argparse
import csv
import hashlib
import json
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import shlex
import subprocess
import sys

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
METRICS = "line+cond+branch+tgl+fsm+assert"

KV_TOP_LAYERS = {
    "hc1_long_context": 4,
    "reticle_long_context": 32,
    "hc1_interleaved": 4,
    "reticle_interleaved": 32,
    "users8": 32,
    "users16": 32,
    "users32": 32,
    "users64": 32,
    "partition8_users64": 8,
    "partition32_users64": 32,
    "hc1_kv_ded": 4,
    "reticle_kv_ded": 32,
    "reticle_recovery64": 32,
    "reticle_live": 32,
    "reticle_live_short": 32,
}
KV_SG13_MODELS = (
    "RM_IHPSG13_1P_core_behavioral.v",
    "RM_IHPSG13_1P_core_behavioral_bm_bist.v",
    "RM_IHPSG13_1P_8192x32_c4.v",
    "RM_IHPSG13_1P_4096x16_c3_bm_bist.v",
)


def invoke(command, directory, logfile, timeout):
    with (directory / logfile).open("w") as out:
        out.write(" ".join(shlex.quote(str(arg)) for arg in command) + "\n")
        out.flush()
        return subprocess.run(command, cwd=directory, stdout=out,
                              stderr=subprocess.STDOUT, timeout=timeout).returncode


def sources(manifest):
    args = []
    for line in manifest.read_text().splitlines():
        if not line or line.startswith("#"):
            continue
        if line.startswith("+define+"):
            args.append(line)
            continue
        prefix = "+incdir+" if line.startswith("+incdir+") else ""
        path = (REPO / line[len(prefix):]).resolve(strict=True)
        args.append(prefix + str(path))
    return args


# VCS immediate assertion failures can leave the process status and UVM
# error counts at zero. They must also invalidate an expected-fault run.
SIM_FAILURE = re.compile(
    r"^(?:Error[-:]|Fatal[-:]|Assertion .*?\bfailed\b|\s*Offending\s+'|.*?started at .*? failed at )",
    re.M | re.I,
)


def simulate(entry):
    number, row, build, coverage, timeout, kv_layers, kv_sg13 = entry
    test, seed = row[:2]
    flags = shlex.split(row[2]) if len(row) >= 3 else []
    flags = [arg.replace("{work}", str(build)) for arg in flags]
    case = build / ("%02d_%s_%s" % (number, test, seed))
    case.mkdir()
    command = [str(build / "simv"), "+UVM_TESTNAME=" + test, "+ntb_random_seed=" + seed,
               "+UVM_VERBOSITY=UVM_LOW"] + flags
    if coverage:
        command.extend(["-cm", METRICS, "-cm_dir", str(case / "case.vdb"), "-cm_name", case.name])
    status = invoke(command, case, "sim.log", timeout)
    log = (case / "sim.log").read_text(errors="replace")
    counts = [re.findall(r"^UVM_" + key + r"\s*:\s*(\d+)\s*$", log, re.M)
              for key in ("ERROR", "FATAL")]
    verdict = "FAIL"
    if all(counts) and not SIM_FAILURE.search(log):
        errors = sum(int(items[-1]) for items in counts)
        if len(row) >= 5 and row[3] == "EXPECTED_FAIL":
            if status in (0, 1) and errors and re.search(
                    r"^UVM_(?:ERROR|FATAL) [^\n]*\[" + re.escape(row[4]) + r"\]", log, re.M):
                verdict = "EXPECTED_FAIL"
        elif status == 0 and errors == 0 and re.search(
                r"^UVM_INFO [^\n]*\[NEW_UVM_PASS\]", log, re.M):
            verdict = "PASS"
    if verdict == "PASS" and kv_layers:
        mode = re.findall(r"^KV_MODE pipeline=(\d) sg13=(\d)$", log, re.M)
        rows = [
            tuple(map(int, fields))
            for fields in re.findall(r"^KV_CADENCE layer=(\d+) reads=(\d+) beats=(\d+)$", log, re.M)
        ]
        if (mode != [("1", str(int(kv_sg13)))] or sorted(layer for layer, _, _ in rows) != list(range(kv_layers))
                or any(not reads or reads != beats for _, reads, beats in rows)):
            print(f"Missing or inconsistent KV mode/cadence receipt in {case / 'sim.log'}", flush=True)
            verdict = "FAIL"
    return test, seed, verdict, str(case / "sim.log")


def main():
    choices = sorted(p.parent.name for p in HERE.glob("*/tests.tsv"))
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("suites", nargs="+", choices=choices)
    parser.add_argument("--out", type=Path, required=True, help="new directory for this run")
    parser.add_argument("--jobs", type=int, choices=(1, 2), default=1)
    parser.add_argument("--coverage", action="store_true")
    parser.add_argument("--stories-rows",type=int,choices=(1,4),default=4)
    parser.add_argument("--head-bits",type=int,choices=(8,10),default=8)
    parser.add_argument("--stories-sg13",type=Path,help="IHP functional SRAM views for stories_rtl")
    parser.add_argument("--kv-pipeline", action="store_true",
                        help="verify the registered ECC-to-Flash boundary on supported HC1 and reticle suites")
    parser.add_argument("--kv-sg13", type=Path, metavar="VIEW_DIR",
                        help="use official IHP SG13G2 functional SRAM views and enable the KV pipeline")
    parser.add_argument("--partition-positions", type=int, metavar="1..1024",
                        help="shorten the partition run for bring-up")
    args = parser.parse_args()
    partitions = {"partition8_users64", "partition32_users64"}
    if args.partition_positions is not None:
        if len(args.suites) != 1 or args.suites[0] not in partitions or not 1 <= args.partition_positions <= 1024:
            parser.error("--partition-positions requires one partition suite and a value from 1 to 1024")
    if partitions.intersection(args.suites) and not (args.kv_pipeline or args.kv_sg13):
        parser.error("partition suite requires --kv-pipeline or --kv-sg13")
    kv_pipeline = args.kv_pipeline or args.kv_sg13 is not None
    kv_flags, kv_sources, models = [], [], []
    if kv_pipeline:
        unsupported = sorted(set(args.suites) - KV_TOP_LAYERS.keys())
        if unsupported:
            parser.error("KV pipeline is unsupported for " + ", ".join(unsupported))
        kv_flags.extend(["+define+TAALAS_KV_PIPELINE_TEST", "+incdir+" + str(REPO / "uvm_tb")])
    if args.kv_sg13 is not None:
        if any(name.endswith("_kv_ded") for name in args.suites):
            parser.error("KV DED injection requires the logical bank array; omit --kv-sg13 for those suites")
        views = args.kv_sg13.resolve()
        models = [views / name for name in KV_SG13_MODELS]
        missing = [str(path) for path in models if not path.is_file()]
        if missing:
            parser.error("missing requested SG13G2 models: " + ", ".join(missing))
        kv_flags.extend(["+define+TAALAS_KV_SG13G2", "+define+FUNCTIONAL", "+incdir+" + str(views)])
        kv_sources = [str(REPO / "rtl_v3" / "taalas_kv_sram_bank_sg13g2.sv"), *map(str, models)]
    dest = args.out.resolve()
    dest.mkdir(parents=True, exist_ok=False)
    (dest / "tmp").mkdir()
    if kv_pipeline:
        receipt = {
            "pipeline": kv_pipeline,
            "sg13g2": args.kv_sg13 is not None,
            "models": {str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in models},
        }
        (dest / "kv_mode.json").write_text(json.dumps(receipt, indent=2) + "\n")
    for name in ("TMP", "TEMP", "TMPDIR"):
        os.environ[name] = str(dest / "tmp")
    passed = True
    with (dest / "results.tsv").open("w") as table:
        writer = csv.writer(table, delimiter="\t", lineterminator="\n")
        writer.writerow(("suite", "test", "seed", "verdict", "log"))
        for name in args.suites:
            suite, build = HERE / name, dest / name
            build.mkdir()
            top = (suite / "top.txt").read_text().strip()
            command = ["vcs", "-full64", "-sverilog", "-timescale=1ns/1ps", "-ntb_opts", "uvm-1.2",
                       "-cc", os.environ.get("VCS_CC", "gcc"), "-cpp", os.environ.get("VCS_CXX", "g++"),
                       "-top", top, "-o", str(build / "simv")]
            if (suite / "compile.args").exists():
                command.extend(shlex.split((suite / "compile.args").read_text()))
            if args.coverage:
                command.extend(["-cm", METRICS, "-cm_dir", str(build / "compile.vdb")])
            if name=="stories_rtl":
                command.extend([f"+define+STORIES_ROWS={args.stories_rows}",
                                f"+define+STORIES_BITS={args.head_bits}"])
                models={}
                if args.stories_sg13:
                    views=args.stories_sg13.resolve(strict=True)
                    command.extend(["+define+TAALAS_STORIES_SG13","+define+FUNCTIONAL","+incdir+"+str(views)])
                    for suffix in ("core_behavioral","core_behavioral_bm_bist",
                                   "8192x32_c4","4096x16_c3_bm_bist"):
                        path=views/("RM_IHPSG13_1P_"+suffix+".v")
                        models[path.name]=hashlib.sha256(path.read_bytes()).hexdigest()
                        command.append(str(path))
                (build/"hardware.json").write_text(json.dumps(dict(rows=args.stories_rows,
                    head_bits=args.head_bits,macro_models=models),indent=2)+"\n")
            command.extend(kv_flags)
            command.extend(sources(suite / "sources.f"))
            command.extend(kv_sources)
            if invoke(command, build, "compile.log", 360):
                writer.writerow((name, "compile", "-", "FAIL", build / "compile.log"))
                print("Compile failed: " + str(build / "compile.log"), flush=True)
                passed = False
                continue
            prepare = suite / "prepare.args"
            if prepare.exists():
                script, *options = shlex.split(prepare.read_text())
                if name in partitions and args.partition_positions is not None:
                    options += ["--positions", str(args.partition_positions)]
                subprocess.run([sys.executable, "-B", str(REPO / script), str(build), *options], check=True)
            with (suite / "tests.tsv").open() as manifest:
                rows = [r for r in csv.reader(manifest, delimiter="\t") if r and not r[0].startswith("#")]
            if not rows:
                raise ValueError("empty manifest: " + name)
            limit = suite / "timeout.txt"
            timeout = int(limit.read_text()) if limit.exists() else 300
            kv_layers = KV_TOP_LAYERS[name] if kv_pipeline else 0
            entries = [(i, row, build, args.coverage, timeout, kv_layers, args.kv_sg13 is not None)
                       for i, row in enumerate(rows, 1)]
            with ThreadPoolExecutor(max_workers=args.jobs) as pool:
                for test, seed, verdict, log in pool.map(simulate, entries):
                    writer.writerow((name, test, seed, verdict, log))
                    table.flush()
                    print(name, test, seed, verdict, flush=True)
                    passed &= verdict != "FAIL"
            check = suite / "check.py"
            if check.exists():
                subprocess.run([sys.executable, "-B", str(check), str(build)], check=True)
                for replay in build.rglob("*.log"):
                    if replay.name == "compile.log":
                        continue
                    failure = SIM_FAILURE.search(replay.read_text(errors="replace"))
                    if failure:
                        print(f"Simulator failure in {replay}: {failure.group()}", flush=True)
                        passed = False
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())

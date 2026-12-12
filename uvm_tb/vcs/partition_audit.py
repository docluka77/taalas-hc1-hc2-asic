"""Read-only SG13 C2C audit. Exit 0 verified, 10 unfinished, 2 inconsistent."""
import argparse
import csv
import json
import os
from pathlib import Path
import re
import sys


def require(condition, message):
    if not condition:
        raise ValueError(message)


def progress(text, positions):
    rows = re.findall(r"^PARTITION_PROGRESS tokens=(\d+) positions_per_user=(\d+) cycles=(\d+)$",
                      text, re.M)
    cycles = 0
    for index, fields in enumerate(rows, 1):
        n, p, c = map(int, fields)
        require(n == index*4096 and n == p*64 and p <= positions and c > cycles,
                "inconsistent C2C checkpoint sequence")
        cycles = c
    return len(rows)*4096, cycles


def cursors(build, case, pid, depth):
    # Buffered reads can go past the current vector. They are diagnostics,
    # never evidence of retirement, and never part of the pass predicate.
    proc = Path(f"/proc/{pid}")
    require(proc.stat().st_uid == os.getuid() and (proc/"cwd").resolve(strict=True) == case,
            "PID owner or case mismatch")
    before = (proc/"stat").read_text().split()
    require(before[1] == "(simv)", "expected a VCS simulation PID")
    expected = {build/f"layer_{i:02d}.hex" for i in range(depth)}
    seen = {}
    for fd in (proc/"fd").iterdir():
        file = Path(os.readlink(fd))
        if file in expected:
            info = (proc/"fdinfo"/fd.name).read_text()
            pos = int(re.search(r"^pos:\s+(\d+)", info, re.M).group(1))
            size = file.stat().st_size
            require(0 <= pos <= size and size and file not in seen, "invalid layer cursor")
            seen[file] = round(100*pos/size, 3)
    after = (proc/"stat").read_text().split()
    require(before[21] == after[21] and (proc/"cwd").resolve(strict=True) == case,
            "PID changed while sampling")
    return dict(pid=pid, start_ticks=int(after[21]), process_state=after[2],
                cpu_seconds=(int(after[13])+int(after[14]))/os.sysconf("SC_CLK_TCK"),
                open_layers=len(seen), vector_read_percent_by_file={k.name:seen[k] for k in sorted(seen)})


def audit(build, positions=1024, pid=None, exit_file=None):
    build = build.resolve(strict=True)
    match = re.fullmatch(r"partition(8|32)_users64", build.name)
    require(match and 1 <= positions <= 1024, "invalid partition or requested length")
    depth = int(match.group(1))
    with (build/"link.hex").open() as f:
        require(int(f.readline()) == positions, "requested workload length differs from link.hex")
    mode = json.loads((build.parent/"kv_mode.json").read_text())
    require(mode["pipeline"] is True and mode["sg13g2"] is True and mode["models"],
            "missing pipelined SG13 model evidence")
    names = {"RM_IHPSG13_1P_"+suffix+".v" for suffix in
             ("core_behavioral","core_behavioral_bm_bist","8192x32_c4","4096x16_c3_bm_bist")}
    require(isinstance(mode["models"],dict) and len(mode["models"])==4 and
            {Path(k).name for k in mode["models"]}==names and
            all(re.fullmatch("[0-9a-f]{64}",v) for v in mode["models"].values()),
            "invalid SG13 model manifest")
    logs = list(build.glob("*/sim.log"))
    require(len(logs) == 1, "ambiguous simulation log")
    log = logs[0]
    text = log.read_text(errors="replace")
    require(text.count("KV_MODE pipeline=1 sg13=1") == 1, "wrong simulated KV configuration")
    require(not re.search(r"^UVM_(ERROR|FATAL)\s+(?!\s*:).*\[|^Fatal:|^Error-", text, re.M),
            "simulation error")
    for key in ("ERROR", "FATAL"):
        counts = re.findall(r"^UVM_"+key+r"\s*:\s*(\d+)",text,re.M)
        require(counts in ([], ["0"]), "bad or duplicate UVM "+key+" summary")
    tokens, cycles = progress(text, positions)
    goal = positions*64
    result = dict(state="INCOMPLETE", depth=depth, users=64, requested_positions=positions,
                  target=goal, checkpoint_tokens=tokens, checkpoint_positions=tokens//64,
                  checkpoint_cycles=cycles)
    table = build.parent/"results.tsv"
    with table.open() as f:
        rows = [r for r in csv.DictReader(f, delimiter="\t") if r["suite"] == build.name]
    if rows:
        require(len(rows)==1 and rows[0]["verdict"]=="PASS" and
                Path(rows[0]["log"]).resolve()==log, "invalid verdict or foreign run")
    receipt = build/f"partition{depth}_receipt.json"
    finished = exit_file is not None and exit_file.is_file()
    if finished:
        require(exit_file.read_text().strip()=="0", "runner exited with failure")
    if not receipt.is_file() or not rows:
        require(not finished, "runner exited without a complete receipt")
        if pid is not None:
            result["reader"] = cursors(build, log.parent, pid, depth)
        return result
    require(len(re.findall(r"^UVM_INFO .*\[NEW_UVM_PASS\]",text,re.M))==1 and all(
        re.findall(r"^UVM_"+key+r"\s*:\s*(\d+)",text,re.M)==["0"] for key in ("ERROR","FATAL")),
        "missing UVM pass evidence")
    require(tokens==goal//4096*4096, "missing final progress checkpoint")
    fields = re.findall(r"^PARTITION_PASS users=(\d+) positions=(\d+) layers=(\d+) tokens=(\d+) "
                        r"peak=(\d+) stalls=(\d+) cycles=(\d+)$",text,re.M)
    require(len(fields)==1, "missing or duplicate final report")
    users,length,layers,n,peak,stalls,elapsed = map(int, fields[0])
    require((users,length,layers,n)==(64,positions,depth,goal) and 0<peak<=goal and
            0<stalls<elapsed and elapsed>=max(cycles,goal), "invalid final counts")
    pairs = 32*positions*(positions+1)
    last = 63*1024+positions-1
    layer_rows = re.findall(r"^PARTITION_LAYER layer=(\d+) tokens=(\d+) kv_pairs=(\d+) max_row=(\d+)$",text,re.M)
    require(sorted(tuple(map(int,row)) for row in layer_rows) ==
            [(i,goal,pairs,last) for i in range(depth)], "incorrect per-layer token or KV coverage")
    beats = re.findall(r"^KV_CADENCE layer=(\d+) reads=(\d+) beats=(\d+)$",text,re.M)
    require(sorted(tuple(map(int,row)) for row in beats) ==
            [(i,pairs,pairs) for i in range(depth)], "missing or duplicate per-layer SRAM reads or beats")
    expected = dict(users=64, positions_per_user=positions, layer_count=depth, retired_tokens=goal,
                    kv_pairs_per_layer=pairs, kv_pairs_total=depth*pairs, max_physical_row_per_layer=last,
                    peak_in_flight=peak, c2c_stall_cycles=stalls, elapsed_cycles=elapsed)
    latency = re.findall(r"^RETIRE_LATENCY tokens=(\d+) total=(\d+) max=(\d+)$",text,re.M)
    require(len(latency)==1 or (not latency and depth==8), "missing or duplicate retirement timing")
    expected["latency_measured"] = bool(latency)
    if latency:
        count, total, worst = map(int,latency[0])
        require(count==goal and depth<=worst<=min(elapsed,(2*depth+4)*1624) and
                worst+(count-1)*depth<=total<=count*worst, "impossible latency")
        expected.update(latency_total_cycles=total,latency_max_cycles=worst)
    require(json.loads(receipt.read_text())==expected,"receipt disagrees with simulator")
    result.update(expected)
    if exit_file is None or finished:
        result["state"] = "VERIFIED"
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build",type=Path)
    parser.add_argument("--positions",type=int,default=1024)
    parser.add_argument("--pid",type=int)
    parser.add_argument("--exit-file",type=Path)
    args = parser.parse_args()
    try:
        sample = audit(args.build,args.positions,args.pid,args.exit_file)
    except (OSError,ValueError,KeyError,TypeError) as exc:
        print(json.dumps(dict(state="INVALID",reason=str(exc))))
        return 2
    print(json.dumps(sample,sort_keys=True))
    return 0 if sample["state"]=="VERIFIED" else 10


if __name__=="__main__":
    sys.exit(main())

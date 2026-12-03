"""Summarize setup slack at mapped Flash endpoints under compare.py constraints."""
import argparse
from collections import defaultdict
import json
from pathlib import Path
import re
import subprocess


def register_names(netlist):
    names = {}
    with netlist.open() as stream:
        for line in stream:
            if not line.startswith("  DFF"):
                continue
            cell = line.split()[1]
            for pin in stream:
                if pin.strip() == ");":
                    break
                if pin.startswith("    .Q("):
                    names[cell] = pin.split("(", 1)[1].split(")", 1)[0].strip()
    return names


def summarize(work):
    names = register_names(work / "mapped.v")
    slack = defaultdict(list)
    seen = set()
    report = (work / "endpoints.log").read_text()
    if re.search(r"^(Error:|Warning:)", report, re.M):
        raise ValueError(f"Inspect {work / 'endpoints.log'}")
    for line in report.splitlines():
        if not line.endswith(("(MET)", "(VIOLATED)")):
            continue
        fields = line.split()
        pin = fields[0]
        if pin in seen:
            raise ValueError(f"Duplicate endpoint {pin}")
        seen.add(pin)
        name = names.get(pin.split("/")[0], "")
        if any(signal in name for signal in ("gen_normalize", "attn_out_q", "norm_valid_q", "out_valid_q")):
            group = "normalization"
        else:
            group = "other"
        slack[group].append(float(fields[-2]))
    if not slack["normalization"] or not slack["other"] or len(seen) >= 50000:
        raise ValueError(f"Incomplete endpoint classification in {work}")
    return {
        group: dict(endpoints=len(values), violations=sum(x < 0 for x in values),
                    worst_ns=min(values), total_negative_ns=round(sum(x for x in values if x < 0), 5))
        for group, values in slack.items()
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("comparison", type=Path)
    parser.add_argument("--sta", default="sta")
    args = parser.parse_args()
    results = {}
    for name in ("before_flash", "after_flash"):
        work = args.comparison / name
        constraints = (work / "sta.tcl").read_text().split("report_checks", 1)[0]
        (work / "endpoints.tcl").write_text(
            constraints + "report_checks -path_delay max -group_count 50000 -endpoint_count 1 "
            "-sort_by_slack -format end -digits 6 -no_line_splits\nexit\n"
        )
        with (work / "endpoints.log").open("w") as log:
            subprocess.run([args.sta, "-no_init", "-exit", "endpoints.tcl"], cwd=work,
                           stdout=log, stderr=subprocess.STDOUT, check=True)
        results[name] = summarize(work)
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Validate independent macro-only OpenROAD probes. No full-design STA metrics."""
import json
import re
import sys
from collections import Counter
from pathlib import Path


def require(ok, message):
    if not ok:
        raise ValueError(message)


def analyze(corner, path):
    text = Path(path).read_text()
    require("STORIES_MACRO_GEOMETRY_PASS" in text and
            "SRAM_CHECK full=0 macros=53 signals=9174 pg=106 off_track=0 off_track_macros=0" in text,
            f"Missing geometry evidence in {path}")
    require(not re.search(r"(?m)^(?:Error:|\[ERROR)", text), f"Error in {path}")
    require(re.findall(r"STORIES_VIEWS corner=(\w+) rvt=5 nominal_sram=4", text) == [corner],
            f"Missing or merged views in {path}")
    require(" time 1ps" in text and " capacitance 1fF" in text, "SDC unit mismatch")
    warnings = Counter(re.findall(r"(?m)^\[WARNING ([^]]+)\]", text))
    require(not set(warnings).difference({"STA-1212"}), f"Review all new warnings: {warnings}")
    result = {"warnings": dict(warnings)}
    for kind in ("max", "min"):
        section = text.split(f"PROBE_PATH corner={corner} type={kind}\n")
        require(len(section) == 2, f"Missing or duplicate {kind} report")
        report = section[1].split("data arrival time", 1)
        require(len(report) == 2 and f"Path Type: {kind}" in report[0], "Bad path type")
        gates = re.findall(r"\bg([1-7])/(?:Y|SN) \(", report[0])
        require(gates == list("1234567"), "Incomplete diagnostic path")
        result[kind + "_arrival_ps"] = float(report[0].split()[-1])
    require(result["max_arrival_ps"] >= result["min_arrival_ps"] > 0, "Bad arrivals")
    return result


def main():
    if len(sys.argv) != 5:
        sys.exit("usage: check_stories_views.py ss.log tt.log ff.log negative.log")
    corners = {c: analyze(c, f) for c, f in zip(("ss", "tt", "ff"), sys.argv[1:4])}
    negative = Path(sys.argv[4]).read_text()
    require("STORIES_MACRO_GEOMETRY_PASS" not in negative and
            "SRAM_CHECK full=0 macros=53 signals=9174 pg=106 off_track=4452 off_track_macros=26" in negative and
            "SRAM geometry or PG check failed" in negative, "Original plan was not rejected as expected")
    print(json.dumps(dict(scope="macro geometry and seven-cell diagnostic path",
                          supply_bindings=106, corners=corners, legacy_plan_rejected=True), indent=2))


if __name__ == "__main__":
    main()

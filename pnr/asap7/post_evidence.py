"""Evidence readers shared by the post-route driver and its replay tests."""
from collections import Counter
import csv
import json
import re
from run_stages import TOP, digest, require


def match(pattern, text):
    found = re.findall(pattern, text, re.M)
    require(len(found) == 1, "Expected one " + pattern)
    return found[0]


def audit_openroad(work, mode, step, corner):
    log = (work / "openroad.log").read_text()
    tag = f"mode={mode} step={step} top={TOP[mode]} corner={corner}"
    for mark in ("POST_BEGIN ", "POST_END "):
        require(log.splitlines().count(mark + tag) == 1, "Missing " + mark + tag)
    require(not re.search(r"(?m)^(?:Error:|Fatal:|\[ERROR|\[FATAL)", log), "OpenROAD error")
    require(match(r"^STORIES_VIEWS corner=(\w+) rvt=5 nominal_sram=4$", log) == corner, "Views")
    if step == "rcx":
        counts = match(r"Extract (\d+) nets, (\d+) rsegs, (\d+) caps, (\d+) ccs", log)
        spef = work / "routed.spef"
        with spef.open() as f:
            require(TOP[mode] in f.read(2048), "SPEF top")
            f.seek(0)
            nets = sum(line.startswith("*D_NET ") for line in f)
        require(nets == int(counts[0]) and min(map(int, counts)) > 0, "Empty or partial SPEF")
        return dict(nets=nets, rsegs=int(counts[1]), caps=int(counts[2]), coupling=int(counts[3]),
                    spef_sha256=digest(spef), rc_estimate_only=False, model="nominal")
    if step == "power":
        return audit_power(work, log)
    slacks = list(map(float, re.findall(r"(?m)^worst slack\s+(-?[\d.]+)$", log)))
    require(len(slacks) == 2, "Missing setup or hold")
    ann = (work / "annotation.rpt").read_text()
    missing = int(match(r"^Found (\d+) unannotated drivers\.", ann))
    partial = int(match(r"^Found (\d+) partially unannotated drivers\.", ann))
    data = dict(setup_ps=slacks[0], hold_ps=slacks[1], setup_tns_ps=float(match(r"^tns\s+(-?[\d.]+)$", log)),
                unannotated=missing, partially_unannotated=partial, timing_met=min(slacks) >= 0,
                sdf_sha256=digest(work / "routed.sdf"))
    with (work / "routed.sdf").open() as f:
        head = f.read(1024)
        require(f'(DESIGN "{TOP[mode]}")' in head and "(TIMESCALE 1ps)" in head, "Wrong SDF")
    for kind in (["max", "min", "ram_hold"] if mode == "stories" else ["max", "min"]):
        rpt = (work / (kind + ".rpt")).read_text()
        values = re.findall(r"(?m)^\s*(-?[\d.]+)\s+slack \((?:MET|VIOLATED)\)", rpt)
        require(values and "Startpoint:" in rpt and "Endpoint:" in rpt, "No paths " + kind)
        if kind == "ram_hold":
            require("STORIES_RAM_INPUTS data=4236 address=543 controls=106 excluded_clocks=53" in log, "RAM pin set")
            data["worst_ram_hold_ps"] = min(map(float, values))
    return data


def audit_power(work, log):
    ports, drivers, nets, clocks, missing = map(int, match(
        r"^POST_ACTIVITY inputs=(\d+) drivers=(\d+) driven_nets=(\d+) clocks=(\d+) missing=(\d+)$", log))
    require(not missing and clocks == 1 and drivers >= nets > 0 and ports and
            not (work / "missing.tsv").stat().st_size and "STA-0303" not in log, "VCD coverage")
    total = match(r"^Total\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+100\.0%", log)
    require("Power (Watts)" in log and float(total[-1]) > 0, "Power units")
    data = dict(data_ports=ports, sdc_clocks=clocks, drivers=drivers, driven_nets=nets, missing=0,
                internal_W=float(total[0]), switching_W=float(total[1]), leakage_W=float(total[2]),
                total_W=float(total[3]), em_limits_checked=False, supply_grid="12um pitch, 3um bumps, interval 2")
    for rail in ("VDD", "VSS"):
        require(f"All shapes on net {rail} are connected." in log, "Disconnected " + rail)
        section = log.split("POST_GRID " + rail + "\n")[1].split("POST_GRID ")[0]
        with (work / f"grid.{rail}.currents.csv").open() as f:
            points = ((abs(float(row["Current"])), row["Node0 Layer"], row["Node1 Layer"])
                      for row in csv.DictReader(f))
            peak = max(points)
        require(peak[0] > 0 and (work / f"grid.{rail}.voltages.csv").stat().st_size > 64, "No grid data")
        data[rail] = dict(drop_V=float(match(r"Worstcase IR drop:\s+(\S+) V", section)),
                          drop_percent=float(match(r"Percentage drop\s+:\s+(\S+) %", section)),
                          max_segment_A=peak[0], peak_layers=peak[1:],
                          resistors=int(match(r"Number of resistors:\s+(\d+)", section)))
    return data


def audit_gls(work, mode, rc, diagnostic=False):
    filename = "diagnostic.log" if diagnostic else "run.log"
    ann = (work / "sdfAnnotateInfo").read_text().split("# Static entries in elaborated design:")[0]
    entries = {k: int(match(r"^#\s+" + re.escape(k) + r"\s+=\s+(\d+)", ann))
               for k in ("IOPATH", "INTERCONNECT", "TIMINGCHECK(ALL)", "IOPATH Delays",
                         "Timing Checks", "Annotated instances", "Total instances")}
    require(min(entries.values()) > 0, "Empty SDF annotation")
    warnings = Counter()
    with (work / "compile.log").open(errors="replace") as f:
        for line in f:
            m = re.match(r"Warning-\[([^\]]+)\]", line)
            if m:
                warnings[m[1]] += 1
    expected = ("MBIST_POST_PASS banks=4 depth=16 reads=972 writes=984 masks=12 injected=1" if mode == "mbist"
                else "ASAP7_LOGITS_PASS words=58905 tokens=8 logits=4096 blocked_cycles=8704")
    active = annotated = False
    total = running = passes = errors = 0
    with (work / filename).open(errors="replace") as f:
        for line in f:
            annotated |= "Doing SDF annotation" in line and "Done" in line
            active |= line.strip() == "POST_ACTIVE_BEGIN"
            passes += line.strip() == expected
            errors += bool(re.search(r"^(?:Fatal|Error)(?:-|:)", line))
            if "timing violation" in line.lower():
                total += 1
                running += int(active)
    success = bool(rc == 0 and annotated and active and passes == 1 and not errors)
    return dict(period_ps=2000 if diagnostic else (600 if mode == "mbist" else 2500), process_exit=rc,
                annotation=entries, compile_warnings=dict(warnings), scoreboard_pass=success, errors=errors,
                runtime_violations=total, active_violations=running, runtime_clean=success and not total,
                log_sha256=digest(work / filename))


def audit_fm(work, mode, mbist_points=208):
    text = (work / "fm.log").read_text(errors="replace")
    count = int(match(r"^\s*(\d+) Passing compare points", text))
    require(re.search(r"(?m)^Verification SUCCEEDED\s*$", text) and
            f"POST_FM_RESULT {TOP[mode]} 1" in text and "No unmatched points." in text and
            not re.search(r"(?im)^(?:error:|fatal:|set_user_match\b|set_dont_verify_points\b)", text),
            "Incomplete or failed equivalence")
    if mode == "mbist":
        require(count == mbist_points and not re.search(r"Instances\s*:\s*[1-9]", text), "Unexpected MBIST abstraction")
    else:
        # Four SRAM types. Each memory has one clock and all 4885 data/control inputs
        # are compared. No cutpoints or design-level black boxes are acceptable.
        row = match(r"^Passing \(equivalent\)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)", text)
        bb, loops, bbnet, cuts, ports, dffs, latches, passed = map(int, row)
        require((bb, loops, bbnet, cuts, ports, latches) == (4938, 0, 0, 0, 68, 0) and
                dffs > 0 and passed == count == bb + ports + dffs, "Unexpected compare partition")
        require(set(re.findall(r"(?m)^\s*(\d+) Matched primary inputs, black-box outputs", text)) == {"4221"},
                "Unexpected primary or macro output coverage")
        boxes = text.split("Report         : black_boxes")[-1]
        require("DESIGN LIBRARY" in boxes, "Missing black-box report")
        expected = {"fakeram_2048x128": 17, "fakeram_512x128": 8, "fakeram7_2048x39": 20, "fakeram7_256x32": 8}
        for side in ("r", "i"):
            section = boxes.split("DESIGN LIBRARY - " + side + ":/WORK")[-1].split("DESIGN LIBRARY - ")[0]
            require("DESIGN LIBRARY - " + side + ":/WORK" in boxes, "Missing black-box side")
            entries = re.findall(r"(?m)^[^\n]*?\s+(\w+)\s*\n\s*Instances\s*:\s*(\d+)", section)
            require({name: int(n) for name, n in entries if int(n)} == expected,
                    "Review all non-empty black boxes")
    return dict(passing=count, unmatched=0, user_matches=0, waivers=0, log_sha256=digest(work / "fm.log"))

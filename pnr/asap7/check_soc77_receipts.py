#!/usr/bin/env python3
"""Verify the 27 December 2026 SoC receipt chain without a PDK or build directory."""
import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FLOW = ROOT / "pnr/asap7"
TOP = "taalas_stories260k_soc_top"


def require(value, message):
    if not value:
        raise ValueError(message)


def check(sources=False):
    def receipt(name):
        path = ROOT / "results" / f"taalas_soc77_{name}_20261227.json"
        return json.loads(path.read_text())

    front, pre, mapped, fp, placement = map(receipt, ("front", "preabc", "mapped", "floorplan", "gpl"))
    pilot = front["pilot"]
    require(pilot["top"] == "taalas_sram_mbist_ctrl", "pilot identity")
    require(front["variant"]["top"] == TOP and front["variant"]["HEAD_BITS"] == 10, "variant")
    sim = front["simulation"]
    hil = sim["hil"]
    require(hil["hil_vcs_pass"] and hil["csr_consistency"]["checked_registers"] == 35 and
            hil["csr_consistency"]["mismatches"] == 0 and len(sim["inference_tokens"]) == 8 and
            sim["vcs_t1_t8_errors"] == 0, "RTL or host evidence")
    require(sim["sweeps"] == [dict(inject=i, reads=81924, writes=81928, partial=4)
                              for i in (0, 1)], "MBIST sweep")
    require(front["diagnosis"]["sat"]["checks"]["fixed"] == [["SUCCESS"] * 3] * 4, "index checks")
    require(pre["stage"] == "preabc" and not pre["netlist_verified"] and
            mapped["stage"] == "mapped" and mapped["netlist_verified"], "map boundaries")
    counts = front["elaboration"]["types"]
    require(sum(counts.values()) == 77 and counts["fakeram7_2048x39"] == 36 and
            counts == sim["hierarchy"]["masters_by_rtl_path"], "RTL hierarchy")
    for art in (pre, mapped):
        require(art["top"] == TOP and art["icg"] == 1 and art["inventory"] == {
            "instances": 77, "masters": counts, "mbist_per_bank": [4] * 4,
            "missing": 0, "extra": 0, "ambiguous": 0}, "inventory mismatch")
        require(art["source_sha256"] == front["source_sha256"], "synthesis inputs changed")
        for key in ("dff_sha256", "abc_sha256"):
            require(art[key] == front["inputs"][key], key)
        require(art["plan_sha256"] == front["source_sha256"]["pnr/asap7/soc_macros.tsv"], "plan")
    m = mapped["mapping"]
    types = m["types"]
    require(all(types[k] == n for k, n in counts.items()) and types["ICGx2_ASAP7_75t_R"] == 1,
            "mapped masters")
    require(sum(types.values()) == m["cells"] == fp["gpl_entry"]["stats"]["NumPlaceInstances"] + 77,
            "cell accounting")
    require(sum(n for k, n in types.items() if k.startswith("DFF")) == m["ff_count"], "flop total")
    floor, gpl = fp["floorplan"], placement["gpl"]
    require(floor["input_sha256"] == {"mapped.v": m["netlist_sha256"]}, "map to floorplan")
    require(floor["output_sha256"] == gpl["input_sha256"] and
            set(gpl["input_sha256"]) == {"floorplan_pdn.odb"} and
            set(gpl["output_sha256"]) == {"gpl.odb"}, "floorplan to GPL")
    require(fp["off_track"] == 0 and fp["macros"] == placement["locked_macros"] == 77 and
            fp["supply"] == placement["pg_pins"] == 154, "physical macro checks")
    require(placement["macro_lock_checks"] == 2 and 0 <= placement["final_placement_overflow"] < 0.1,
            "placement termination")
    for step, record in (("floorplan", floor), ("gpl", gpl)):
        require(record["top"] == TOP and record["stage"] == step and record["completed"]
                and not record["signoff"], "invalid physical scope")
    require(gpl["physical_inputs"] == floor["physical_inputs"], "physical inputs changed")
    entry = receipt("cts_entry")
    repair = entry["setup_repair"]
    require(entry["top"] == TOP and entry["input_sha256"] == gpl["output_sha256"] and
            entry["driver_sha256"] == gpl["driver_sha256"], "CTS handoff")
    require(repair["violating_endpoints_at_entry"] == repair["selected_for_repair"] == 9704 and
            repair["remaining_after_repair"] is None and not entry["stage_completion_claimed"]
            and not entry["signoff"], "CTS entry scope")
    require(len(entry["clock_tree_reports"]) == 6 and
            entry["functional_clocks"] == ["HOST", "CORE", "TCK"], "clock tree scope")
    stop = receipt("cts_stop")
    require(stop["gpl_input_sha256"] == gpl["output_sha256"] and
            stop["log_prefix_sha256"] == entry["log_prefix_sha256"] and
            stop["job"]["start"] == entry["job"]["start"], "CTS attempt identity")
    require(stop["job"]["stop"] == "pressure" and stop["job"]["rc"] != 0 and
            stop["last_sample"]["avail_gib"] < stop["host_memory_floor_gib"] and
            not stop["job"]["remaining_pids"] and not stop["cts_checkpoint_written"] and
            stop["remaining_setup_violations"] is None, "interrupted CTS scope")
    if sources:
        expected = dict(front["source_sha256"])
        expected["uvm_tb/vcs/commercial_soc/tb_commercial_soc.sv"] = front["inputs"]["tb_sha256"]
        expected.update({"pnr/asap7/" + k: v for k, v in floor["physical_inputs"].items()})
        for name, value in expected.items():
            path = ROOT / name
            require(path == path.resolve() and ROOT in path.parents, "unsafe receipt path")
            require(sha256(path.read_bytes()).hexdigest() == value, "source drift: " + name)
        plan = [line.split("\t")[:2] for line in (FLOW / "soc_macros.tsv").read_text().splitlines()]
        require(len(dict(plan)) == len(plan) == 77 and Counter(dict(plan).values()) == counts,
                "macro plan")
    print("SOC77_RECEIPTS_PASS rtl preabc mapped floorplan gpl cts_entry", "sources=" + str(sources))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sources", action="store_true", help="also require the exact experimental sources")
    check(parser.parse_args().sources)

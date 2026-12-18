"""Run real 4-SRAM-Macro IHP SG13G2 Clock-Tree & Cross-Macro Datapath PnR/STA/IR/EM experiment."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys

HERE = Path(__file__).resolve().parent


def run_cmd(cmd, cwd: Path, log: Path, timeout: int = 1800):
    with log.open("w") as f:
        proc = subprocess.run(cmd, cwd=cwd, stdout=f, stderr=subprocess.STDOUT, timeout=timeout)
    if proc.returncode != 0:
        tail = "\n".join(log.read_text(errors="replace").splitlines()[-30:])
        raise RuntimeError(f"Command failed (rc={proc.returncode}): {' '.join(map(str, cmd))}\n{tail}")


def synth_with_sram_bb(top: str, sv: Path, sram_bb: Path, out: Path, yosys: Path, views: Path, cpu: str):
    d = out / top
    d.mkdir(parents=True, exist_ok=True)
    tt_lib = views / "sg13g2_stdcell_typ_1p20V_25C.lib"
    ys = f"""
read_verilog -sv {sram_bb}
read_verilog -sv {sv}
hierarchy -check -top {top}
proc; opt; fsm; opt; memory; opt
techmap; opt
dfflibmap -liberty {tt_lib}
abc -liberty {tt_lib} -D 18000
hilomap -hicell sg13g2_tiehi L_HI -locell sg13g2_tielo L_LO
setundef -zero
opt_clean -purge
stat -liberty {tt_lib}
write_verilog -noattr -noexpr -nohex {d}/mapped.v
"""
    (d / "synth.ys").write_text(ys)
    run_cmd(["taskset", "-c", cpu, str(yosys), "-s", str(d / "synth.ys")], d, d / "synth.log", timeout=600)
    return d / "mapped.v"


def run_openroad_cfg(cfg_name: str, top: str, mapped_v: Path, out: Path, pd_dir: Path, p_ro: Path,
                     views: Path, corners: Path, cpu: str, shift320: bool, pad: bool,
                     cts_opt: bool, m2_adj: float, m3_adj: float, period_ns: float = 20.0):
    d = out / cfg_name
    d.mkdir(parents=True, exist_ok=True)
    sram = "RM_IHPSG13_1P_4096x16_c3_bm_bist"

    # Exact T6 Stories260K macro corridor geometry: 2x2 facing SRAM macros (416.64 x 618.30 um each)
    # Die 1160 x 1780 um (2.0648 mm^2), core 30..1130 x 30..1750
    dx_r180 = 0.32 if shift320 else 0.0
    dx_r0   = -0.32 if shift320 else 0.0

    sdc = f"""create_clock -name core -period {period_ns} [get_ports clk]
set in_ports {{}}
foreach p [all_inputs] {{ if {{[get_full_name $p] ne "clk"}} {{ lappend in_ports $p }} }}
set_input_delay -clock core -max 2.0 $in_ports
set_input_delay -clock core -min 0.5 $in_ports
set_input_transition 0.1 $in_ports
set_output_delay -clock core -max 2.0 [all_outputs]
set_output_delay -clock core -min 0.0 [all_outputs]
set_load 0.005 [all_outputs]
set_false_path -from [get_ports rst_n]
"""
    (d / "design.sdc").write_text(sdc)

    pad_cmd = "set_placement_padding -global -left 2 -right 2\n" if pad else ""
    gpl_opts = "-density 0.65 -pad_left 2 -pad_right 2 -routability_driven" if pad else "-density 0.65"
    cts_cmd = (
        'clock_tree_synthesis -buf_list "sg13g2_buf_4 sg13g2_buf_8 sg13g2_buf_16" '
        '-root_buf sg13g2_buf_16 -sink_clustering_enable -obstruction_aware'
        if cts_opt else
        'clock_tree_synthesis -buf_list "sg13g2_buf_4 sg13g2_buf_8" -root_buf sg13g2_buf_8'
    )
    grt_adj = ""
    if m2_adj > 0:
        grt_adj += f"set_global_routing_layer_adjustment Metal2 {m2_adj}\n"
    if m3_adj > 0:
        grt_adj += f"set_global_routing_layer_adjustment Metal3 {m3_adj}\n"

    hold_pass2 = """
estimate_parasitics -global_routing
repair_timing -hold -hold_margin 0.10 -max_buffer_percent 25 -max_passes 6 -verbose
detailed_placement
global_connect
global_route -congestion_iterations 30 -verbose
""" if cts_opt else ""

    tcl = f"""set_thread_count 1
define_corners tt ss ff
read_lef "{views}/sg13g2_tech.lef"
read_lef "{views}/sg13g2_stdcell.lef"
read_lef "{views}/{sram}.lef"
read_liberty -corner tt "{views}/sg13g2_stdcell_typ_1p20V_25C.lib"
read_liberty -corner ss "{corners}/sg13g2_stdcell_slow_1p08V_125C.lib"
read_liberty -corner ff "{corners}/sg13g2_stdcell_fast_1p32V_m40C.lib"
read_liberty -corner tt "{views}/{sram}_typ_1p20V_25C.lib"
read_liberty -corner ss "{corners}/{sram}_slow_1p08V_125C.lib"
read_liberty -corner ff "{corners}/{sram}_fast_1p32V_m55C.lib"

read_verilog "{mapped_v}"
link_design {top}
read_sdc "{d}/design.sdc"
source "{views}/setRC.tcl"

initialize_floorplan -die_area "0 0 1160 1780" -core_area "30 30 1130 1750" -site CoreSite
source "{views}/make_tracks.tcl"

set block [ord::get_db_block]
set y0 [expr {{double([[$block getCoreArea] yMin])/[$block getDbUnitsPerMicron] + 6.85}}]
set y_bot [expr {{$y0 + 25.2 * round((110.0 - $y0) / 25.2)}}]
set y_top [expr {{$y0 + 25.2 * round((1070.0 - $y0) / 25.2)}}]
puts "MACRO_Y y_bot=$y_bot y_top=$y_top"

place_macro -macro_name u_wbank0 -location [list [expr {{100.0 + ({dx_r180})}}] $y_bot] -orientation R180
place_macro -macro_name u_wbank1 -location [list [expr {{640.0 + ({dx_r180})}}] $y_bot] -orientation R180
place_macro -macro_name u_sbank  -location [list [expr {{100.0 + ({dx_r0})}}]   $y_top] -orientation R0
place_macro -macro_name u_kvbank -location [list [expr {{640.0 + ({dx_r0})}}]   $y_top] -orientation R0

place_pins -hor_layers Metal3 -ver_layers Metal2

# Authentic T6 Stories260K PDN with SRAM over-macro TopMetal2 connection
add_global_connection -net VDD -pin_pattern {{^(VDD!?|VDDARRAY!)$}} -power
add_global_connection -net VSS -pin_pattern {{^VSS!?$}} -ground
global_connect
set_voltage_domain -name CORE -power VDD -ground VSS
define_pdn_grid -name core -voltage_domains CORE -pins {{TopMetal1 TopMetal2}}
add_pdn_ring -grid core -layers {{TopMetal1 TopMetal2}} -widths 5 -spacings 2 -core_offsets 4.5
add_pdn_stripe -grid core -layer Metal1 -width 0.44 -pitch 7.56 -followpins -extend_to_core_ring
add_pdn_stripe -grid core -layer TopMetal1 -width 2.2 -pitch 75.6 -offset 13.6 -extend_to_core_ring
add_pdn_stripe -grid core -layer TopMetal2 -width 2.2 -pitch 25.2 -offset 13.6 -extend_to_core_ring
add_pdn_connect -grid core -layers {{Metal1 TopMetal1}}
add_pdn_connect -grid core -layers {{TopMetal1 TopMetal2}}
define_pdn_grid -name ram -macro -grid_over_boundary -cells {{{sram}}} -halo {{2 2}}
add_pdn_connect -grid ram -layers {{Metal4 TopMetal2}}
cut_rows -halo_width_x 5 -halo_width_y 5
pdngen -failed_via_report "{d}/failed_vias.rpt"
if {{[file exists "{d}/failed_vias.rpt"] && [file size "{d}/failed_vias.rpt"]}} {{ error "PDN failed vias!" }}

{pad_cmd}global_placement {gpl_opts}
detailed_placement
check_placement -verbose
global_connect

estimate_parasitics -placement
{cts_cmd}
report_cts
set_propagated_clock [all_clocks]
detailed_placement
estimate_parasitics -placement
repair_timing -hold -hold_margin 0.15 -max_buffer_percent 25 -max_passes 6 -verbose
detailed_placement
global_connect

foreach zname {{zero_ one_}} {{
    set znet [$block findNet $zname]
    if {{$znet ne "NULL" && ![llength [$znet getITerms]] && ![llength [$znet getBTerms]] && ![llength [$znet getSWires]] && [$znet getWire] eq "NULL"}} {{
        odb::dbNet_destroy $znet
    }}
}}
set_routing_layers -signal Metal2-TopMetal2 -clock Metal3-TopMetal2
{grt_adj}global_route -congestion_iterations 30 -verbose
{hold_pass2}
detailed_route -output_drc "{d}/drc.rpt" -droute_end_iter 30 -verbose 1
write_db "{d}/routed.odb"
if {{![design_is_routed -verbose]}} {{ error "Unrouted nets!" }}

define_process_corner -ext_model_index 0 rc_nominal
extract_parasitics -ext_model_file "{views}/IHP_rcx_patterns.rules"
write_spef "{d}/routed.spef"
foreach corner {{tt ss ff}} {{ read_spef -corner $corner "{d}/routed.spef" }}
report_parasitic_annotation -report_unannotated

puts "SRAM_CLK_AUDIT_BEGIN"
report_checks -corner ss -path_delay max -digits 4 > /dev/null
foreach p [get_pins -hierarchical *A_CLK] {{
    set v [$p vertices]
    set vx [lindex $v 0]
    foreach c {{ss tt ff}} {{
        set co [sta::find_corner $c]
        set sr [sta::format_time [$vx slew_corner rise $co max] 6]
        set sf [sta::format_time [$vx slew_corner fall $co max] 6]
        set ar "NA"
        catch {{ set ar [sta::format_time [$vx arrival_corner rise $co max] 6] }}
        puts "SRAM_PIN [get_full_name $p] $c slew_r=$sr slew_f=$sf arr_r=$ar"
    }}
}}
puts "SRAM_CLK_AUDIT_END"

puts "CLOCK_SKEW_BEGIN"
foreach corner {{ss tt ff}} {{
    puts "SKEW_CORNER $corner"
    report_clock_skew -corner $corner -setup
    report_clock_skew -corner $corner -hold
}}
puts "CLOCK_SKEW_END"

foreach corner {{tt ss ff}} {{
    puts "CORNER_BEGIN $corner"
    puts MAX_PATHS
    report_checks -corner $corner -path_delay max -digits 4
    puts MIN_PATHS
    report_checks -corner $corner -path_delay min -digits 4
    puts "CORNER_END $corner"
}}

puts "POWER_BEGIN"
report_power -corner tt
puts "POWER_END"

set_pdnsim_source_settings -bump_dx 140 -bump_dy 140 -bump_size 70 -bump_interval 3
foreach {{net volts}} {{VDD 1.20 VSS 0.0}} {{
    check_power_grid -net $net -error_file "{d}/grid.$net.check.errors"
    if {{[file exists "{d}/grid.$net.check.errors"] && [file size "{d}/grid.$net.check.errors"]}} {{ error "Disconnected $net!" }}
    set_pdnsim_net_voltage -net $net -voltage $volts -corner tt
    puts "PDNSIM_BEGIN $net"
    analyze_power_grid -net $net -corner tt -source_type BUMPS -enable_em \\
        -em_outfile "{d}/grid.$net.currents.csv" \\
        -voltage_file "{d}/grid.$net.voltages.csv" \\
        -error_file "{d}/grid.$net.ir.errors"
    puts "PDNSIM_END $net"
}}
puts "CROSS_MACRO_CFG_DONE {cfg_name}"
exit
"""
    (d / "run.tcl").write_text(tcl)
    cmd = [
        "docker", "run", "--rm", "--network", "none",
        f"--cpuset-cpus={cpu}", "--memory", "4g", "--memory-swap", "4g",
        "--user", f"{os.getuid()}:{os.getgid()}",
        "-e", "HOME=/tmp", "-e", "TMPDIR=/tmp",
        "-e", "OMP_NUM_THREADS=1", "-e", "OPENBLAS_NUM_THREADS=1",
        "-v", f"{p_ro}:{p_ro}:ro",
        "-v", f"{out}:{out}",
        "-v", f"{pd_dir}:/pd:ro",
        "-w", str(d),
        "ubuntu:22.04", "bash", "-c",
        f'source /pd/env.sh; export LD_LIBRARY_PATH="/pd/compat:$LD_LIBRARY_PATH"; openroad -no_init -threads 1 -exit {d}/run.tcl'
    ]
    run_cmd(cmd, d, d / "pnr.log", timeout=1800)
    txt = (d / "pnr.log").read_text(errors="replace")
    assert f"CROSS_MACRO_CFG_DONE {cfg_name}" in txt

    def parse_slack(seg):
        def grab(block):
            vals = [float(x) for x in re.findall(r"(-?\d+\.\d+)\s+slack\s+\((?:MET|VIOLATED)\)", block)]
            return min(vals) if vals else None
        a, b = seg.split("MIN_PATHS")
        return grab(a), grab(b)

    sta = {}
    for c in ("ss", "tt", "ff"):
        seg = txt.split(f"CORNER_BEGIN {c}\n")[1].split(f"CORNER_END {c}")[0]
        smax, smin = parse_slack(seg)
        sta[c] = {
            "setup_slack_ns": smax,
            "hold_slack_ns": smin,
            "fmax_mhz": round(1000.0 / (period_ns - smax), 2) if (smax is not None and period_ns - smax > 0) else None,
        }

    sram_ss_slews, sram_ss_arrs = [], []
    for m in re.finditer(r"SRAM_PIN\s+\S+\s+ss\s+slew_r=([0-9.]+)\s+slew_f=([0-9.]+)\s+arr_r=(\S+)", txt):
        sram_ss_slews.append(max(float(m.group(1)), float(m.group(2))))
        if m.group(3) != "NA":
            sram_ss_arrs.append(float(m.group(3)))
    skew_ss = None
    m_sk = re.search(r"SKEW_CORNER ss.*?([0-9.]+)\s+setup skew", txt, re.S)
    if m_sk:
        skew_ss = float(m_sk.group(1))
    elif len(sram_ss_arrs) >= 2:
        skew_ss = round(max(sram_ss_arrs) - min(sram_ss_arrs), 4)

    drc_bytes = (d / "drc.rpt").stat().st_size if (d / "drc.rpt").exists() else 0
    viols = [int(x) for x in re.findall(r"Number of violations\s*=\s*(\d+)", txt)]
    wl = re.findall(r"Total wire length = (\d+) um", txt)
    wl_m2 = re.findall(r"Total wire length on LAYER Metal2 = (\d+) um", txt)
    vias = re.findall(r"Total number of vias = (\d+)", txt)
    drt0418 = len(re.findall(r"\[WARNING DRT-0418\]", txt))
    cts_bufs = re.findall(r"Total number of Buffers:\s*(\d+)", txt)
    m_pwr = re.search(r"Total\s+([0-9.eE+-]+)\s+([0-9.eE+-]+)\s+([0-9.eE+-]+)\s+([0-9.eE+-]+)", txt.split("POWER_BEGIN")[1].split("POWER_END")[0])

    ir = {}
    for net in ("VDD", "VSS"):
        seg = txt.split(f"PDNSIM_BEGIN {net}")[1].split(f"PDNSIM_END {net}")[0]
        wdrop = re.search(r"Worstcase IR drop:\s*([0-9.eE+-]+)\s*V", seg)
        adrop = re.search(r"Average IR drop\s*:\s*([0-9.eE+-]+)\s*V", seg)
        pdrop = re.search(r"Percentage drop\s*:\s*([0-9.]+)\s*%", seg)
        mcur  = re.search(r"Maximum current\s*:\s*([0-9.eE+-]+)\s*A", seg)
        ir[net] = {
            "avg_ir_drop_mv": round(float(adrop.group(1)) * 1e3, 4) if adrop else None,
            "worst_ir_drop_mv": round(float(wdrop.group(1)) * 1e3, 4) if wdrop else None,
            "worst_ir_drop_pct": float(pdrop.group(1)) if pdrop else None,
            "max_current_ma": round(float(mcur.group(1)) * 1e3, 4) if mcur else None,
        }

    return {
        "config": cfg_name,
        "top": top,
        "shift320_nm": 320 if shift320 else 0,
        "cell_padding": 2 if pad else 0,
        "cts_optimized": cts_opt,
        "drt0418_offgrid_warnings": drt0418,
        "drt_iterations": len(viols),
        "drt_initial_violations": viols[0] if viols else 0,
        "drt_final_violations": viols[-1] if viols else 0,
        "drc_report_bytes": drc_bytes,
        "drc_clean": (drc_bytes == 0 and (not viols or viols[-1] == 0)),
        "wirelength_um": int(wl[-1]) if wl else None,
        "metal2_wirelength_um": int(wl_m2[-1]) if wl_m2 else None,
        "via_count": int(vias[-1]) if vias else None,
        "cts_buffers": int(cts_bufs[-1]) if cts_bufs else None,
        "sram4_ss_max_clk_slew_ns": round(max(sram_ss_slews), 4) if sram_ss_slews else None,
        "sram4_ss_clk_skew_ns": skew_ss,
        "post_route_3corner_sta_20ns": sta,
        "total_power_mw_tt": round(float(m_pwr.group(4)) * 1e3, 3) if m_pwr else None,
        "pdnsim_ir_em_tt": ir,
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--yosys", type=Path, required=True)
    ap.add_argument("--openroad-dir", type=Path, required=True)
    ap.add_argument("--project-root", type=Path, required=True)
    ap.add_argument("--views", type=Path, required=True)
    ap.add_argument("--corners", type=Path, required=True)
    ap.add_argument("--cpu", type=str, default="60")
    args = ap.parse_args()

    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    sv = HERE / "cross_macro_tiles.sv"

    # 1. VCS Bit-Exact Verification with Official SG13G2 SRAM Behavioral Macros
    vcs_dir = out / "vcs_equiv"
    vcs_dir.mkdir(exist_ok=True)
    run_cmd([
        "vcs", "-full64", "-sverilog", "-timescale=1ns/1ps", "+define+FUNCTIONAL",
        "-cc", os.environ.get("VCS_CC", "/usr/bin/gcc"),
        "-cpp", os.environ.get("VCS_CXX", "/usr/bin/g++"),
        "+incdir+" + str(args.views),
        "-top", "tb_cross_macro", "-o", str(vcs_dir / "simv"),
        str(args.views / "RM_IHPSG13_1P_core_behavioral_bm_bist.v"),
        str(args.views / "RM_IHPSG13_1P_4096x16_c3_bm_bist.v"),
        str(sv), str(HERE / "tb_cross_macro.sv")
    ], vcs_dir, vcs_dir / "compile.log")
    run_cmd([str(vcs_dir / "simv"), "-no_save"], vcs_dir, vcs_dir / "sim.log")
    assert "CROSS_MACRO_4SRAM_EQUIV_PASS" in (vcs_dir / "sim.log").read_text()
    print("CROSS_MACRO VCS 4-SRAM EQUIV: PASS", flush=True)

    # 2. Yosys Synthesis with Blackbox SRAM Macro Stub
    sram_bb = out / "sram_bb.v"
    sram_bb.write_text("""(* blackbox *)
module RM_IHPSG13_1P_4096x16_c3_bm_bist (
    input A_CLK, input A_MEN, input A_WEN, input A_REN, input A_DLY,
    input [11:0] A_ADDR, input [15:0] A_DIN, output [15:0] A_DOUT,
    input [15:0] A_BM, input A_BIST_CLK, input A_BIST_EN, input A_BIST_MEN,
    input A_BIST_WEN, input A_BIST_REN, input [11:0] A_BIST_ADDR,
    input [15:0] A_BIST_DIN, input [15:0] A_BIST_BM
);
endmodule
""")
    m_base = synth_with_sram_bb("cross_macro_base", sv, sram_bb, out / "synth", args.yosys, args.views, args.cpu)
    m_pipe = synth_with_sram_bb("cross_macro_pipe_opt", sv, sram_bb, out / "synth", args.yosys, args.views, args.cpu)

    # 3. Three Controlled Real 4-Macro SG13G2 PnR + OpenRCX + 3-Corner STA + PDNSim IR/EM Experiments
    configs = [
        ("cfg1_base_unshifted_unpiped", "cross_macro_base",     m_base, False, False, False, 0.0,  0.0),
        ("cfg2_shift320_cts_opt",       "cross_macro_base",     m_base, True,  True,  True,  0.50, 0.25),
        ("cfg3_shift320_cts_piped",     "cross_macro_pipe_opt", m_pipe, True,  True,  True,  0.50, 0.25),
    ]
    results = []
    for cname, top, mv, sh, pd, cts, m2, m3 in configs:
        print(f"=== Running {cname} ({top}) ===", flush=True)
        res = run_openroad_cfg(cname, top, mv, out / "pnr", args.openroad_dir, args.project_root,
                               args.views, args.corners, args.cpu, sh, pd, cts, m2, m3)
        results.append(res)
        print(json.dumps(res, indent=2), flush=True)

    receipt = {
        "date": "2026-12-18",
        "host": "rgsver (node02)",
        "pdk": "IHP SG13G2 130nm",
        "sram_macros": "4 x RM_IHPSG13_1P_4096x16_c3_bm_bist (32 KB total, 416.64 x 618.30 um each)",
        "die_area_mm2": 2.0648,
        "target_period_ns": 20.0,
        "vcs_4sram_bit_exact": "PASS (CROSS_MACRO_4SRAM_EQUIV_PASS)",
        "configs": results,
    }
    (out / "cross_macro_opt_results.json").write_text(json.dumps(receipt, indent=2) + "\n")
    print("ALL_CROSS_MACRO_OPT_DONE")


if __name__ == "__main__":
    main()

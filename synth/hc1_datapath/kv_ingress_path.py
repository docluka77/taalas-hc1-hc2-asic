"""Time the HC1 raw KV read path up to the first Flash capture registers.

The macroless run drives exported raw bank outputs at a zero-ns input delay.
A macro-bound run uses actual Liberty launch arcs through the macro output pins.
Both use the same ring, ECC, dequantization, and instrumented Flash RTL.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

from compare import HERE, REPO

TOP = "hc1_kv_ingress_path"


def unique_replace(text, old, new, name):
    if text.count(old) != 1:
        raise ValueError(f"Cannot locate one {name} in Flash RTL")
    return text.replace(old, new, 1)


def instrument_flash(text, score, score_width, value, valid):
    marker = "denom_sum_o\n);"
    ports = f"""denom_sum_o,
    output logic [{score_width-1}:0] audit_score_o,
    output logic [255:0] audit_value_o,
    output logic audit_valid_o
);"""
    text = unique_replace(text, marker, ports, "module port list")
    return unique_replace(text, "\nendmodule", f"""
    assign audit_score_o = {score};
    assign audit_valid_o = {valid};
    for (genvar audit_lane = 0; audit_lane < 16; audit_lane++) begin : audit_value
        assign audit_value_o[16*audit_lane+:16] = {value}[audit_lane];
    end
endmodule""", "module terminator")


def bank_source(text, replacement):
    bank = re.search(r"^module taalas_kv_sram_bank\b.*?^endmodule\b", text, re.M | re.S)
    if not bank:
        raise ValueError("Cannot locate raw SRAM bank module")
    if replacement is None:
        header = bank[0].split("\n);", 1)[0]
        replacement = "(* blackbox *) " + header + "\n);\nendmodule"
    else:
        replacement, renamed = re.subn(
            r"(^module\s+)taalas_kv_sram_bank\w*\b", r"\1taalas_kv_sram_bank",
            replacement, count=1, flags=re.M,
        )
        if renamed != 1:
            raise ValueError("Replacement must define a module named taalas_kv_sram_bank or a suffixed variant")
    return text[:bank.start()] + replacement + text[bank.end():]


def sram22_pins(path):
    """Extract the fixed-width interface of an SRAM22 behavioral model.

    Keep the vendor memory behavioral model available for VCS. OpenSTA's
    Verilog parser cannot read named parameter overrides on opaque instances,
    so the synthesis declarations use resolved port widths and no parameters.
    """
    source = path.read_text()
    module = re.search(r"^module\s+(sram22_\w+)\s*\(", source, re.M)
    width_fields = ("DATA_WIDTH", "ADDR_WIDTH", "WMASK_WIDTH")
    widths = {}
    for field in width_fields:
        match = re.search(rf"^\s*localparam\s+{field}\s*=\s*(\d+)\s*;", source, re.M)
        if not match or int(match[1]) < 1:
            raise ValueError(f"Missing positive {field} in {path}")
        widths[field] = int(match[1])
    pin_declarations = (
        r"input\s+clk\s*;", r"input\s+rstb\s*;", r"input\s+ce\s*;", r"input\s+we\s*;",
        r"input\s*\[WMASK_WIDTH-1:0\]\s+wmask\s*;",
        r"input\s*\[ADDR_WIDTH-1:0\]\s+addr\s*;",
        r"input\s*\[DATA_WIDTH-1:0\]\s+din\s*;",
        r"output\s+reg\s*\[DATA_WIDTH-1:0\]\s+dout\s*;",
    )
    if not module or not all(re.search(pin, source) for pin in pin_declarations):
        raise ValueError(f"Unexpected SRAM22 port declaration in {path}")
    return f"""(* blackbox *) module {module[1]} (
    input clk, rstb, ce, we,
    input [{widths['WMASK_WIDTH']-1}:0] wmask,
    input [{widths['ADDR_WIDTH']-1}:0] addr,
    input [{widths['DATA_WIDTH']-1}:0] din,
    output [{widths['DATA_WIDTH']-1}:0] dout
);
endmodule
"""



SG13_DATA = "RM_IHPSG13_1P_8192x32_c4"
SG13_ECC = "RM_IHPSG13_1P_4096x16_c3_bm_bist"
SG13_STDCELL = "sg13g2_stdcell_typ_1p20V_25C.lib"
SG13_TIES = ("sg13g2_tiehi", "L_HI", "sg13g2_tielo", "L_LO")


def ihp_sram_pins(path):
    """Derive a synthesis pin shell from the official IHP Verilog model."""
    source = path.read_text()
    header = re.search(r"^module\s+(\w+)\s*\((.*?)\);", source, re.M | re.S)
    if not header:
        raise ValueError(f"Missing IHP macro declaration in {path}")
    names = [pin.strip() for pin in header[2].split(",")]
    widths = {}
    for direction, width, pin in re.findall(
            r"^\s*(input|output)\s+(\[\d+:\d+\]\s*)?(\w+)\s*;", source, re.M):
        if pin in names:
            widths[pin] = f"{direction} {width}{pin}"
    expected = {"A_CLK", "A_MEN", "A_WEN", "A_REN", "A_ADDR", "A_DIN", "A_DLY", "A_DOUT"}
    if set(widths) != set(names) or not expected.issubset(widths):
        raise ValueError(f"Incomplete IHP macro port list in {path}")
    ports = ",\n    ".join(widths[pin] for pin in names)
    return f"(* blackbox *) module {header[1]} (\n    {ports}\n);\nendmodule\n"


def libc_units(path):
    liberty = path.read_text()
    number = r"(\d*\.?\d+(?:[eE][+-]?\d+)?)"
    time = re.search(r'time_unit\s*:\s*"' + number + r'\s*(fs|ps|ns|us)"', liberty)
    cap = re.search(r"capacitive_load_unit\s*\(\s*" + number + r'\s*,\s*"?(ff|pf|nf)"?\s*\)', liberty, re.I)
    if not time or not cap:
        raise ValueError(f"Cannot interpret time and capacitance units in {path}")
    unit_ns = float(time[1]) * {"fs": 1e-6, "ps": 1e-3, "ns": 1, "us": 1e3}[time[2]]
    unit_ff = float(cap[1]) * {"ff": 1, "pf": 1e3, "nf": 1e6}[cap[2].lower()]
    return unit_ns, unit_ff


def invoke(command, directory, log, timeout):
    with (directory/log).open("w") as stream:
        subprocess.run(command, cwd=directory, stdout=stream, stderr=subprocess.STDOUT,
                       timeout=timeout, check=True)


def tcl_for(args, stdlib, macro_libs, unit_ns, unit_ff):
    script = f"""read_liberty {{{stdlib}}}
"""
    for lib in macro_libs:
        script += f"read_liberty {{{lib}}}\n"
    score_variables = re.findall(r"[A-Za-z_]\w*", args.score_tap)
    score_patterns = " ".join(f"*u_flash.{net}*" for net in score_variables)
    script += f"""read_verilog mapped.v
link_design {TOP}
create_clock -name core -period {args.period/unit_ns:g} [get_ports clk]
set inputs [get_ports {{slot_i* append_i clear_i key_i* value_i* query_i*}}]
set_input_delay 0 -clock core $inputs
set_driving_cell -lib_cell {{{args.driver_cell}}} $inputs
set_false_path -from [get_ports rst_n]
set_output_delay 0 -clock core [all_outputs]
set_load {args.load_ff/unit_ff:g} [all_outputs]
"""
    settings = script
    script = f"""
# Public output aliases do not always have connected pins in OpenSTA.
# Also match the RTL register nets preserved by the output taps.
proc tap_outputs {{pattern}} {{
    set taps [dict create]
    foreach net [get_nets $pattern] {{
        foreach pin [get_pins -of_objects $net] {{
            set driver [get_full_name $pin]
            if {{[dict exists $::register_owners $driver]}} {{
                dict set taps $driver $pin
            }}
        }}
    }}
    if {{[dict size $taps] == 0}} {{ error "No register outputs for $pattern" }}
    return [dict values $taps]
}}
proc captures {{pattern}} {{
    set sink [dict create]
    foreach pin [tap_outputs $pattern] {{
        set cell [dict get $::register_owners [get_full_name $pin]]
        foreach data [dict get $::capture_data $cell] {{
            dict set sink [get_full_name $data] $data
        }}
    }}
    if {{[dict size $sink] == 0}} {{ error "No register capture pins for $pattern" }}
    return [dict values $sink]
}}
set register_owners [dict create]
set capture_data [dict create]
foreach pin [all_registers -edge_triggered -output_pins] {{
    set pin_name [get_full_name $pin]
    dict set register_owners $pin_name [file dirname $pin_name]
}}
set async_pins [dict create]
foreach pin [all_registers -edge_triggered -async_pins] {{
    dict set async_pins [get_full_name $pin] 1
}}
foreach pin [all_registers -edge_triggered -data_pins] {{
    set name [get_full_name $pin]
    if {{![dict exists $async_pins $name]}} {{
        dict lappend capture_data [file dirname $name] $pin
    }}
}}
set score [captures {{score_s1_o* {score_patterns}}}]
set value [captures {{value_s1_o* *u_flash.{args.value_tap}*}}]
"""
    if macro_libs:
        script += f"""proc selected_pins {{all regex}} {{
    set pins {{}}
    foreach pin $all {{
        if {{[regexp -- $regex [get_full_name $pin]]}} {{ lappend pins $pin }}
    }}
    return $pins
}}
set all_pins [get_pins -hierarchical *]
set key [selected_pins $all_pins {{{args.key_launch}}}]
set val [selected_pins $all_pins {{{args.value_launch}}}]
set macro_inputs [selected_pins $all_pins {{{args.macro_inputs}}}]
set macro_clocks [selected_pins $all_pins {{{args.macro_clocks}}}]
if {{[llength $key] < 72 || [llength $val] < 72 ||
     [llength $macro_inputs] == 0 || [llength $macro_clocks] == 0}} {{
    error "Incomplete K/V macro pin selections"
}}
puts "macro_input_pins [llength $macro_inputs] macro_clock_pins [llength $macro_clocks]"
report_clock_properties [get_clocks core]
foreach mode {{max min}} {{
    puts "=== macro_input $mode ==="
    report_checks -to $macro_inputs -path_delay $mode -format full_clock_expanded \
        -fields {{slew capacitance net}} -digits 6 -no_line_splits
}}
set launch_preposition -through
"""
    else:
        script += f"""set key [get_ports *u_key_bank*__data_o*]
set val [get_ports *u_value_bank*__data_o*]
if {{[llength $key] != 72 || [llength $val] != 72}} {{ error "Incomplete K/V raw output ports" }}
set raw [concat $key $val]
set_input_delay 0 -clock core $raw
set_driving_cell -lib_cell {{{args.driver_cell}}} $raw
set launch_preposition -from
"""
    script += """puts "launch_pins key=[llength $key] value=[llength $val]"
puts "capture_pins score=[llength $score] value=[llength $value]"
proc report_leg {name preposition launch capture} {
    foreach mode {max min} {
        puts "=== $name $mode ==="
        report_checks $preposition $launch -to $capture -path_delay $mode \
            -format full_clock_expanded -fields {slew capacitance net} -digits 6 -no_line_splits
    }
}
"""
    if args.pipeline_ecc:
        script += """set ecc_key_nets {*ecc_stage_key* *u_boundary.k_o* flash_k*}
set ecc_value_nets {*ecc_stage_value* *u_boundary.v_o* flash_v*}
set ecc_key [captures $ecc_key_nets]
set ecc_value [captures $ecc_value_nets]
puts "capture_pins ecc_key=[llength $ecc_key] ecc_value=[llength $ecc_value]"
report_leg key_to_ecc_key $launch_preposition $key $ecc_key
report_leg value_to_ecc_key $launch_preposition $val $ecc_key
report_leg key_to_ecc_value $launch_preposition $key $ecc_value
report_leg value_to_ecc_value $launch_preposition $val $ecc_value
"""
        if args.pipeline_score:
            script += """set partial_nets {*u_flash.gen_score_pipeline.partial_q*}
set stage_value_nets {*u_flash.score_value*}
report_leg ecc_key_to_dot -through [tap_outputs $ecc_key_nets] [captures $partial_nets]
report_leg dot_to_score -through [tap_outputs $partial_nets] $score
report_leg ecc_value_to_stage -through [tap_outputs $ecc_value_nets] [captures $stage_value_nets]
report_leg stage_to_value -through [tap_outputs $stage_value_nets] $value
"""
        else:
            script += """report_leg ecc_key_to_score -through [tap_outputs $ecc_key_nets] $score
report_leg ecc_value_to_value -through [tap_outputs $ecc_value_nets] $value
"""
    else:
        script += """report_leg key_to_score $launch_preposition $key $score
report_leg value_to_score $launch_preposition $val $score
report_leg key_to_value $launch_preposition $key $value
report_leg value_to_value $launch_preposition $val $value
"""
    group_names = "score value"
    if args.pipeline_ecc:
        script += """set ecc_key_q [tap_outputs $ecc_key_nets]
set ecc_value_q [tap_outputs $ecc_value_nets]
"""
        group_names += " ecc_key ecc_value ecc_key_q ecc_value_q"
    if macro_libs:
        script += f"""
# Export concrete pin names before the physical database removes RTL aliases.
set fp [open mapped_capture_pins.tcl w]
foreach group {{{group_names}}} {{
    set names {{}}
    foreach pin [set $group] {{ lappend names [get_full_name $pin] }}
    puts $fp [list set kv_$group $names]
}}
close $fp
"""
    return settings, script


def receipt(work, args, unit_ns, stdlib, macro_libs):
    report = (work/"sta.log").read_text()
    if re.search(r"^(?:Error:|Warning:)", report, re.M):
        raise ValueError(f"Diagnostics in {work/'sta.log'}")
    groups = re.split(r"^=== (\w+) (max|min) ===\s*\n", report, flags=re.M)[1:]
    legs = 4 + 2 * int(args.pipeline_ecc) + 2 * int(args.pipeline_score) + int(bool(macro_libs))
    if len(groups) != 6 * legs:
        raise ValueError("Incomplete K/V timing report")
    paths = {}
    for index in range(0, len(groups), 3):
        name, mode, block = groups[index:index+3]
        start = re.search(r"^Startpoint: (.+)", block, re.M)
        end = re.search(r"^Endpoint: (.+)", block, re.M)
        slack = re.search(r"^\s*([-+\d.]+)\s+slack \((?:MET|VIOLATED)\)", block, re.M)
        if not start or not end or not slack:
            raise ValueError(f"No constrained {name} {mode} capture path in {work/'sta.log'}")
        if macro_libs and name != "macro_input" and "input port" in start[1]:
            raise ValueError(f"Expected internal SRAM clock launch, found {start[1]}")
        paths[f"{name}_{mode}"] = dict(startpoint=start[1], endpoint=end[1],
                                      slack_ns=round(float(slack[1])*unit_ns, 6))
    def digest(path):
        return hashlib.sha256(path.read_bytes()).hexdigest()
    return dict(scope="Liberty SRAM launch to Flash capture, pre-layout" if macro_libs else
                "RAW SRAM output at 0 ns to Flash capture, no SRAM C-Q or interconnect",
                users=args.users, context_depth=args.depth, raw_rows=args.users*args.depth,
                pipeline_ecc=args.pipeline_ecc, pipeline_score=args.pipeline_score,
                isolate_score_inputs=not args.live_score_inputs,
                clock_period_ns=args.period, driver=args.driver_cell, output_load_ff=args.load_ff,
                tie_cells=args.tie_cells,
                stdcell_liberty_sha256=digest(stdlib),
                mapping_liberty_sha256=digest(args.map_lib or stdlib),
                macro_liberties={str(lib): digest(lib) for lib in macro_libs},
                sources_sha256=digest(work/"source.sv"), paths=paths)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--yosys", default="yosys")
    parser.add_argument("--sta", default="sta")
    parser.add_argument("--stdcell-lib", type=Path, default=REPO/"synth/lib/NangateOpenCellLibrary_typical.lib")
    parser.add_argument("--map-lib", type=Path, help="use a different standard-cell corner for technology mapping")
    parser.add_argument("--abc-delay-ns", type=float, help="set the ABC target independently of the STA clock")
    parser.add_argument("--driver-cell", default="BUF_X1")
    parser.add_argument("--tie-cells", nargs=4, metavar=("HIGH_CELL","HIGH_PIN","LOW_CELL","LOW_PIN"),
                        help="map constants to tie cells, with defaults for SKY130 HD")
    parser.add_argument("--load-ff", type=float, default=5)
    parser.add_argument("--users", type=int, default=8)
    parser.add_argument("--depth", type=int, default=1024)
    parser.add_argument("--period", type=float, default=5)
    parser.add_argument("--pipeline-ecc", action="store_true",
                        help="insert an isolated register after ECC/dequantization")
    parser.add_argument("--pipeline-score", action="store_true",
                        help="insert the registered partial dot products before Flash score scaling")
    parser.add_argument("--live-score-inputs", action="store_true",
                        help="remove the valid muxes on operands registered by the ECC boundary")
    parser.add_argument("--score-tap", default="score_s1_q[0]")
    parser.add_argument("--score-width", type=int, default=37)
    parser.add_argument("--value-tap", default="v_vec_s1_q")
    parser.add_argument("--valid-tap", default="valid_s1_q")
    parser.add_argument("--bank-source", type=Path, help="replacement raw bank definition")
    parser.add_argument("--macro-stub", type=Path, action="append", default=[],
                        help="add a Verilog blackbox declaration for a macro")
    parser.add_argument("--macro-lib", type=Path, action="append", default=[],
                        help="add a macro Liberty view")
    parser.add_argument("--sg13-views", type=Path,
                        help="use the selected IHP macros and same-corner standard cells")
    parser.add_argument("--sram22-model", type=Path, action="append", default=[],
                        help="derive an empty timing declaration from an official SRAM22 Verilog model")
    parser.add_argument("--key-launch", default=r"u_key_bank.*/dout(\[|$)")
    parser.add_argument("--value-launch", default=r"u_value_bank.*/dout(\[|$)")
    parser.add_argument("--macro-inputs", default=r"u_(key|value)_bank.*/(ce|we|wmask|addr|din)(\[|$)")
    parser.add_argument("--macro-clocks", default=r"u_(key|value)_bank.*/clk$")
    parser.add_argument("--timeout", type=float, default=600)
    args = parser.parse_args()
    if args.sg13_views:
        if args.bank_source or args.macro_lib or args.macro_stub or args.sram22_model:
            parser.error("--sg13-views selects its own bank, macro models and libraries")
        views = args.sg13_views
        args.bank_source = REPO/"rtl_v3/taalas_kv_sram_bank_sg13g2.sv"
        args.stdcell_lib = views/SG13_STDCELL
        args.driver_cell = "sg13g2_buf_2"
        args.tie_cells = SG13_TIES
        args.macro_lib = [views/f"{name}_typ_1p20V_25C.lib" for name in (SG13_DATA, SG13_ECC)]
        args.key_launch = r"u_key_bank.*/A_DOUT(\[|$)"
        args.value_launch = r"u_value_bank.*/A_DOUT(\[|$)"
        args.macro_inputs = r"u_(key|value)_bank.*/A_(MEN|WEN|REN|BM|ADDR|DIN)(\[|$)"
        args.macro_clocks = r"u_(key|value)_bank.*/A_CLK$"
    if bool(args.bank_source) != bool(args.macro_lib):
        parser.error("--bank-source and --macro-lib must be supplied together")
    if (args.live_score_inputs or args.pipeline_score) and not args.pipeline_ecc:
        parser.error("--live-score-inputs and --pipeline-score require --pipeline-ecc")
    if args.abc_delay_ns is not None and args.abc_delay_ns <= 0:
        parser.error("--abc-delay-ns must be positive")
    if args.sram22_model and not args.bank_source:
        parser.error("--sram22-model requires a macro bank binding")
    if min(args.users, args.depth, args.score_width, args.period, args.timeout) <= 0:
        parser.error("dimensions, period and timeout must be positive")
    stdlib = args.stdcell_lib.resolve(strict=True)
    macro_libs = [path.resolve(strict=True) for path in args.macro_lib]
    if args.tie_cells is None and "sky130_fd_sc_hd" in stdlib.name:
        args.tie_cells = ("sky130_fd_sc_hd__conb_1", "HI", "sky130_fd_sc_hd__conb_1", "LO")
    ties = ""
    if args.tie_cells:
        hi, hi_pin, lo, lo_pin = args.tie_cells
        ties = f"hilomap -hicell {hi} {hi_pin} -locell {lo} {lo_pin}\n"
    unit_ns, unit_ff = libc_units(stdlib)
    work = args.out.resolve()
    work.mkdir(parents=True, exist_ok=False)
    rtl = REPO/"rtl_v3"
    sram = bank_source((rtl/"taalas_sram_6t_banked_macro.sv").read_text(),
                       args.bank_source.read_text() if args.bank_source else None)
    flash = instrument_flash((rtl/"taalas_flash_decode_attention.sv").read_text(), args.score_tap, args.score_width,
                             args.value_tap, args.valid_tap)
    stubs = [path.read_text() for path in args.macro_stub]
    if args.sg13_views:
        pins = "\n".join(ihp_sram_pins(args.sg13_views/f"{name}.v") for name in (SG13_DATA, SG13_ECC))
        (work/"macro_pins.sv").write_text(pins)
        stubs.append(pins)
    if args.sram22_model:
        pins = "\n".join(sram22_pins(path) for path in args.sram22_model)
        (work/"macro_pins.sv").write_text(pins)
        stubs.append(pins)
    source = "\n".join([*stubs, sram, (rtl/"taalas_kv_cache_manager.sv").read_text(),
                        flash, (HERE/"kv_ingress_path.sv").read_text()])
    (work/"source.sv").write_text(source)
    expose = "" if macro_libs else f"expose -evert -sep __ {TOP}/t:*taalas_kv_sram_bank*\n"
    (work/"drive.constr").write_text(f"set_driving_cell {args.driver_cell}\nset_load {args.load_ff:g}\n")
    map_lib = args.map_lib.resolve(strict=True) if args.map_lib else stdlib
    target_ps = (args.abc_delay_ns or args.period) * 1000
    logic_opt = "strash; dc2; dch -f; balance; " if args.map_lib else "strash; dc2; strash; "
    (work/"map.abc").write_text(logic_opt + "&get -n; "
                              f"&nf -D {target_ps:g}; &put; buffer -p -N 10; "
                              f"upsize -D {target_ps:g}; dnsize -D {target_ps:g}\n")
    (work/"synth.ys").write_text(f"""read_slang --top {TOP} -GMAX_USERS={args.users} -GCONTEXT_DEPTH={args.depth} -GSCORE_TAP_WIDTH={args.score_width} -GPIPELINE_ECC={int(args.pipeline_ecc)} -GPIPELINE_SCORE={int(args.pipeline_score)} -GISOLATE_SCORE_INPUTS={int(not args.live_score_inputs)} --ignore-assertions source.sv
hierarchy -check -top {TOP}
proc
flatten
{expose}hierarchy -check -top {TOP}
synth -top {TOP} -flatten -noabc
dfflibmap -liberty "{map_lib}"
abc -script map.abc -constr drive.constr -D {target_ps:g} -liberty "{map_lib}"
{ties}clean
stat -liberty "{map_lib}"
write_verilog -noattr -noexpr -nohex -simple-lhs mapped.v
""")
    settings, stage_checks = tcl_for(args, stdlib, macro_libs, unit_ns, unit_ff)
    (work/"stage_checks.tcl").write_text(stage_checks)
    (work/"sta.tcl").write_text(settings + stage_checks + "exit\n")
    invoke([args.yosys, "-m", "slang", "-s", "synth.ys"], work, "synth.log", args.timeout)
    invoke([args.sta, "-no_init", "-exit", "sta.tcl"], work, "sta.log", args.timeout)
    data = receipt(work, args, unit_ns, stdlib, macro_libs)
    (work/"receipt.json").write_text(json.dumps(data, indent=2)+"\n")
    print(json.dumps(data, indent=2))


if __name__ == "__main__":
    main()

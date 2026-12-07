"""Map the streamed classifier once and time the same netlist at three cell corners."""
import argparse
from pathlib import Path
import subprocess
import re

ROOT = Path(__file__).resolve().parents[2]
TOP = "taalas_vocab_projection"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("yosys", "sta", "tt", "ss", "ff", "out"):
        parser.add_argument("--"+name, type=Path, required=True)
    parser.add_argument("--dot-source",type=Path,help="alternate INT8 dot implementation for comparison")
    parser.add_argument("--head-source",type=Path,help="alternate vocabulary head for comparison")
    parser.add_argument("--four",action="store_true",help="map the four-bank implementation")
    args = parser.parse_args()
    top = TOP+"4" if args.four else TOP
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    lib = args.tt.resolve(strict=True)
    rtl = ROOT/"rtl_v3"
    files = [args.dot_source or rtl/"taalas_int8_dot.sv",
             rtl/"taalas_scaled_argmax.sv",args.head_source or rtl/"taalas_vocab_projection.sv"]
    if args.four:
        files.append(rtl/"taalas_vocab_projection4.sv")
    sources = " ".join('"'+str(p.resolve(strict=True))+'"' for p in files)
    (out/"map.abc").write_text("strash; dc2; strash; &get -n; &nf -D 20000; &put; "
                               "buffer -p -N 10; upsize -D 20000; dnsize -D 20000\n")
    (out/"drive.constr").write_text("set_driving_cell sg13g2_buf_1\nset_load 5\n")
    (out/"map.ys").write_text(f"""read_verilog -sv {sources}
synth -top {top} -flatten -noabc
dfflibmap -liberty "{lib}"
abc -script map.abc -liberty "{lib}" -D 20000 -constr drive.constr
clean
stat -liberty "{lib}"
write_verilog -noattr -noexpr -nohex -simple-lhs mapped.v
""")
    with (out/"map.log").open("w") as log:
        subprocess.run([args.yosys.resolve(),"-s","map.ys"],cwd=out,stdout=log,
                       stderr=subprocess.STDOUT,check=True)
    time_netlist(out,args)


def time_netlist(out,args):
    top = TOP+"4" if args.four else TOP
    for corner in ("tt","ss","ff"):
        library = getattr(args,corner).resolve(strict=True)
        (out/(corner+".tcl")).write_text(f"""read_liberty {{{library}}}
read_verilog mapped.v
link_design {top}
create_clock -name core -period 20 [get_ports clk]
set data [get_ports {{rst_n valid_i activation_i* weight_i* scale_i*}}]
set_input_delay -clock core -max 2 $data
set_input_delay -clock core -min 0 $data
set_input_transition 0.1 $data
set_output_delay -clock core -max 2 [all_outputs]
set_output_delay -clock core -min 0 [all_outputs]
set_load 0.005 [all_outputs]
check_setup -verbose
puts MAX_PATHS
report_checks -path_delay max -digits 4
puts MIN_PATHS
report_checks -path_delay min -digits 4
exit
""")
        result = subprocess.run([args.sta.resolve(),"-no_init","-exit",corner+".tcl"],
                                cwd=out,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        (out/(corner+".log")).write_text(result.stdout)
        result.check_returncode()
        if "Error:" in result.stdout:
            raise ValueError(f"inspect {corner}.log")
        late,early = result.stdout.split("MAX_PATHS\n",1)[1].split("MIN_PATHS\n",1)
        def worst(segment):
            return min(map(float,re.findall(r"([-+.0-9]+)\s+slack \(",segment)))
        print(corner, "max",worst(late), "min",worst(early))


if __name__=="__main__":
    main()

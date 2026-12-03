"""Map top, CSR, actual routers, tile sequencing and inter-layer storage.

Cut compute/memory instances at their pins. Report the remaining logic alone.
Use the same library, drive, load and ABC commands as the Flash comparison.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

from compare import HERE, REPO, run

LIB = REPO/'synth/lib/NangateOpenCellLibrary_typical.lib'


def source(rev, reticle):
    top = 'taalas_hc1_32layer_reticle_top' if reticle else 'taalas_hc1_chip_top'
    keep = {top,'taalas_hc1_layer_tile','taalas_token_pipe_noc_router','taalas_pcie_csr_ctrl'}
    files = (REPO/'uvm_tb/vcs/reticle_interleaved/sources.f').read_text().splitlines()
    parts = []
    for file in files:
        if not file.startswith('rtl_v3/') or (file.endswith('_top.sv') and Path(file).stem != top):
            continue
        text = subprocess.check_output(['git','show',rev+':'+file],cwd=REPO).decode()
        if Path(file).stem not in keep:
            # All children on this manifest use ANSI port declarations.
            header = re.search(r'^module\s+.*?^\s*\);', text, re.M | re.S)
            if not header:
                raise ValueError(file)
            text = '(* blackbox *) '+header[0]+'\nendmodule\n'
        parts.append(text)
    return top, '\n'.join(parts)


def measure(args, rev, mode):
    work = args.out/mode
    work.mkdir()
    top, text = source(rev, args.reticle)
    (work/'source.sv').write_text(text)
    flag = '' if mode == 'before' else '-GINTERLEAVE='+str(int(mode == 'on'))
    if mode!='before' and args.reticle:
        flag+=f' -GNUM_USERS={args.users}'
    (work/'drive.constr').write_text('set_driving_cell BUF_X1\nset_load 5.0\n')
    (work/'map.abc').write_text('strash; dc2; strash; &get -n; &nf -D 1333; &put; '
                                'buffer -p -N 10; upsize -D 1333; dnsize -D 1333\n')
    (work/'synth.ys').write_text(f"""read_slang --top {top} {flag} --ignore-assertions source.sv
hierarchy -top {top}
proc
flatten
expose -evert -sep __ {top}/t:*taalas*
hierarchy -top {top}
synth -top {top} -flatten -noabc
dfflibmap -liberty {LIB}
abc -script map.abc -constr drive.constr -D 1333 -liberty {LIB}
clean
stat -liberty {LIB}
write_verilog -noattr -noexpr -nohex -simple-lhs mapped.v
""")
    run([args.yosys,'-m','slang','-s','synth.ys'],work,'synth.log')
    net = (work/'mapped.v').read_text()
    if 'u_flash_attn' not in net or re.search(r'^  .*taalas_\w+\s+\\?\S+\s*\($',net,re.M):
        raise ValueError('inspect macro boundaries in '+str(work))
    # Older OpenSTA parses the brackets in escaped generate-scope port
    # names as bus indices. Rename these prefixes consistently at all uses.
    clean = re.sub(r'\\gen_layer_tiles\[(\d+)\]\.([\w.]+)(?=\s)',
                   lambda m:'layer'+m[1]+'_'+m[2].replace('.','_'),net)
    (work/'sta.v').write_text(clean)
    (work/'sta.tcl').write_text(f"""read_liberty {LIB}
read_verilog sta.v
link_design {top}
create_clock -name core -period 1.333 [get_ports clk]
set inputs {{}}
set clock_port [get_ports clk]
foreach port [all_inputs] {{ if {{$port ne "NULL" && $port ne $clock_port}} {{ lappend inputs $port }} }}
set_input_delay 0.1 -clock core $inputs
set_driving_cell -lib_cell BUF_X1 $inputs
set_false_path -from [get_ports rst_n]
set_output_delay 0.1 -clock core [all_outputs]
set_load 5 [all_outputs]
check_setup -verbose > setup.log
report_checks -from [all_registers -clock_pins] -to [all_registers -data_pins] -path_group core -path_delay max -digits 4 > reg.log
report_checks -path_delay max -digits 4
report_worst_slack -digits 4
report_tns -digits 4
exit
""")
    run([args.sta,'-no_init','-exit','sta.tcl'],work,'sta.log')
    syn = (work/'synth.log').read_text()
    sta = (work/'sta.log').read_text()
    if re.search(r'^(Error:|Warning:)',sta,re.M):
        raise ValueError('inspect '+str(work/'sta.log'))
    reg = (work/'reg.log').read_text()
    setup = (work/'setup.log').read_text()
    if re.search(r'^Warning:(?! There are \d+ unconstrained endpoints)',setup,re.M):
        raise ValueError('inspect '+str(work/'setup.log'))
    unresolved = re.findall(r"^  (\S+)/(D|CK|RN|SN)$",setup,re.M)
    if unresolved:
        # A reset-release stage intentionally shifts in a constant one.
        # Old OpenSTA reports that constant D pin as an unconstrained end.
        constant_d=set(re.findall(
            r"^  DFF\w* (\w+) \(\n(?:    [^\n]*\n)*?    \.D\(1'[bh][01]\)",
            clean,re.M))
        if any(pin!='D' or cell not in constant_d for cell,pin in unresolved):
            raise ValueError('unconstrained register pin')
    unbounded = re.findall(r'There are (\d+) unconstrained endpoints',setup)
    data = float(re.findall(r'([-+\d.]+)\s+slack \(',reg)[-1])
    slack = float(re.findall(r'^worst slack(?: max)?\s+([-+\d.]+)',sta,re.M)[-1])
    return dict(top=top,revision=rev,source_sha256=hashlib.sha256(text.encode()).hexdigest(),
                cell_area_um2=float(re.findall(r'Chip area for module .*?:\s*([\d.]+)',syn)[-1]),
                reg_to_reg_setup_slack_ns=data,reg_to_reg_period_ns=round(1.333-data,4),
                unconstrained_endpoints=int(unbounded[0]) if unbounded else 0,
                worst_including_async_ns=slack,
                total_negative_slack_ns=float(re.findall(r'^tns\s+([-+\d.]+)',sta,re.M)[-1]))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--before',default='1fadad02ed6588fcace88df4a26dd82898330681')
    p.add_argument('--after',default='HEAD')
    p.add_argument('--out',type=Path,required=True)
    p.add_argument('--reticle',action='store_true')
    p.add_argument('--yosys',default='yosys')
    p.add_argument('--sta',default='sta')
    p.add_argument('--users',type=int,default=8,choices=(8,16,32,64))
    p.add_argument('--only-on',action='store_true',help='map the current enabled top only')
    args = p.parse_args()
    args.out.mkdir(parents=True,exist_ok=False)
    result = {}
    for mode,ref in [('before',args.before),('off',args.after),('on',args.after)]:
        if args.only_on and mode != "on":
            continue
        rev = subprocess.check_output(['git','rev-parse',ref+'^{commit}'],cwd=REPO).decode().strip()
        result[mode] = measure(args,rev,mode)
        print(mode,result[mode],flush=True)
        (args.out/'comparison.json').write_text(json.dumps(result,indent=2)+'\n')


if __name__ == '__main__':
    main()

"""SG13G2 pre-layout mapping and three-corner timing for the complete synchronous decoder."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

from kv_ingress_path import ihp_sram_pins
import stories_legacy
from stories_boundary import isolate

REPO=Path(__file__).resolve().parents[2]
TOP='taalas_stories260k_top'
MACROS=['RM_IHPSG13_1P_8192x32_c4','RM_IHPSG13_1P_4096x16_c3_bm_bist']
CORNERS=[('typ_1p20V_25C','typ_1p20V_25C'),('slow_1p08V_125C','slow_1p08V_125C'),
         ('fast_1p32V_m40C','fast_1p32V_m55C')]


def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()


def run(cmd,cwd,log):
    with (cwd/log).open('w') as out:
        subprocess.run(cmd,cwd=cwd,stdout=out,stderr=subprocess.STDOUT,check=True,timeout=5400)


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--views',type=Path,required=True)
    ap.add_argument('--corners',type=Path,required=True)
    ap.add_argument('--out',type=Path,required=True)
    ap.add_argument('--rows',type=int,choices=(1,4),required=True)
    ap.add_argument('--bits',type=int,choices=(8,10),required=True)
    ap.add_argument('--yosys',default='yosys')
    ap.add_argument('--sta',default='sta')
    ap.add_argument('--sta-only',action='store_true',help='reuse an existing mapped netlist')
    ap.add_argument('--legacy',action='store_true',help='map only the logic around the frozen asynchronous arrays')
    ap.add_argument('--input-delays',type=int,default=3,choices=range(7),
                    help='non-inverting delay cells per SRAM data input')
    a=ap.parse_args()
    if a.legacy and (a.rows,a.bits)!=(1,8):
        ap.error('legacy is one row, INT8')
    v,c,w=[p.resolve() for p in (a.views,a.corners,a.out)]
    if not a.sta_only:
        w.mkdir(parents=True,exist_ok=False)
    libs={}
    for std,mem in CORNERS:
        folder=v if std.startswith('typ') else c
        libs[std]=[folder/f'sg13g2_stdcell_{std}.lib',*[folder/f'{m}_{mem}.lib' for m in MACROS]]
    lib=next(iter(libs.values()))[0]
    views=[v/(m+ext) for m in MACROS for ext in ('.v','.lef')]
    rtl=[REPO/'rtl_v3'/f'taalas_{k}.sv' for k in ('flash_decode_attention','stories_sram','stories260k_top')]
    spec=dict(rows=a.rows,bits=a.bits,period_ns=20,output_load_ff=5,
              inputs={p.name:sha(p) for p in rtl+views+sum(libs.values(),[])})
    flags=f'-GMAC_ROWS={a.rows} -GHEAD_BITS={a.bits} -DTAALAS_STORIES_SG13'
    if a.legacy:
        flags=''
        spec['legacy_logic_only']=stories_legacy.REV
        spec['inputs']={p.name:sha(p) for p in [rtl[0],*[files[0] for files in libs.values()]]}
    if a.sta_only:
        if json.loads((w/'inputs.json').read_text())!=spec:
            raise ValueError('source, library or configuration changed')
    else:
        (w/'inputs.json').write_text(json.dumps(spec,indent=2)+'\n')
        (w/'source.sv').write_text('\n'.join([ihp_sram_pins(v/(m+'.v')) for m in MACROS]+
                                             [p.read_text() for p in rtl]))
        if a.legacy:
            (w/'source.sv').write_text(rtl[0].read_text()+'\n'+stories_legacy.source(REPO))
        (w/'drive.constr').write_text('set_driving_cell sg13g2_buf_2\nset_load 5\n')
        (w/'map.abc').write_text('strash; dc2; strash; &get -n; &nf -D 20000; &put; '
                                 'buffer -p -N 10; upsize -D 20000; dnsize -D 20000\n')
        (w/'map.ys').write_text(f"""read_slang --top {TOP} {flags} --ignore-assertions source.sv
hierarchy -check -top {TOP}
proc
flatten
opt -fast
check -assert
synth -top {TOP} -flatten -noabc
dfflibmap -liberty "{lib}"
abc -script map.abc -constr drive.constr -D 20000 -liberty "{lib}"
hilomap -hicell sg13g2_tiehi L_HI -locell sg13g2_tielo L_LO
clean
tee -o area.rpt stat -liberty "{lib}"
write_verilog -noattr -noexpr -nohex -simple-lhs mapped.v
""")
        run([a.yosys,'-m','slang','-s','map.ys'],w,'map.log')
    area=(w/'area.rpt').read_text()
    counts={} if a.legacy else {m:int(re.search(r'^\s*'+m+r'\s+(\d+)\s*$',area,re.M)[1]) for m in MACROS}
    sizes={}
    for m in MACROS:
        size=re.search(r'SIZE\s+([.\d]+)\s+BY\s+([.\d]+)',(v/(m+'.lef')).read_text())
        sizes[m]=float(size[1])*float(size[2])
    cells=float(re.search(r'Chip area for module [^:]+:\s*([.\d]+)',area)[1])
    memory=sum(counts[m]*sizes[m] for m in counts)
    buffers,extra=({},0.) if a.legacy else isolate(w,v,lib,counts,a.input_delays)
    cells+=extra
    netlist='read_verilog mapped.v' if a.legacy else 'read_verilog boundary.v\nread_verilog isolated.v'
    result=dict(**spec,macro_counts=counts,boundary_cells=buffers,boundary_mm2=extra/1e6,logic_mm2=cells/1e6,macro_mm2=memory/1e6,
                total_mm2=None if a.legacy else (cells+memory)/1e6,netlist_sha256=sha(w/'mapped.v'),timing={})
    if not a.legacy:
        result['reset_buffers']=(w/'isolated.v').read_text().count('sg13g2_buf_2 stories_reset_tree_')
    for corner in sorted(libs,key=lambda k:not k.startswith('slow')):
        files=libs[corner]
        if a.legacy:
            files=files[:1]
        script=''.join('read_liberty {'+str(p)+'}\n' for p in files)+f"""{netlist}
link_design {TOP}
create_clock -name core -period 20 [get_ports clk]
set inputs [list]
foreach port [all_inputs] {{
    if {{[get_full_name $port] ne "clk"}} {{lappend inputs $port}}
}}
set_input_delay 0 -clock core $inputs
set_driving_cell -lib_cell sg13g2_buf_2 $inputs
set_false_path -from [get_ports rst_n]
set_output_delay 0 -clock core [all_outputs]
set_load 0.005 [all_outputs]
check_setup -verbose
puts MAX_PATHS
report_checks -path_delay max -group_count 3 -digits 4 -fields {{slew capacitance}}
puts MIN_PATHS
report_checks -path_delay min -group_count 3 -digits 4
report_tns -digits 4
puts MAX_FAIL
report_checks -path_delay max -group_count 90000 -slack_max 0 -format end -digits 4
puts LIMIT_slew
report_check_types -max_slew -violators -digits 4
puts LIMIT_capacitance
report_check_types -max_capacitance -violators -digits 4
puts FINISHED
exit
"""
        (w/(corner+'.tcl')).write_text(script)
        run([a.sta,'-no_init','-exit',corner+'.tcl'],w,corner+'.log')
        log=(w/(corner+'.log')).read_text()
        if re.search(r'^Error:|not found, creating black box',log,re.M):
            raise ValueError(corner+' STA errors')
        def value(key):
            return float(re.search(r'^'+key+r'\s+([-+\d.]+)',log,re.M)[1])
        def slack(section):
            part=log.split(section+'\n',1)[1]
            return float(re.search(r'([-+\d.]+)\s+slack \((?:MET|VIOLATED)\)',part)[1])
        if 'FINISHED\n' not in log:
            raise ValueError('incomplete timing report')
        slew,cap=log.split('LIMIT_slew\n')[1].split('LIMIT_capacitance\n')
        setup=slack('MAX_PATHS')
        result['timing'][corner]=dict(
            slew_violations=slew.count('(VIOLATED)'),capacitance_violations=cap.count('(VIOLATED)'),
            setup_ns=setup,hold_ns=slack('MIN_PATHS'),
            setup_tns_ns=value(r'tns(?: max)?'),
            setup_limit_mhz=1000/(20-setup),
            hold_start=re.findall(r'^Startpoint: (.*)',log.split('MIN_PATHS\n')[1],re.M)[0],
            hold_end=re.findall(r'^Endpoint: (.*)',log.split('MIN_PATHS\n')[1],re.M)[0],
            start=re.findall(r'^Startpoint: (.*)',log,re.M)[0],
            end=re.findall(r'^Endpoint: (.*)',log,re.M)[0])
    (w/'ppa.json').write_text(json.dumps(result,indent=2)+'\n')


if __name__=='__main__':
    main()

"""Report normal-operation register timing alongside unmodified reset-inclusive STA."""
import argparse
import json
from pathlib import Path
import re
import subprocess


def measure(work, sta):
    # The CSR stores soft reset in control bit 1. Constrain both polarities
    # of its physical flop. Preserve the original reports for reset analysis.
    mapped = (work/'sta.v').read_text()
    cells = re.findall(r'^  DFF\w* (\w+) \(\n((?:    .*\n)+?)  \);',mapped,re.M)
    matches = [cell for cell,pins in cells if re.search(r'\.Q\(\\[^ ]*ctrl_reg_q \[1\]\)',pins)]
    if len(matches)!=1:
        raise ValueError('identify mapped soft reset Q in '+str(work))
    cell = matches[0]
    constraints = (work/'sta.tcl').read_text().split('check_setup',1)[0]
    (work/'active.tcl').write_text(constraints+f"""set_case_analysis 1 [get_ports rst_n]
set_case_analysis 0 [get_pins {cell}/Q]
set_case_analysis 1 [get_pins {cell}/QN]
report_checks -from [all_registers -clock_pins] -to [all_registers -data_pins] -path_group core -path_delay max -digits 4
exit
""")
    with (work/'active.log').open('w') as stream:
        subprocess.run([sta,'-no_init','-exit','active.tcl'],cwd=work,stdout=stream,
                       stderr=subprocess.STDOUT,check=True)
    report = (work/'active.log').read_text()
    if re.search(r'^(Error:|Warning:)',report,re.M):
        raise ValueError('inspect '+str(work/'active.log'))
    slack = float(re.search(r'([-+\d.]+)\s+slack \(',report)[1])
    return dict(reset_flop=cell,active_reg_slack_ns=slack,active_reg_period_ns=round(1.333-slack,4))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('comparison',type=Path)
    parser.add_argument('--sta',default='sta')
    args = parser.parse_args()
    result = {}
    for mode in ['before','off','on']:
        result[mode] = measure(args.comparison/mode,args.sta)
        print(mode,result[mode],flush=True)
    (args.comparison/'active.json').write_text(json.dumps(result,indent=2)+'\n')

"""Measure worst paths into named register groups on a Stories mapped netlist."""
import argparse
from collections import defaultdict
import json
from pathlib import Path
import re
import subprocess


def groups(path):
    found = defaultdict(list)
    inst = None
    with path.open() as f:
        for line in f:
            if line.startswith('  sg13g2_df'):
                inst = line.split()[1]
            elif line.startswith('  );'):
                inst = None
            elif inst and '.Q(' in line:
                net = line.split('.Q(',1)[1].split(')',1)[0].replace('\\','').replace(' ','')
                name = re.sub(r'\[\d+\]$','',net)
                if '.flash.gen_score_pipeline.partial_q' in name:
                    found['score_partial'].append(inst)
                elif '.flash.prior_acc_q' in name:
                    found['flash_feedback'].append(inst)
                elif '.flash.run_denom_q' in name:
                    found['flash_denom'].append(inst)
                elif '.flash.gen_reuse.' in name and name.endswith('.partial'):
                    found['flash_partial'].append(inst)
                elif name.endswith('.group_q') and '.mac.' in name:
                    found['mac_group'].append(inst)
                elif re.fullmatch(r'sums\[\d+\]',name):
                    found['mac_sum'].append(inst)
                elif re.fullmatch(r'vec\[\d+\]',name):
                    found['vec'].append(inst)
                elif re.fullmatch(r'norm_part\[\d+\]',name):
                    found['norm_part'].append(inst)
                elif name in ('weighted_q','norm_join_q','norm_wb_q','up_q','swish_q','act_product_q','activated_q','history_valid','residual_input_q','square_input_q','square','squares','variance','total_q','key','query','rot_sum_a','rot_sum_b','rot_q16_a','rot_q16_b',
                              'rot_a','rot_b','es','ec','oc','os'):
                    found[name].append(inst)
    for group in ('key','flash_feedback','es'):
        if not found[group]:
            raise ValueError('missing registers for '+group)
    return found


def physical_groups(mapped, target):
    registers = groups(mapped/'isolated.v')
    with target.open('w') as f:
        for name,instances in sorted(registers.items()):
            if name not in ('act_product_q','activated_q','vec','score_partial','flash_feedback','flash_denom','flash_partial','key','query','residual_input_q','square_input_q','square',
                            'squares','variance','mac_group','mac_sum','total_q','weighted_q','norm_part','norm_join_q','norm_wb_q'):
                continue
            if not all(re.fullmatch(r'_\d+_', inst) for inst in instances):
                raise ValueError('unexpected mapped instance name')
            print('set sinks [get_cells {'+' '.join(instances)+'}]',file=f)
            print(f'if {{[llength $sinks]!={len(instances)}}} {{error "missing {name} sinks"}}',file=f)
            print('report_checks -corner ss -to $sinks -path_delay max -group_count 1 '
                  '-digits 4 -fields {slew capacitance fanout} > $w/$stage.'+name+'.rpt',file=f)
        if registers.get('up_q') and registers.get('vec'):
            for group in ('up_q','vec'):
                items=registers[group]
                if not all(re.fullmatch(r'_\d+_', inst) for inst in items):
                    raise ValueError('invalid mapped net '+group)
                print('set '+group+' [get_cells {'+' '.join(items)+'}]',file=f)
                print(f'if {{[llength ${group}]!={len(items)}}} {{error "unresolved {group}"}}',file=f)
            print('puts "ACT_ENDPOINTS [llength $up_q] [llength $vec]"',file=f)
            print('report_checks -corner ss -from $up_q -to $vec -path_delay max '
                  '-digits 5 > $w/$stage.up_to_vec.rpt',file=f)
        if registers.get('history_valid') and registers.get('score_partial'):
            for group in ['history_valid','score_partial']:
                items=registers[group]
                if not all(re.fullmatch(r'_\d+_', inst) for inst in items):
                    raise ValueError('invalid register '+group)
                print('set '+group+' [get_cells {'+' '.join(items)+'}]',file=f)
                print(f'if {{[llength ${group}]!={len(items)}}} {{error "unresolved {group}"}}',file=f)
            print('puts "SCORE_ENDPOINTS [llength $history_valid] [llength $score_partial]"',file=f)
            print('report_checks -corner ss -from $history_valid -to $score_partial '
                  '-path_delay max -digits 5 > $w/$stage.history_to_score.rpt',file=f)
        if 'flash_partial' in registers:
            print('set sources [get_cells {'+' '.join(registers['flash_feedback'])+'}]',file=f)
            print('set sinks [get_cells {'+' '.join(registers['flash_partial'])+'}]',file=f)
            print('report_checks -corner ss -from $sources -to $sinks -path_delay max '
                  '-group_count 1 -digits 4 -fields {slew capacitance fanout} '
                  '> $w/$stage.first_pair.rpt',file=f)


def main(mapped,out,sta):
    out.mkdir(parents=True,exist_ok=False)
    registers = groups(mapped/'isolated.v')
    script = (mapped/'slow_1p08V_125C.tcl').read_text().split('check_setup')[0]
    if 'create_clock -name core -period 20' not in script:
        raise ValueError('unexpected timing constraints')
    for name in ('boundary.v','isolated.v'):
        script = script.replace('read_verilog '+name,'read_verilog {'+str(mapped/name)+'}')
    for name,instances in sorted(registers.items()):
        script += 'set sinks [get_cells {'+' '.join(instances)+'}]\n'
        script += f'if {{[llength $sinks]!={len(instances)}}} {{error "missing {name} sinks"}}\n'
        script += f'report_checks -to $sinks -path_delay max -group_count 1 -digits 4 > {name}.rpt\n'
    if 'flash_partial' in registers:
        script += 'set sources [get_cells {'+' '.join(registers['flash_feedback'])+'}]\n'
        script += 'set sinks [get_cells {'+' '.join(registers['flash_partial'])+'}]\n'
        script += ('report_checks -from $sources -to $sinks -path_delay max '
                   '-group_count 1 -digits 4 > first_pair.rpt\n')
        registers['first_pair'] = registers['flash_partial']
    (out/'groups.tcl').write_text(script+'puts GROUPS_COMPLETE\nexit\n')
    with (out/'sta.log').open('w') as log:
        subprocess.run([sta,'-no_init','-exit','groups.tcl'],cwd=out,stdout=log,
                       stderr=subprocess.STDOUT,check=True)
    log=(out/'sta.log').read_text()
    if 'GROUPS_COMPLETE' not in log or 'Error:' in log:
        raise ValueError('STA failed')
    result={}
    for name,instances in sorted(registers.items()):
        text=(out/(name+'.rpt')).read_text()
        result[name]=dict(registers=len(instances),start=re.search(r'Startpoint: (\S+)',text)[1],
                          end=re.search(r'Endpoint: (\S+)',text)[1],
                          slack_ns=float(re.search(r'([-\d.]+)\s+slack \(',text)[1]))
    (out/'groups.json').write_text(json.dumps(result,indent=2)+'\n')


if __name__ == '__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('mapped',type=Path)
    p.add_argument('out',type=Path)
    p.add_argument('--sta',default='sta')
    p.add_argument('--physical',action='store_true')
    a=p.parse_args()
    if a.physical:
        physical_groups(a.mapped,a.out)
    else:
        main(a.mapped.resolve(),a.out.resolve(),a.sta)

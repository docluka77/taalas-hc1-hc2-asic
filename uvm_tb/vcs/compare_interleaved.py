"""Compare three completed top runs using identical host and per-layer vectors."""
import argparse
import filecmp
import json
import re
from pathlib import Path

from interleaved_results import check
from run import SIM_FAILURE


def compare(roots, name, depth):
    cases = [root/(name+'_interleaved') for root in roots]
    rows = []
    for case in cases:
        check(case, depth)
        log = next(case.glob('*_layer_test_3520/sim.log')).read_text()
        if SIM_FAILURE.search(log) or any(not re.search(r'^UVM_'+level+r'\s*:\s*0$',log,re.M)
                                          for level in ('ERROR','FATAL')):
            raise ValueError('inspect simulator diagnostics in '+str(case))
        rows.append(json.loads((case/'interleave.json').read_text()))
        for file in ['long.hex','samples.hex']+['layer_%02d.hex'%l for l in range(depth)]:
            if not filecmp.cmp(cases[0]/file,case/file,shallow=False):
                raise ValueError('unmatched reference '+str(case/file))
    if [row['interleave'] for row in rows] != [False,False,True]:
        raise ValueError('expected short control, ten-cycle control, then scheduled run')
    short, off, on = rows
    if off['first_latency']-short['first_latency'] != 8*depth or on['first_latency'] != off['first_latency']:
        raise ValueError('unexpected initial pipeline latency')
    if len({row['feedback'] for row in rows}) != 1:
        raise ValueError('traffic modes differ')
    loss = off['retire_span']-short['retire_span']
    if loss <= 0:
        raise ValueError('no measurable control penalty')
    for row in rows:
        row['tokens_per_million_cycles'] = round(1e6*row['tokens']/row['elapsed'],3)
    return dict(short=short,off=off,on=on,
                saved_cycles_per_interval=(off['retire_span']-on['retire_span'])/(on['tokens']-1),
                recovered_fraction=(off['retire_span']-on['retire_span'])/loss,
                throughput_gain=off['elapsed']/on['elapsed']-1)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('short','off','on'):
        parser.add_argument(key,type=Path,help='run directory containing both suite directories')
    args = parser.parse_args()
    print(json.dumps({name:compare([args.short,args.off,args.on],name,depth)
                      for name,depth in [('hc1',4),('reticle',32)]},indent=2))

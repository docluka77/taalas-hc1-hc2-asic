"""Retest the same mapped netlists at a common period, including electrical checks."""
import argparse
import json
from pathlib import Path
import re

from stories_map import run, sha


def retest(w,sta,period):
    info=json.loads((w/'audited.json').read_text())
    for name,key in [('mapped.v','netlist_sha256'),('boundary.v','boundary.v_sha256'),
                     ('isolated.v','isolated.v_sha256')]:
        if sha(w/name)!=info[key]:
            raise ValueError('netlist changed '+name)
    result={'period_ns':period,'timing':{}}
    for corner,old in info['timing'].items():
        script=(w/(corner+'.tcl')).read_text()
        for lib in re.findall(r'read_liberty \{([^}]+)\}',script):
            if sha(Path(lib))!=info['inputs'][Path(lib).name]:
                raise ValueError('library changed '+lib)
        script=script.replace('-period 20 [',f'-period {period} [')
        extra=''.join(f'puts LIMIT_{rule}\nreport_check_types -max_{rule} -violators -digits 4\n'
                      for rule in ('slew','capacitance'))
        script=script.replace('\nexit\n','\n'+extra+'puts DONE\nexit\n')
        path=w/f'period_{period}_{corner}.tcl'
        path.write_text(script)
        run([sta,'-no_init','-exit',path.name],w,path.with_suffix('.log').name)
        log=path.with_suffix('.log').read_text()
        if 'DONE\n' not in log or re.search(r'^Error:|not found, creating black box',log,re.M):
            raise ValueError('STA failed '+corner)
        def slack(section):
            return float(re.search(r'([-+\d.]+)\s+slack \((?:MET|VIOLATED)\)',
                                   log.split(section+'\n',1)[1])[1])
        setup,hold=slack('MAX_PATHS'),slack('MIN_PATHS')
        tns=float(re.search(r'^tns(?: max)?\s+([-+\d.]+)',log,re.M)[1])
        if abs(setup-old['setup_ns']-period+20)>0.001 or abs(hold-old['hold_ns'])>0.001:
            raise ValueError('unexpected path change')
        slew,cap=log.split('LIMIT_slew\n')[1].split('LIMIT_capacitance\n')
        result['timing'][corner]=dict(setup_ns=setup,hold_ns=hold,setup_tns_ns=tns,
            slew_violations=slew.count('(VIOLATED)'),capacitance_violations=cap.count('(VIOLATED)'))
        print(w.name,corner,result['timing'][corner],flush=True)
    (w/f'period_{period}.json').write_text(json.dumps(result,indent=2)+'\n')


if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--sta',default='sta')
    ap.add_argument('--period',type=int,default=32)
    ap.add_argument('builds',type=Path,nargs='+')
    a=ap.parse_args()
    for build in a.builds:
        retest(build.resolve(),a.sta,a.period)

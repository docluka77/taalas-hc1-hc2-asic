"""Verify a single-macro escape pilot. Its loads are not the routed chip."""
from pathlib import Path
import argparse
import json
import re
from check_power import coverage, power, rail
from routed_receipt import spef_sections
from verify import digest


def check(work):
    head,kind,orient,dx,pins,off=(work/'input.log').read_text().split()
    npins={'narrow':114,'wide':82}[kind]
    log=(work/'run.log').read_text()
    counts=[int(n) for n in re.findall(r'DRT-0199\]\s+Number of violations = (\d+)',log)]
    if (head!='PILOT_INPUT' or int(pins)!=npins or not counts or counts[-1]
            or log.count('PILOT_ROUTED 1 0')!=1 or (work/'pilot.rpt').stat().st_size
            or '[ERROR' in log or '[FATAL' in log):
        raise ValueError('incomplete or dirty pilot '+work.name)
    result=dict(macro=kind,orientation=orient,x_shift_nm=int(dx),signals=npins,
                geometric_misses=int(off),offtrack_warnings=log.count('DRT-0418'),
                drc_by_iteration=counts,
                skipped_enclosure_warnings=log.count('DRT-0349'),
                wire_um=int(re.findall(r'^Total wire length = (\d+) um',log,re.M)[-1]),
                def_sha256=digest(work/'pilot.def'))
    if (work/'activity.tsv').exists():
        if (log.count('STORIES_POWER_TERMS 3')!=1 or spef_sections(work/'pilot.spef')!=npins
                or log.count('PILOT_ACTIVITY '+str({'narrow':47,'wide':80}[kind]))!=1):
            raise ValueError('incomplete pilot extraction or activity')
        coverage((work/'annotation.rpt').read_text())
        result.update(dict(power(work/'pilot',1),spef_nets=npins,
                           activity_sha256=digest(work/'activity.tsv'),
                           spef_sha256=digest(work/'pilot.spef')))
        for net in ['VDD','VSS']:
            result[net]=rail(work/'pilot',net,log,1)
    return result


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('work',nargs='+',type=Path)
    args=p.parse_args()
    print(json.dumps([check(work) for work in args.work],indent=2))

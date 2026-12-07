"""Audit unconstrained endpoints on the mapped Stories SRAM wrappers."""
import argparse
import hashlib
import json
from pathlib import Path
import re


def tied_pins(text):
    # Yosys emits the tie cells as scalar nets. Only accept explicitly
    # identifiable constant bits, including high padding of concatenations.
    ties=set(re.findall(r'\.L_(?:LO|HI)\((\w+)\)',text))
    pins=set()
    for instance,ports in re.findall(r'^  RM_IHPSG13_\w+\s+\\(\S+)\s+\(\n(.*?)\n  \);',text,re.M|re.S):
        width=16 if '.narrow.' in instance else 32
        for port,expr in re.findall(r'\.(A_\w+)\(([^)]+)\)',ports):
            size={'A_ADDR':12 if width==16 else 13,'A_BIST_ADDR':12,
                  'A_DIN':width,'A_BIST_DIN':16,'A_BM':16,'A_BIST_BM':16}.get(port,1)
            fields=expr.strip().strip('{}').split(',')
            bit=size-1
            for field in fields:
                field=field.strip()
                if field not in ties:
                    break
                suffix=f'[{bit}]' if size!=1 else ''
                pins.add(instance+'/ram/'+port+suffix)
                bit-=1
    return pins


def audit(w):
    info=json.loads((w/'ppa.json').read_text())
    text=(w/'mapped.v').read_text()
    pins=tied_pins(text)
    if not pins:
        raise ValueError('missing constant pins')
    counts={}
    for corner in info['timing']:
        log=(w/(corner+'.log')).read_text()
        match=re.search(r'Warning: There are (\d+) unconstrained endpoints\.\n((?:  [^\n]+\n)+)',log)
        if not match:
            raise ValueError('missing endpoint coverage report')
        items=set(match[2].split())
        if len(items)!=int(match[1]) or items-pins:
            raise ValueError(f'unresolved endpoints {sorted(items-pins)[:8]}')
        counts[corner]=len(items)
    info['unconstrained_only_tied_macro_pins']=counts
    for name in ('boundary.v','isolated.v'):
        info[name+'_sha256']=hashlib.sha256((w/name).read_bytes()).hexdigest()
    (w/'audited.json').write_text(json.dumps(info,indent=2)+'\n')
    print(w.name,counts)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('builds',type=Path,nargs='+')
    for build in parser.parse_args().builds:
        audit(build)

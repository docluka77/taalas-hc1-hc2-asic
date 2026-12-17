"""Apply one four-site move to the known KV pair. Reject changed fixtures."""
import json,sys
from pathlib import Path

def move(path,clearance):
    info=json.loads(clearance.read_text())
    if info['site_nm']!=480 or 4 not in info['legal_left_sites']:raise ValueError('blocked')
    trace=(path/'trace.tsv').read_text()
    if trace.count('bank1/A_ADDR[0]\tb1_51/A\t')!=1:raise ValueError('wrong pin')
    targets=path/'targets.json'
    cells=json.loads(targets.read_text())
    if cells['cells']['b1_51']!=['sg13g2_buf_1',292800,1175580,'R0']:raise ValueError('wrong source')
    tcl=path/'place.tcl'
    s=tcl.read_text()
    old='set c [$block findInst b1_51]\n$c setOrient R0\n$c setLocation 292800 1175580\n'
    if s.count(old)!=1:raise ValueError('wrong placement')
    cells['cells']['b1_51'][1]=290880
    tcl.write_text(s.replace(old,old.replace('292800','290880')))
    targets.write_text(json.dumps(cells,indent=2))
    (path/'delta.json').write_text(json.dumps(dict(info,dx_nm=-1920,bank=1,pin='A_ADDR[0]'),indent=2))
if __name__=='__main__':move(Path('.'),Path(sys.argv[1]))

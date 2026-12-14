"""Compare VCS traces from build{8,10}/CASE with the verified parent."""
import hashlib
import json
import re
import sys
from pathlib import Path

src=Path(__file__).resolve().parents[2]
base=json.loads((src/'formal/act_writeback/results.json').read_text())
root=Path(sys.argv[1])
def sha(path):
    h=hashlib.sha256()
    with path.open('rb') as f:
        for chunk in iter(lambda:f.read(1048576),b''):
            h.update(chunk)
    return h.hexdigest()

def require(ok,why):
    if not ok:
        raise ValueError(why)

def audit(bits):
    rows={}
    for name in ['smoke','greedy','long','quality']:
        d=root/('build'+bits)/name
        rec=base[bits]['cases'][name]
        log=(d/'sim.log').read_text()
        require('[NEW_UVM_PASS]' in log,name)
        for kind in ('FATAL','ERROR'):
            require(re.findall('^UVM_'+kind+r'\s*:\s*(\d+)\s*$',log,re.M)==['0'],kind)
        token_count=rec['positions']
        extra=int(name=='smoke')
        norm=(token_count+extra)*704+extra*64
        act=(token_count+extra)*860
        for label,count in [('NORM',norm),('ACT',act)]:
            require(re.findall('^'+label+r'_CHECKED (\d+)$',log,re.M)==[str(count)],label)
        digest=sha(d/'events.txt')
        require(digest==rec['events_sha256'],(bits,name,digest))
        rows[name]=dict(positions=token_count,norm_writes=norm,act_writes=act,
                        stage_bits=rec['stage_bits'],logits=rec['logits_checked'],
                        trace_sha256=digest)
    return rows

print(json.dumps(dict(parent='d9fc5a705f175a166ef988fb157de41dcebc52e7',
                      top_sha256=sha(src/'rtl_v3/taalas_stories260k_top.sv'),
                      tb_sha256=sha(src/'uvm_tb/vcs/stories_rtl/tb.sv'),
                      suites={b:audit(b) for b in ('8','10')}),indent=2))

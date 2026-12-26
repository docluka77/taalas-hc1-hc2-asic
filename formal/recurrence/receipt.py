"""Audit complete decoder results with separate block stress and SMT evidence."""
from pathlib import Path
import hashlib
import json
import re
import subprocess
import sys

root=Path(sys.argv[1]).resolve()
repo=Path(__file__).resolve().parents[2]
files=['rtl_v3/taalas_'+s+'.sv' for s in ('stories_sram','flash_decode_attention','stories260k_top')]
files+=['uvm_tb/vcs/stories_rtl/tb.sv']
def log(name):
    return (root/name).read_text()
def require(ok,desc):
    if not ok:
        raise ValueError(desc)
def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()
audit=repo/'formal/norm_writeback/audit.py'
data=json.loads(subprocess.check_output([sys.executable,'-B',str(audit),str(root/'opt14')]))
require(data==json.loads((audit.parent/'results.json').read_text()),'reference trace')
totals={k:sum(case[k] for cases in data['suites'].values() for case in cases.values())
        for k in ('stage_bits','positions','logits','norm_writes','act_writes')}
for f,n in [('tp2run.log',2),('tmore.log',3)]:
    require(log(f).count('Status: PASSED')==n and 'Status: FAILED' not in log(f),f)
for f,row in [('stressout/sim.log','HISTORY_MAC_PASS 327680 8192 8192'),
              ('tb_mac_groups/sim.log','MAC_GROUPS_PASS beats=4096 held=2197'),
              ('tb_flash_reuse/sim.log','FLASH_REUSE_PASS sequences=128 lanes=2048 beats=33894 resets=10'),
              ('digits1/arith.log','WEIGHT_SUM_PASS 327680')]:
    require(row in log(f).splitlines(),row)
require(re.search(r'^DC_COMPLETE$',log('dc14a/dc.log'),re.M),'DC completion')
for name in ('norm.sv','norm_mapped.v','norm.svf'):
    require(sha(root/'fm2out'/name)==sha(root/'dc14a'/name),name)
fm=log('fm2out/fm.log')
require('Verification SUCCEEDED' in fm and '342 Passing compare points' in fm and
        'FM_RESULT 1' in fm.splitlines(),'Formality compare')
print(json.dumps(dict(parent='207f86b0c16caaa40f96d41f96cd3be45bc00ad8',
    host='rgsver',vcs='X-2025.06-SP1',totals=totals,suites=data['suites'],
    inputs={s:sha(repo/s) for s in files},
    norm_dc='X-2025.06-SP4 lsi_10k.db',norm_fm='X-2025.06',norm_points=342,
    norm_mapped_sha256=sha(root/'dc14a/norm_mapped.v'),
    history_cases=327680,weighted_cases=327680,mac_beats_per_width=8192,
    flash_sequences=128,flash_beats=33894,flash_resets=10),indent=2))

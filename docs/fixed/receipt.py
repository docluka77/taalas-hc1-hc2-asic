"""Join the plain-dot oracle, checked simulator lines and routed cone summaries."""
import json
from hashlib import sha256
from pathlib import Path
import re
import sys

root=Path(sys.argv[1])
rec=json.loads((root/'summary.json').read_text())
rec['row12_cones']=json.loads(Path(sys.argv[2]).read_text())
rec['bos_row0']={}
for key in 'qkvo':
    h=(root/(key+'0.dot')).read_text().splitlines()[0][-6:]
    rec['bos_row0'][key]=dict(hex=h,signed=int(h,16)-(int(h[0],16)//8)*2**24)
def digest(name):
    return sha256((root/name).read_bytes()).hexdigest()
terms=[]
for line in (root/'arch5b_hc1_3b6b_cse.sv').read_text().splitlines():
    if 'sub_s1[12]' in line:
        terms.append(len(re.findall(r'm[1357]\[',line)))
assert terms==[9,16,12,9]
rec['example']['group_terms']=terms
rec['testbench_sha256']=digest('tb.sv')
rec['stimuli_sha256']={n:digest(n+'.stim') for n in ('qkv','o')}
rec['scope']='Layer 0, standalone RTL fixtures. Raw integer code dots. No weight scale alignment, attention feedback or model accuracy claim.'
rec['q0_source_check']='Byte equality to archived IHP and ASAP7 arch5b source. No physical run on the other 11 slices.'
rec['runtime']=dict(host_class='remote Linux x86-64 CPU',affinity_logical_cpus=1,
    build_jobs=1,threads=1,virtual_memory_limit_mib=4096,torch='2.4.1+cu121 (CPU only)',numpy='1.24.4',
    python='3.8.8',initial_host=dict(online_logical_cpus=64,available_gib=33,free_disk_gib=706,idle_pct_sample=89),
    reservation='CPU affinity applies only to this study. No exclusive reservation.')
expected=[
    'INPUT edge=0 x34=21 m3=00063',
    'PART edge=1 groups=ffff4,ffe5a,ffbed,00121',
    'OUTPUT edge=2 row12=fffb5c',
    'BASIS column=34 row12=fffff3',
    'FIXED_PASS vectors=332 blocks=14 dots=74368 groups=297472 cycles=355']
def check(p):
    log=Path(p).read_text()
    matches=[line for line in log.splitlines() if line.startswith(('INPUT ','PART ','OUTPUT ','BASIS ','FIXED_PASS '))]
    assert matches==expected and 'Exit status: 0' in log
    return dict(status='PASS',stdout=matches,peak_sim_kib=int(re.search(r'Maximum resident set size \(kbytes\): (\d+)',log)[1]))
rec['results']=dict(verilator_5_018=check(sys.argv[3]),controls='INT8 CSD and INT8 CSE on Q0',
    mixed_blocks=12,mixed_dots=63744,control_dots=10624,all_outputs_24b=74368,
    all_partial_sums_20b=297472,output_comparison_bits=74368*24,partial_comparison_bits=297472*20,
    mixed_output_bits=63744*24,valid_samples=14*355,mismatches=0)
if len(sys.argv)>4:
    rec['results']['vcs_X_2025_06_SP1']=check(sys.argv[4])
else:
    rec['results']['vcs_X_2025_06_SP1']=dict(compile='success',simulation='no result, runtime license unavailable')
print(json.dumps(rec,indent=2))

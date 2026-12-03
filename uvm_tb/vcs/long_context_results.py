"""Require completed hardware transactions at every physical tile."""
import json
import re
import shlex
import subprocess
from pathlib import Path

def check_last_token(case,build,depth,count):
    # Keep the positive oracle immutable and perturb one bit only in the
    # final layer's final RoPE reference. The mathematical oracle is unchanged.
    negative=build/'late_bit_negative'
    negative.mkdir()
    for layer in range(depth):
        name='layer_%02d.hex'%layer
        if layer!=depth-1:
            (negative/name).symlink_to(build/name)
            continue
        records=(build/name).read_text().splitlines()
        fields=records[-1].split()
        assert int(fields[0])==count-1
        fields[2]='%064x'%(int(fields[2],16)^(1<<240))
        records[-1]=' '.join(fields)
        (negative/name).write_text('\n'.join(records)+'\n')
    cmd=shlex.split(case.read_text().splitlines()[0])
    cmd=[('+STAGES='+str(negative)) if arg.startswith('+STAGES=') else arg for arg in cmd]
    with (negative/'sim.log').open('w') as out:
        status=subprocess.run(cmd,cwd=negative,stdout=out,stderr=subprocess.STDOUT,timeout=21600).returncode
    transcript=(negative/'sim.log').read_text()
    if status not in (0,1) or not re.search(r'^UVM_FATAL .*\[LONG_LANE\] layer=%d flash=0 token=%d lane=15 '%(depth-1,count-1),transcript,re.M):
        raise ValueError('late single-bit corruption escaped or failed at an unrelated location')
    (negative/'verdict.txt').write_text('EXPECTED_FAIL LONG_LANE layer=%d token=%d RoPE lane=15 bit=0\n'%(depth-1,count-1))


def check(build,depth):
    logs=list(Path(build).glob('*_layer_test_*/sim.log'))
    if len(logs)!=1: raise ValueError('expected one long-context test')
    log=logs[0].read_text()
    rows=sorted(tuple(map(int,m)) for m in re.findall(r'^LONG_COUNTS (\d+) (\d+) (\d+) (\d+) (\d+) (\d+) (\d+)$',log,re.M))
    count=513
    if '[NEW_UVM_PASS]' not in log or [(l,a,b,c,k) for l,a,b,c,k,_,_ in rows]!=[(l,count,count,count,count*(count+1)//2) for l in range(depth)]:
        raise ValueError('missing layer, token, stage or KV history in '+str(logs[0]))
    (Path(build)/'long-context.json').write_text(json.dumps(dict(tokens=count,layers=depth,per_layer=rows,
        rope_lanes=count*depth*16,flash_lanes=count*depth*64,kv_beats=sum(r[4] for r in rows),
        peak_codes=[max(r[i] for r in rows) for i in (5,6)]),indent=2)+'\n')

    if depth==4:
        check_last_token(logs[0],Path(build).resolve(),depth,count)

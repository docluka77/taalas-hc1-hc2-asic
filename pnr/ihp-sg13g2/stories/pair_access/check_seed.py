"""Check the router's net-order control on the same paired SRAM placement."""
from pathlib import Path
import hashlib
import json
import re
import sys

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from route_capacity import capacity


def check(root):
    rows=[]
    for i in range(3):
        folder=root/('seed'+str(i))
        log=(folder/'run.log').read_text()
        if log.splitlines().count('KV_SEED_TEST_PASS')!=1 or ('KV_ORDER_SEED 1701 CAPACITY_PERTURBATION 0' in log)!=(i!=0):
            raise ValueError('wrong experiment')
        init=capacity(log)
        layers=re.findall(r'^(Metal[1-5]|TopMetal[12])\s+(\d+)\s+\d+\s+[\d.]+%\s+0\s*/\s*0\s*/\s*0\s*$',log,re.M)
        if len(layers)!=7 or {k:int(c) for k,c in layers}!=init:
            raise ValueError('bad capacities or overflow')
        if re.findall(r'^Total\s+(\d+)\s+\d+\s+[\d.]+%\s+0\s*/\s*0\s*/\s*0\s*$',log,re.M)!=[str(sum(init.values()))]:
            raise ValueError('bad total')
        if re.findall(r'GRT-0014\] Routed nets: (\d+)',log)!=['456']:
            raise ValueError('incomplete routing')
        def digest(name):
            data=(folder/name).read_bytes()
            if not data:raise ValueError(name)
            return hashlib.sha256(data).hexdigest()
        rows.append(dict(seed=1701 if i else 0,capacities=init,segments=digest('test.segments'),
                         guide=digest('test.guide'),placement=digest('pdn.odb'),
                         wire_um=int(re.search(r'GRT-0018\] Total wirelength: (\d+) um',log)[1])))
    if rows[0]['capacities']!=rows[1]['capacities'] or rows[1]!=rows[2]:
        raise ValueError('not repeatable on the same grid')
    if rows[0]['placement']!=rows[1]['placement'] or rows[0]['segments']==rows[1]['segments']:
        raise ValueError('placement changed or net order had no measurable effect')
    return rows


if __name__=='__main__':
    print(json.dumps(check(Path(sys.argv[1])),indent=2))


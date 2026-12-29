"""Count structural logic cones on the archived pre-hardening IHP netlist only."""
from collections import Counter
from functools import lru_cache
from pathlib import Path
import hashlib
import json
import re
import sys

p = Path(sys.argv[1])
digest = hashlib.sha256(p.read_bytes()).hexdigest()
assert digest == '44e2f038e8cca16fc472b708709cd46382887e4eb417ba3f01bf46d7c94e8837'
v = p.read_text()
drv, regs = {}, {}
loads=0
for typ, ports in re.findall(r'^\s*sg13g2_(\w+)_\d+ \S+ \((.*?)\);',v,re.S|re.M):
    pins = dict(re.findall(r'\.(\w+)\(([^)]+)\)',ports))
    assert len(pins)==ports.count('.')
    outs = set(pins)&{'X','Y','Q'}
    if not outs and typ in ('buf','inv') and list(pins)==['A'] and pins['A'].startswith('clknet'):
        loads+=1
        continue
    assert len(outs)==1,(typ,pins)
    dest = pins.pop(outs.pop())
    assert dest not in drv and dest not in regs
    if typ=='dfrbpq':
        regs[dest] = pins['D']
    else:
        drv[dest] = (typ,list(pins.values()))
assert len(regs)==2163 and len(regs)+len(drv)+loads==51270,(len(regs),len(drv),loads)

def count(qs):
    leaf, comb = set(), set()
    hist = Counter()
    @lru_cache(None)
    def visit(w):
        if w in regs:
            leaf.add(w)
            return 0
        kind, args = drv[w]
        comb.add(w)
        level = 1 + max(visit(a) for a in args)
        hist[level] += 1
        return level
    depth=max(visit(regs[q]) for q in qs)
    leaves=Counter(w.split('[')[0].strip('\\') for w in leaf)
    groups=Counter(int(re.search(r'\[(\d+)\]',w)[1]) for w in leaf if w.startswith('\\sub_s2_q'))
    assert set(groups).issubset({48,49,50,51})
    return dict(cells=len(comb),levels=depth,cells_by_level=[hist[i] for i in range(1,depth+1)],
                types=dict(sorted(Counter(drv[w][0] for w in comb).items())),
                source_ffs=dict(sorted(leaves.items())),group_bits=[groups[i] for i in range(48,52)])
groups=[[w for w in regs if w.startswith('\\sub_s2_q['+str(48+i)+'] ')] for i in range(4)]
assert all(groups)
bits=[i for i in range(24) if 'out_q['+str(288+i)+']' in regs]
out=lambda i:'out_q['+str(288+i)+']'
assert bits==list(range(22))+[23]
for i in (310,311):
    assert f'assign out_vec_o[{i}] = out_q[311];' in v
tail_root=regs[out(11)]
def unbuf(w):
    while w in drv and drv[w][0]=='buf':
        w=drv[w][1][0]
    return w
enable,n,h=drv[tail_root][1]
assert unbuf(enable)=='v_s2_q' and {unbuf(q) for q in drv[h][1]}=={'v_s2_q',out(11)}
assert [drv[q][0] for q in drv[n][1]]==['a21oi','nand2']
assert '.A1('+enable+'),' in v and '.A2('+n+'),' in v
assert re.search(r'\.A1\('+enable+r'\),\s*\.A2\('+n+r'\),\s*\.Y\('+tail_root+r'\),\s*\.B1\('+h+r'\)',v)
tail=dict(gate=drv[tail_root][0],data=drv[n][0],hold=drv[h][0],enable=unbuf(enable),
          data_inputs=[drv[q][0] for q in drv[n][1]],feedback=out(11))
rec=dict(tail=tail,output_alias={'310':311,'311':311},unconnected_clock_loads=loads,netlist_sha256=digest,row=12,stage='pre-hardening routed IHP SG13G2',
         scope='Union of all combinational fan-ins to the selected D pins, including self-hold, control and buffers. Stop at every Q. Count each cell once per cone. No delay model.',
         sub_s2_group_ffs=list(map(len,groups)),sub_s2_groups=[count(g) for g in groups],
         sub_s2_all=count(sum(groups,[])),output_ff_bits=bits,
         out_all=count([out(i) for i in bits]),out_individual={i:count([out(i)]) for i in bits})
for i in rec['sub_s2_groups']+[rec['sub_s2_all'],rec['out_all'],rec['out_individual'][11]]:
    print(i['cells'],i['levels'],i['source_ffs'],i['group_bits'])
print(bits)
Path('cones.json').write_text(json.dumps(rec,indent=2)+'\n')

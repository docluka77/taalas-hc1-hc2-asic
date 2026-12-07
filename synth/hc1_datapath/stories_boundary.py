"""Isolate mixed-library slew boundaries with real non-inverting SG13G2 cells."""
from collections import Counter
import re

from kv_ingress_path import ihp_sram_pins

BUF='sg13g2_buf_2'
DELAY='sg13g2_dlygate4sd3_1'


def wrapper(view,delay_count):
    shell=ihp_sram_pins(view).replace('(* blackbox *) ','',1)
    name=view.stem
    declaration=shell.split('endmodule')[0].replace('module '+name,'module isolated_'+name)
    wires=[]
    pins=[]
    counts=Counter()
    for direction,msb,port in re.findall(r'(input|output)\s+(?:\[(\d+):0\]\s*)?(A_\w+)',declaration):
        if port not in ('A_ADDR','A_DIN','A_DOUT','A_MEN','A_WEN','A_REN'):
            pins.append(f'.{port}({port})')
            continue
        width=int(msb)+1 if msb else 1
        bus=port+'_internal'
        wires.append(f'wire [{width-1}:0] {bus};')
        pins.append(f'.{port}({bus})')
        stages=delay_count if port=='A_DIN' else (0 if direction=='output' else 2)
        chain=[DELAY]*stages+[BUF]
        for i in range(width):
            ext=f'{port}[{i}]' if msb else port
            src,dst=ext,f'{bus}[{i}]'
            if direction=='output':
                src,dst=dst,src
            for j,cell in enumerate(chain):
                n=f'boundary_{port}_{i}_{j}'
                net=dst if j==len(chain)-1 else n+'_out'
                if net!=dst:
                    wires.append(f'wire {net};')
                wires.append(f'{cell} {n} (.A({src}),.X({net}));')
                counts[cell]+=1
                src=net
    if len(pins)!=declaration.count('input ')+declaration.count('output '):
        raise ValueError('unrecognized macro port')
    return declaration+'\n'.join(wires)+'\n'+name+' ram ('+', '.join(pins)+');\nendmodule\n',counts


def reset_tree(raw):
    # The mapped top has scalar reset sinks. Distribute them over balanced
    # non-inverting levels, each with at most 16 loads including the root.
    tag='stories_reset_tree_'
    if tag in raw or raw.count('endmodule')!=1:
        raise ValueError('unexpected mapped top')
    pattern=r'(\.\w+\()rst_n(\))'
    n=len(re.findall(pattern,raw))
    if not n:
        raise ValueError('missing reset loads')
    sizes=[(n+15)//16]
    while sizes[-1]>16:
        sizes.append((sizes[-1]+15)//16)
    tree=[]
    parent={}
    level=['rst_n']
    for size in reversed(sizes):
        children=[]
        for i in range(size):
            dst=tag+str(len(parent))
            src=level[i%len(level)]
            tree.extend([f'  wire {dst};',f'  {BUF} {dst}_buf (.A({src}), .X({dst}));'])
            parent[dst]=src
            children.append(dst)
        level=children
    sinks=iter(level[i//16] for i in range(n))
    body=re.sub(pattern,lambda m:m[1]+next(sinks)+m[2],raw)
    # Collapse every inserted identity back to its driver. Require exact
    # recovery of every original connection and check the fanout bound.
    loads=Counter(parent.values())
    def collapse(match):
        src=match[0]
        loads[src]+=1
        while src in parent:
            src=parent[src]
        return src
    if re.sub(tag+r'\d+',collapse,body)!=raw or max(loads.values())>16:
        raise ValueError('reset connectivity or load count changed')
    pos=body.index(';')+1
    return body[:pos]+'\n'+'\n'.join(tree)+body[pos:],len(tree)//2


def isolate(w,v,lib,macros,delay_count):
    raw=(w/'mapped.v').read_text()
    counts=Counter()
    modules=[]
    for name,instances in macros.items():
        module,cells=wrapper(v/(name+'.v'),delay_count)
        modules.append(module)
        raw,n=re.subn(r'(?m)^  '+re.escape(name)+r' ', '  isolated_'+name+' ',raw)
        if n!=instances:
            raise ValueError('macro count mismatch')
        counts.update({k:v*instances for k,v in cells.items()})
    raw,reset_cells=reset_tree(raw)
    counts[BUF]+=reset_cells
    (w/'boundary.v').write_text('\n'.join(modules))
    (w/'isolated.v').write_text(raw)
    text=lib.read_text()
    area=0.
    for cell,n in counts.items():
        entry=text.split('cell ('+cell+') {',1)[1].split('\n  }',1)[0]
        if 'function : "A"' not in entry:
            raise ValueError('boundary cell is not an identity')
        area+=n*float(re.search(r'area\s*:\s*([.\d]+)',entry)[1])
    return dict(counts),area

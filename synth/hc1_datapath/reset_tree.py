"""Build bounded Nangate45 buffer trees on mapped reset nets and check timing.

Input is the single, flattened, named-pin netlist emitted by scheduler.py.
Use only noninverting buffers. Check every edited sink against its original
driver after resolving the added tree. Clock distribution is left to CTS.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess

PIN = re.compile(r'^(    \.([A-Za-z0-9_]+)\()([^()]+)(\),?\s*)$')
SCALAR_PORT = re.compile(r'^  output ([^;]+);$')
ALIAS = re.compile(r'^(  assign )([^=]+?)(\s+=\s+)([^;]+)(;\s*)$')
NET = re.compile(r'^(?:\\\S+|[A-Za-z_$][\w$]*)(?:\s+\[\d+\])?$')
CELL = re.compile(r'^  ([A-Z][A-Z0-9_]+)\s+\S+\s+\($')


def is_sink(match, cell):
    pin = match[2]
    if pin in {'Q','QN','Z','ZN','CO','G','P','CK'}:
        return False
    # S is the sum output on an adder and an input on a mux.
    return pin != 'S' or not cell.startswith(('FA_','HA_'))


def distribute(source, dest, limit, release_buffers=0, root_release_buffers=0):
    counts = Counter()
    reset = set()
    outputs = set()
    aliases = {}
    with source.open() as f:
        for line in f:
            port=SCALAR_PORT.match(line)
            if port and NET.fullmatch(port[1].strip()):
                outputs.add(port[1].strip())
            alias=ALIAS.match(line)
            if alias:
                lhs,rhs=alias[2].strip(),alias[4].strip()
                if NET.fullmatch(lhs) and NET.fullmatch(rhs):
                    aliases[lhs]=rhs

    def canonical(net):
        visited=set()
        while net in aliases:
            if net in visited:
                raise ValueError('cyclic scalar assignment '+net)
            visited.add(net)
            net=aliases[net]
        return net

    cell = ""
    with source.open() as f:
        for line in f:
            instance = CELL.match(line)
            if instance:
                cell = instance[1]
            m = PIN.match(line)
            if not m or not is_sink(m,cell):
                continue
            net=canonical(m[3].strip())
            counts[net]+=1
            if m[2] in ('RN','SN'):
                reset.add(net)
    cut_ports={port:canonical(port) for port in outputs if port in aliases}
    for net in cut_ports.values():
        if net in reset:
            counts[net]+=1
    if not reset:
        raise ValueError('no mapped reset loads')
    trees={net:n for net,n in counts.items() if net in reset and n>limit}
    parents={}
    leaves={}
    depth={}
    root_release=canonical(r'\u_reset_domains.release_q [2]')
    if root_release_buffers and root_release not in trees:
        raise ValueError('identify the buffered release domain for the host queues')
    for net,n in trees.items():
        nodes=[net]
        levels=0
        if net==root_release:
            for _ in range(root_release_buffers):
                child='reset_branch_%d'%len(parents)
                parents[child]=nodes[0]
                nodes=[child]
                levels+=1
        while len(nodes)*limit<n:
            levels+=1
            needed=(n+limit-1)//limit
            while needed>len(nodes)*limit:
                needed=(needed+limit-1)//limit
            nxt=[]
            for i in range(needed):
                child='reset_branch_%d'%len(parents)
                parents[child]=nodes[i//limit]
                nxt.append(child)
            nodes=nxt
        leaves[net]=nodes
        depth[net]=levels
    release_cells=set()
    if release_buffers:
        request=canonical(r'\u_reset_domains.request_n')
        if request not in reset or request in trees:
            raise ValueError('identify the low-fanout soft-reset synchronizer input')
        trees[request]=counts[request]
        parent=request
        for _ in range(release_buffers):
            child='reset_branch_%d'%len(parents)
            parents[child]=parent
            release_cells.add(child)
            parent=child
        leaves[request]=[parent]
        depth[request]=release_buffers
    used=Counter()
    loads=Counter(parents.values())
    inserted=False
    with source.open() as src,dest.open('w') as out:
        for line in src:
            if 'reset_branch_' in line:
                raise ValueError('net name collision')
            if not inserted and CELL.match(line):
                for child in parents:
                    print('  wire '+child+';',file=out)
                for child,parent in parents.items():
                    kind='BUF_X1' if child in release_cells else 'BUF_X4'
                    print('  %s buf_%s (.A(%s ), .Z(%s));'%(kind,child,parent,child),file=out)
                inserted=True
            instance=CELL.match(line)
            if instance:
                cell=instance[1]
            m=PIN.match(line)
            alias=ALIAS.match(line)
            net=None
            if m and is_sink(m,cell):
                net=canonical(m[3].strip())
            elif alias and alias[2].strip() in cut_ports:
                net=cut_ports[alias[2].strip()]
            if net in trees:
                leaf=leaves[net][used[net]//limit]
                used[net]+=1
                loads[leaf]+=1
                root=leaf
                while root in parents:
                    root=parents[root]
                if root!=net:
                    raise ValueError('reset connectivity mismatch')
                if m:
                    line=m[1]+leaf+m[4]
                else:
                    line=alias[1]+alias[2]+alias[3]+leaf+alias[5]
            out.write(line)
    if not inserted or dict(used)!=trees or max(loads.values())>limit:
        raise ValueError('incomplete mapping')
    return dict(buffers=len(parents),original_pin_loads=trees,levels=depth,
                release_buffers=len(release_cells), root_release_buffers=root_release_buffers,
                buffered_macro_ports=sum(net in trees for net in cut_ports.values()),
                max_tree_cell_pin_fanout=max(loads.values()))


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('work',type=Path)
    p.add_argument('--sta',default='sta')
    p.add_argument('--limit',type=int,default=12,choices=range(4,33))
    p.add_argument('--release-buffers',type=int,default=0,choices=range(0,9),
                   help='optional minimum-delay buffers at the software reset request')
    p.add_argument('--root-release-buffers',type=int,default=0,choices=range(0,5),
                   help='optional additional delay on the host-queue reset tree')
    a=p.parse_args()
    w=a.work.resolve()
    info=distribute(w/'sta.v',w/'tree.v',a.limit,a.release_buffers,a.root_release_buffers)
    script=(w/'sta.tcl').read_text().replace('read_verilog sta.v','read_verilog tree.v')
    script=script.replace('setup.log','tree_setup.log').replace('reg.log','tree_reg.log')
    script=script.replace('exit\n','''report_checks -path_delay min -digits 4 > tree_min.log
exit
''')
    (w/'tree.tcl').write_text(script)
    with (w/'tree.log').open('w') as log:
        subprocess.run([a.sta,'-no_init','-exit','tree.tcl'],cwd=w,stdout=log,stderr=subprocess.STDOUT,check=True)
    report=(w/'tree.log').read_text()
    if re.search(r'^(Error:|Warning:)',report,re.M):
        raise ValueError('inspect tree.log')
    lib=Path(re.search(r'^read_liberty (.+)',script,re.M)[1]).read_text()
    def cell_area(name):
        return float(re.search(fr'cell\s*\({name}\)\s*\{{.*?\barea\s*:\s*([0-9.]+)',lib,re.S)[1])
    info['added_area_um2']=round(cell_area('BUF_X4')*(info['buffers']-info['release_buffers'])
                                 +cell_area('BUF_X1')*info['release_buffers'],3)
    info['worst_max_slack_ns']=float(re.search(r'^worst slack(?: max)?\s+([-+.\d]+)',report,re.M)[1])
    info['reg_slack_ns']=float(re.search(r'([-+.\d]+)\s+slack \(',(w/'tree_reg.log').read_text())[1])
    info['min_slack_by_group_ns']=[float(x) for x in re.findall(r'([-+.\d]+)\s+slack \(',(w/'tree_min.log').read_text())]
    (w/'tree.json').write_text(json.dumps(info,indent=2)+'\n')
    print(info)


if __name__=='__main__':
    main()

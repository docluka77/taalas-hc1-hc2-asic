"""Local VCS timing views only. Original SDF, Verilog and vendor library are read-only."""
import json
import re
import sys
from pathlib import Path
from collections import Counter


def check(cond, why):
    if not cond:
        raise ValueError(why)


def cell_model(source):
    # The library models removal as hold. A combined timing check is required
    # to represent the signed limits and to use the delayed data/reference pins.
    check(source.count('`timescale 1ns/1ps') == 1, "Unexpected timescale")
    source = source.replace('`timescale 1ns/1ps','`timescale 1ns/100fs')
    a = source.index('module DFFASRHQNx1_ASAP7_75t_R ')
    b = source.index('endmodule', a)
    cell = source[a:b]
    for signal, cond in [('RESETN', 'adacond1'), ('SETN', 'adacond4')]:
        for guard in [' &&& ' + cond, '']:
            pin = 'posedge ' + signal + guard
            clock = 'posedge CLK' + guard
            rec = f'$recovery ({pin}, {clock}, 0, notifier);'
            rem = f'$hold ({clock}, {pin}, 0, notifier);'
            check(cell.count(rec) == cell.count(rem) == 1, 'Unexpected reset model')
            pair = f'$recrem ({pin}, {clock}, 0, 0, notifier,,, delayed_{signal}, delayed_CLK);'
            cell = cell.replace(rec, pair).replace(rem, '')
        # Keep the original conditional negative pulse checks. Add exactly
        # the positive pulse check emitted by the installed STA SDF writer.
        cell = cell.replace('endspecify', f'  $width (posedge {signal}, 0, 0, notifier);\n\tendspecify')
    # Negative recovery constraints can require a different CLK offset
    # from the data setup/hold checks. Isolate the checker's time reference,
    # retain both original conditional guards and notify the parent UDP.
    pairs = re.findall(r'\$recrem [^;]+;', cell)
    check(len(pairs) == 4, "RECREM inventory")
    cell = re.sub(r'\$recrem [^;]+;', '', cell)
    cell = cell.replace('reg notifier;', '''reg notifier;
    wire async_event;
    mb_async_checks guard_async(CLK, D, RESETN, SETN, async_event);
    always @(async_event) begin
        notifier = (notifier === 1'b0);
        $fatal(1, "RECOVERY_REMOVAL_EVENT %m");
    end''')
    monitor = '''
module mb_async_checks(input CLK, D, RESETN, SETN, output reg notifier);
    wire delayed_CLK, delayed_RESETN, delayed_SETN;
    wire adacond1 = D & SETN;
    wire adacond4 = ~D & RESETN;
    specify
''' + '\n'.join(pairs) + '''
    endspecify
endmodule
'''
    return source[:a] + cell + source[b:] + monitor



def pair_limits(m):
    entries = m[0].splitlines()
    limits = {}
    for row in entries[1:-1]:
        k, events, delay = re.fullmatch(r'\s*\((\w+) (.+) (\([^()]+\))\)', row).groups()
        check((k,events) not in limits, 'Duplicate check')
        limits[k,events] = delay
    rows = [entries[0]]
    for k, events in limits:
        if k in ('REMOVAL','HOLD'):
            continue
        end = limits[k,events]
        if k in ('RECOVERY','SETUP'):
            tag, other = ('RECREM','REMOVAL') if k == 'RECOVERY' else ('SETUPHOLD','HOLD')
            end += ' ' + limits[other,events]
        else:
            check(k == 'WIDTH','Unsupported check '+k)
            tag = k
        rows.append(f'    ({tag} {events} {end})')
    check(len(limits) == 20 and len(rows) == 13, 'Incomplete DFF checks')
    return '\n'.join(rows+[entries[-1]])


def adapt(raw, netlist, lib):
    # Give each external load its own receiving input. This prevents VCS
    # from falling back to one shared DEVICE delay on multi-load output nets.
    header, body = netlist.split(');',1)
    declarations = re.findall(r'(?m)^ output (\[[0-9]+:0\] )?(\w+);',body)
    outputs = set()
    for width,name in declarations:
        header = re.sub(r'\b'+name+r'\b', '.'+name+'(sense_'+name+')', header)
        body = body.replace(' output '+width+name+';', ' output '+width+'sense_'+name+';\n wire '+width+name+';')
        outputs.update([name+'['+str(i)+']' for i in range(1+int(width.split(':')[0][1:]))] if width else [name])
    check(len(outputs) == 115, 'Wrong port set')
    aliases = dict(re.findall(r'(?m)^ assign (\S+) = (\S+);',body))
    receivers = []
    def load(m):
        source, dst = m.groups()
        if '/' in dst:
            return m[0]
        check(dst in outputs, 'Unrecognized or duplicate load '+dst)
        outputs.remove(dst)
        inst, pin = source.split('/')
        wire = aliases.get(dst, dst)
        found = re.search(r'\s'+re.escape(inst)+r'\s*\(([^;]+)\);', body)
        check(found and f'.{pin}({wire})' in found[1], 'Unexpected output driver '+source+' -> '+wire)
        name = 'terminal_'+str(len(receivers))
        receivers.append(f' mb_terminal {name} (.I({wire}), .O(sense_{dst}));')
        return f'(INTERCONNECT {source} {name}/I '
    sdf = re.sub(r'\(INTERCONNECT (\S+) (\S+) ',load,raw)
    check(not outputs,'Missing output arc')
    sdf, nff = re.subn(r'(?ms)^  \(TIMINGCHECK\n.*?^  \)$',pair_limits,sdf)
    check(nff == netlist.count('DFFASRHQNx1_ASAP7_75t_R '), 'DFF inventory')
    # Move each RECREM limit pair to a monitor of the very same post-MIPD
    # pins. Only paths change. The values and COND guards remain byte-exact.
    monitors = []
    def detach(m):
        inst, block = m.group(1), m.group(2)
        lines = re.findall(r'(?m)^    \(RECREM .+$',block)
        check(len(lines)==4, 'Missing recovery/removal checks')
        monitors.append(' (CELL\n  (CELLTYPE "mb_async_checks")\n  (INSTANCE '+inst+
                        '/guard_async)\n  (TIMINGCHECK\n'+'\n'.join(lines)+'\n  )\n )\n')
        return m[0].replace(block, re.sub(r'(?m)^    \(RECREM .+\n','',block))
    sdf,nmon = re.subn(r'(?ms)^  \(CELLTYPE "DFFASRHQNx1_ASAP7_75t_R"\)\n  \(INSTANCE (\S+)\)\n(.*?^  \(TIMINGCHECK\n.*?^  \)$)',detach,sdf)
    check(nff == nmon, 'Missing guard instance')
    sdf = sdf.rstrip()[:-1] + ''.join(monitors) + ')\n'
    triplets = r'\([-+\d.]*:[-+\d.]*:[-+\d.]*\)'
    check(Counter(re.findall(triplets,raw)) == Counter(re.findall(triplets,sdf)), 'Limit drift')
    check(raw.count('(INTERCONNECT ') == sdf.count('(INTERCONNECT '),'Interconnect drift')
    # Make the unused CTS outputs explicit, without introducing loads.
    body = re.sub(r'(?m)^( \w+ clkload\d+ \(\.A\([^;]+\))\);', r'\1, .Y());',body)
    body = body.replace('endmodule','\n'.join(receivers)+'\nendmodule')
    Path('dut.v').write_text(header+');'+body+'\nmodule mb_terminal(input I, output O); buf(O,I); endmodule\n')
    Path('timing.v').write_text(cell_model(lib))
    Path('vcs.sdf').write_text(sdf)
    Path('mapping.json').write_text(json.dumps(dict(output_receivers=len(receivers), flops=nff,
        interconnect=sdf.count('(INTERCONNECT '), original_limits=20*nff,
        recrem=sdf.count('(RECREM '),setuphold=sdf.count('(SETUPHOLD '),width=sdf.count('(WIDTH '),
        triplets_unchanged=True),indent=2)+'\n')


if __name__ == '__main__':
    adapt(*(Path(p).read_text() for p in sys.argv[1:]))

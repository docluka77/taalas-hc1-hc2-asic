"""Write a pin-activity VCD using checked HC1 K/V histories and queries."""
import argparse
from pathlib import Path


SIGNALS = {'!':(1,'clk'),'"':(1,'rst_n'),'#':(1,'start_seq_i'),'$':(1,'kv_valid_i'),
           '%':(1,'kv_last_i'),'&':(256,'q'),"'":(128,'k_byte'),'(':(128,'v_byte')}


def pack_bytes(word):
    result=0
    vector=int(word,16)
    for lane in range(16):
        code=(vector>>(16*lane))&65535
        if ((code>>11) not in (0,31)) or code&15:
            raise ValueError('expected sign-extended INT8 shifted by four')
        result|=((code>>4)&255)<<(8*lane)
    return result


def write_vcd(source,out,positions,period_ps,activity_tcl=None):
    rows=[]
    with source.open() as stream:
        for line in stream:
            fields=line.split()
            if len(fields)!=10 or int(fields[0])!=len(rows):
                raise ValueError('invalid single-slot long reference')
            rows.append([int(fields[2],16),pack_bytes(fields[5]),pack_bytes(fields[6])])
            if len(rows)==positions: break
    if len(rows)!=positions:
        raise ValueError('not enough verified positions')
    cycle=0
    levels={ident:0 for ident in SIGNALS}
    counts={ident:[0]*entry[0] for ident,entry in SIGNALS.items()}
    high={ident:[0]*entry[0] for ident,entry in SIGNALS.items()}
    print('$timescale 1 ps $end\n$scope module hc1_flash_path $end',file=out)
    for ident,(width,name) in SIGNALS.items():
        suffix=f' [{width-1}:0]' if width>1 else ''
        print(f'$var wire {width} {ident} {name}{suffix} $end',file=out)
    print('$upscope $end\n$enddefinitions $end\n#0\n$dumpvars',file=out)
    for ident,(width,_) in SIGNALS.items():
        print('0'+ident if width==1 else f'b0 {ident}',file=out)
    print('$end',file=out)
    def edge(reset,start,valid,last,q,k,v):
        nonlocal cycle
        cycle+=1
        print(f'#{(cycle-1)*period_ps+period_ps//2}',file=out)
        for ident,value in zip(list(SIGNALS)[1:],(reset,start,valid,last,q,k,v)):
            if activity_tcl:
                change=levels[ident]^value
                for bit in range(SIGNALS[ident][0]):
                    counts[ident][bit]+=bool(change&(1<<bit))
                    high[ident][bit]+=bool(value&(1<<bit))
            if levels[ident]!=value:
                levels[ident]=value
                print(f'{value}{ident}' if SIGNALS[ident][0]==1 else f'b{value:b} {ident}',file=out)
        print(f"1!\n#{cycle*period_ps}\n0!",file=out)
    for _ in range(3): edge(0,0,0,0,0,0,0)
    for position,(q,_,_) in enumerate(rows):
        for i,(_,k,v) in enumerate(rows[:position+1]):
            edge(1,int(i==0),1,int(i==position),q,k,v)
        # Model only the Flash drain window between contexts. Hold the
        # pins at their prior values during this idle interval.
        _,k,v=rows[position]
        for _ in range(10): edge(1,0,0,0,q,k,v)
    if activity_tcl:
        with activity_tcl.open('x') as tcl:
            pin_count=0
            for ident,(width,name) in SIGNALS.items():
                if name=='clk': continue
                for bit in range(width):
                    pin=name if width==1 else f'{name}[{bit}]'
                    activity=counts[ident][bit]/cycle
                    duty=high[ident][bit]/cycle
                    print(f'set port [get_ports {{{pin}}}]',file=tcl)
                    print(f'if {{[llength $port] != 1}} {{error "unmatched pin {pin}"}}',file=tcl)
                    print(f'set_power_activity -input_ports $port -activity {activity:.10f} -duty {duty:.10f}',file=tcl)
                    pin_count+=1
            print(f'puts "ACTIVITY_TRACE pins={pin_count} cycles={cycle}"',file=tcl)
    print(f'{positions} sequences, {positions*(positions+1)//2} K/V beats, {cycle} cycles')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('input',type=Path)
    parser.add_argument('vcd',type=Path)
    parser.add_argument('--positions',type=int,default=64,choices=range(1,514))
    parser.add_argument('--period-ps',type=int,default=5000)
    parser.add_argument('--activity-tcl',type=Path)
    args=parser.parse_args()
    with args.vcd.open('x') as output:
        write_vcd(args.input,output,args.positions,args.period_ps,args.activity_tcl)

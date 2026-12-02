from pathlib import Path
import math
import random
import struct
import sys


def pack(values, width):
    mask = (1 << width) - 1
    return sum((int(x) & mask) << (i * width) for i, x in enumerate(values))



def e2m1(code):
    mag=(0.0,0.5,1.0,1.5,2.0,3.0,4.0,6.0)[code & 7]
    return -mag if code & 8 else mag


def fpbits(v):
    try:
        return int.from_bytes(struct.pack(">f",v),"big")
    except OverflowError:
        return 0xff800000 if v<0 else 0x7f800000


def transactions():
    rng=random.Random(50932)
    for group in range(8192):
        ax, base=divmod(group,32)
        a=[rng.randrange(16) for _ in range(32)]
        if group%41==0:
            a=[7]*32
        weights=[]; exps=[]; dots=[]; combined=[]; fp=[]; flags=[]
        for lane in range(8):
            wx=base*8+lane
            w=[rng.randrange(16) for _ in a]
            if group%41==0:
                w=[[7]*32,[15]*32,[7,15]*16,[0]*32][lane%4]
            dot=sum(e2m1(x)*e2m1(y) for x,y in zip(a,w))
            invalid=(ax==255 or wx==255)
            weights.extend(w); exps.append(wx); dots.append(int(4*dot))
            combined.append(ax+wx-256); flags.append(int(invalid))
            fp.append(0x7fc00000 if invalid else fpbits(math.ldexp(dot,ax+wx-254)))
        yield (1,pack(a,4),ax,pack(weights,4),pack(exps,8)),(1,pack(dots,16),pack(combined,10),pack(fp,32),pack(flags,1))


if __name__=="__main__":
    pending=[(0,0,0,0,0)]*2
    idle=(0,0,0,0,0)
    with (Path(sys.argv[1])/"vectors.txt").open("w") as f:
        def tick(stim, expected):
            row=stim+pending.pop(0)
            pending.append(expected)
            print(*(format(v,"x") for v in row),file=f)
        for i,(stim,expected) in enumerate(transactions()):
            if i%17==0:
                tick(idle,idle)
            tick(stim,expected)
        tick(idle,idle)
        tick(idle,idle)

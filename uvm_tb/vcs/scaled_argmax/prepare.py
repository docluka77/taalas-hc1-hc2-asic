"""Cycle oracle with unbounded Python products and first-index tie breaking."""
import random
import sys
from pathlib import Path

rng = random.Random(8500)
with (Path(sys.argv[1])/'rank.txt').open('w') as out:
    pending = None

    def beat(reset=1, valid=0, first=0, last=0, dot=0, scale=0, expected=None):
        global pending
        if not reset:
            pending = None
        print(reset,valid,first,last,dot,scale,int(pending is not None),*(pending or (0,0)),file=out)
        pending = expected

    def frame(rows, bubbles=False):
        products = [dot*scale for dot,scale in rows]
        score = max(products)
        for i,(dot,scale) in enumerate(rows):
            if bubbles and rng.randrange(4)==0:
                beat(first=1,last=1,dot=-1,scale=65535)
            last = i==len(rows)-1
            beat(1,1,int(i==0),int(last),dot,scale,(products.index(score),score) if last else None)

    beat(reset=0)
    frame([(2**31-1,65535)])
    beat(reset=0)  # cancel a pending result
    frame([(-2**31,65535)])
    frame([(2**31-1,65535)])
    frame([(-2,3),(-1,6),(-10,1)])
    frame([(99,0),(-1,1),(0,123)])
    frame([(20,1),(19,2)])
    beat(1,1,1,0,999,65535)
    beat(reset=0)  # abandon an incomplete frame
    for _ in range(256):
        frame([(rng.randrange(-2**31,2**31),rng.randrange(65536))
               for _ in range(rng.randrange(1,128))],True)
    frame([(-1,1)]*128255+[(1,1)])
    beat()
    beat()

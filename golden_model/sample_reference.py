"""Derive output tokens from independent last-layer vectors (first lane wins ties)."""
import argparse
from pathlib import Path
from hc1_layer_reference import norm, signed

def write_samples(layers, depth, reticle, output):
    positions = [0]*8
    with output.open('w') as out:
        for record in layers.read_text().splitlines():
            _, slot, index, *fields = record.split()
            slot = int(slot)
            if int(index) != depth-1:
                continue
            packed = int(fields[-2], 16)
            scores = norm([signed(packed >> (16*i),16) for i in range(16)])
            winner = max(range(16),key=scores.__getitem__)
            token = (((slot if reticle else 0)<<16) | ((scores[winner]&4095)<<4) | winner)^256
            print('%05x %d'%(token,positions[slot]),file=out)
            positions[slot] += 1

if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('layers',type=Path)
    p.add_argument('output',type=Path)
    p.add_argument('--depth',type=int,required=True)
    p.add_argument('--reticle',action='store_true')
    a=p.parse_args()
    write_samples(a.layers,a.depth,a.reticle,a.output)

"""Test two-beat rows, padded tails, resets, signed extremes and arbitrary gaps."""
from pathlib import Path
import random
import sys

rng = random.Random(8501)
rows = {}
answers = {}
cycle = 0


def packed(values):
    return bytes(x & 255 for x in reversed(values)).hex()


def beat(rst=1,valid=0,x=None,w=None,scale=0):
    global cycle
    if not rst:
        rows.clear()
        answers.clear()
    print(rst,valid,packed(x or [0]*16),packed(w or [0]*16),scale,
          int(cycle in rows),rows.pop(cycle,0),int(cycle in answers),
          *answers.pop(cycle,(0,0)),file=out)
    cycle += 1


def frame(index,stop=6):
    def vector():
        if index==0:
            return [-128]*23+[0]*9
        return [rng.randrange(-128,128) for _ in range(23)]+[0]*9
    x = vector()
    scores = []
    for row in range(3):
        w = vector()
        for j in range(2):
            if row*2+j==stop:
                return
            if index>2:
                for _ in range(rng.randrange(3)):
                    beat()
            scale = 65535 if index==0 else rng.randrange(65536)
            if j:
                dot = sum(a*b for a,b in zip(x,w))
                rows[cycle+1] = dot
                scores.append(dot*scale)
                if row==2:
                    answers[cycle+3] = scores.index(max(scores)),max(scores)
            beat(1,1,x[j*16:j*16+16],w[j*16:j*16+16],scale)


with (Path(sys.argv[1])/"stream.txt").open("w") as out:
    beat(0)
    frame(0,3)
    beat(0)
    frame(1)
    beat(0)
    for i in range(128):
        frame(i)
    for _ in range(4):
        beat()
    assert not rows and not answers

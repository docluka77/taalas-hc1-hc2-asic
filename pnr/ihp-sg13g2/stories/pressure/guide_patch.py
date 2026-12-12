"""Move only matched M2 guide boxes and both bend vias. Fail on ambiguity."""
from collections import Counter
from itertools import zip_longest
from pathlib import Path
import sys


def changes(a, b):
    boxes = Counter()
    length = vias = spans = 0
    for old, new in zip_longest(a, b):
        if old is None or new is None:
            raise ValueError("file length mismatch")
        if old == new:
            if b" " not in old and old not in (b"(\n", b")\n"):
                name = old
            continue
        if old.replace(b" Metal2", b" Metal4") != new:
            raise ValueError("unrelated change")
        x, y, lo, X, Y, hi = old.split()
        x, y, X, Y = map(int, (x, y, X, Y))
        if x!=X or any(i%6300!=3150 for i in (x, y, Y)):
            raise ValueError("off-grid span")
        if y==Y and {lo,hi}=={b"Metal2",b"Metal3"}:
            vias += 1
        elif y!=Y and lo==hi==b"Metal2":
            spans += 1
            length += abs(y-Y)
        else:
            raise ValueError("not a two-layer promotion")
        box = f"{x-3150} {min(y,Y)-3150} {x+3150} {max(y,Y)+3150} Metal2\n".encode()
        boxes[name,box] += 1
    if not spans or vias!=2*spans or any(n!=1 for n in boxes.values()):
        raise ValueError("ambiguous guide mapping")
    print("nets",len({n for n,_ in boxes}),"spans",spans,"dbu",length,"vias",vias)
    return boxes


def patch(boxes, source, target):
    todo = set(boxes)
    touched = {n for n,_ in boxes}
    active = False
    for line in source:
        if b" " not in line and line not in (b"(\n", b")\n"):
            active = line in touched
            name = line
        if active and (name,line) in boxes:
            todo.remove((name,line))
            line = line.replace(b" Metal2", b" Metal4")
        target.write(line)
    if todo:
        raise ValueError(f"unmatched boxes {len(todo)}")


if __name__=="__main__":
    original, candidate, guide, output = map(Path,sys.argv[1:])
    with original.open("rb") as a,candidate.open("rb") as b:
        boxes = changes(a,b)
    with guide.open("rb") as src,output.open("xb") as dst:
        patch(boxes,src,dst)

"""Compare a full guide roundtrip, allowing box reordering inside a net."""
from itertools import zip_longest
import sys


def nets(stream):
    for name in stream:
        if stream.readline() != b"(\n":
            raise ValueError(name)
        boxes = []
        for line in stream:
            if line == b")\n":
                break
            boxes.append(line)
        else:
            raise ValueError("unterminated net")
        yield name, sorted(boxes)


def check(before, after):
    n = boxes = 0
    for a, b in zip_longest(nets(before), nets(after)):
        if a != b:
            raise ValueError((n, a and a[0], b and b[0]))
        n += 1
        boxes += len(a[1])
    if not boxes:
        raise ValueError("empty result")
    print("matched", n, "nets", boxes, "boxes")


if __name__ == "__main__":
    with open(sys.argv[1], "rb") as src, open(sys.argv[2], "rb") as dst:
        check(src, dst)

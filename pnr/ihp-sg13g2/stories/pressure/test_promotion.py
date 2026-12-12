"""Directed checks for the layer selector and roundtrip guard."""
from io import BytesIO
from pathlib import Path
import subprocess
import sys
from check_guides import check


def route(k, layer, extra=""):
    return (f"n{k}\n(\n3150 3150 Metal3 3150 3150 {layer}\n"
            f"3150 3150 {layer} 3150 15750 {layer}\n"
            f"3150 15750 {layer} 3150 15750 Metal3\n{extra})\n")


def run(binary, root, count, other=0, extra="", selected=0):
    original = "".join(route(k, "Metal2", extra) for k in range(count))
    more = "".join(route(k+count, "Metal4") for k in range(other))
    (root / "in").write_text(original + more)
    subprocess.run([binary, "bins", "in", "out"], cwd=root, check=True,
                   stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    expected = "".join(route(k, "Metal4" if k < selected else "Metal2", extra)
                       for k in range(count)) + more
    if (root / "out").read_text() != expected:
        raise RuntimeError((count, other, extra, selected))


if __name__ == "__main__":
    binary = Path(sys.argv[1]).resolve(strict=True)
    root = Path(sys.argv[2]).resolve()
    root.mkdir()
    (root / "bins").write_text("0 0\n")
    run(binary, root, 7)
    run(binary, root, 8, selected=1)
    run(binary, root, 9, selected=2)
    run(binary, root, 9, 8)
    run(binary, root, 8, 7)
    run(binary, root, 9, 7, selected=1)
    for a,b in [(1,2), (2,3), (3,4)]:
        run(binary, root, 9, extra=f"3150 9450 Metal{a} 3150 9450 Metal{b}\n")
    (root / "bins").write_text("16 16\n")
    run(binary, root, 8)
    box = b"0 0 6300 6300 Metal2\n"
    def sample(data):
        return BytesIO(b"wire\n(\n" + data + b")\n")
    for changed in [box + box, box.replace(b"Metal2", b"Metal4"), b""]:
        try:
            check(sample(box), sample(changed))
        except ValueError:
            continue
        raise RuntimeError("changed guide accepted")
    print("10 routing cases and 3 guide mutations passed")

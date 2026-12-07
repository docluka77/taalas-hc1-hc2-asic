"""Reject altered, duplicated and missing events in a known passing short trace."""
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

from check import check


def main(root):
    source = root/"01_bench_test_8200"/"events.txt"
    if check(source)["layer_vectors_checked"]!=480:
        raise ValueError("expected the single-user 8/8 case")
    original = source.read_text()
    with TemporaryDirectory(dir=root) as tmp:
        path = Path(tmp)/"events.txt"
        for kind in ("L","A","I","R","H"):
            line = next(s for s in original.splitlines() if s.startswith(kind+" "))
            prefix,value = line.rsplit(" ",1)
            bad = prefix+" "+format(int(value,16)^1,"x")
            for label,replacement in (("flip",bad+"\n"),("duplicate",(line+"\n")*2),("remove","")):
                path.write_text(original.replace(line+"\n",replacement,1))
                try:
                    check(path)
                except ValueError:
                    continue
                raise RuntimeError(f"undetected {kind} {label}")
    print("15 trace mutations rejected")


if __name__=="__main__":
    main(Path(sys.argv[1]))

"""Mutate copies of small receipts. No original simulation artifacts are changed."""
import argparse
import json
from pathlib import Path
import tempfile

from partition_audit import audit, progress


def rejected(fn):
    try:
        fn()
    except ValueError:
        return
    raise AssertionError("corruption escaped the partition auditor")


def check(src):
    good = audit(src,4)
    assert good["state"]=="VERIFIED" and good["retired_tokens"]==256
    rejected(lambda: audit(src))
    depth = good["depth"]
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        build = root/src.name
        case = build/"case"
        case.mkdir(parents=True)
        (build/"link.hex").write_text("4\n")
        (root/"kv_mode.json").write_bytes((src.parent/"kv_mode.json").read_bytes())
        log = case/"sim.log"
        text = next(src.glob("*/sim.log")).read_text()
        log.write_text(text)
        table = root/"results.tsv"
        table.write_text("")
        assert audit(build,4)["state"]=="INCOMPLETE"
        row = f"suite\tverdict\tlog\n{build.name}\tPASS\t{log}\n"
        table.write_text(row)
        assert audit(build,4)["state"]=="INCOMPLETE"
        receipt = build/f"partition{depth}_receipt.json"
        receipt.write_bytes((src/receipt.name).read_bytes())
        assert audit(build,4)==good
        rc = root/"exit"
        assert audit(build,4,exit_file=rc)["state"]=="INCOMPLETE"
        rc.write_text("1\n")
        rejected(lambda: audit(build,4,exit_file=rc))
        rc.write_text("0\n")
        assert audit(build,4,exit_file=rc)==good
        for old,new in [("kv_pairs=640","kv_pairs=639"),("KV_CADENCE layer=1 ","KV_CADENCE layer=0 "),
                        ("PARTITION_LAYER layer=1 ","PARTITION_LAYER layer=0 "),("beats=640","beats=638"),
                        ("RETIRE_LATENCY","REMOVED"),("pipeline=1","pipeline=0"),
                        ("[NEW_UVM_PASS]","[STALE]"),("PARTITION_PASS","REMOVED")]:
            assert old in text
            log.write_text(text.replace(old,new,1))
            rejected(lambda: audit(build,4))
        log.write_text(text+"\nUVM_FATAL @ 999: reporter [TEST] fail\n")
        rejected(lambda: audit(build,4))
        log.write_text(text)
        table.write_text(row.replace(str(log),str(src/"stale"/"sim.log")))
        rejected(lambda: audit(build,4))
        table.write_text(row)
        partial=json.loads(receipt.read_text())
        partial["retired_tokens"]-=1
        receipt.write_text(json.dumps(partial))
        rejected(lambda: audit(build,4))
    print(depth,"PASS, short runs cannot certify 1024 positions, rejected 12 invalid outcomes")


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("builds",nargs="+",type=Path)
    first = "PARTITION_PROGRESS tokens=4096 positions_per_user=64 cycles=418732\n"
    assert progress(first,1024)==(4096,418732)
    rejected(lambda: progress(first+first,1024))
    rejected(lambda: progress(first,4))
    rejected(lambda: progress(first.replace("4096","8192"),1024))
    for path in parser.parse_args().builds:
        check(path.resolve(strict=True))

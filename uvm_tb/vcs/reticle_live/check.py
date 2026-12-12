"""Independently count every SRAM read expected from the live trace."""
from pathlib import Path
import json
import re
import sys


def audit(build):
    short = build.name == "reticle_live_short"
    depth, layer = (20,31) if short else (700,16)
    trace = [(63,p,0) for p in range(depth)] + [(s,0,0) for s in range(63)]
    trace += [(63,depth,1),(0,1,0),(63,depth+1,2),(1,1,0),(63,0,0)]
    trace += [(s,1+int(s<2),0) for s in range(63)] + [(63,1,0)]
    records = [line.split() for line in (build/"ded.hex").read_text().splitlines()]
    if any(len(r)!=69 for r in records) or [(int(r[0]),int(r[1]),int(r[4])) for r in records]!=trace:
        raise ValueError("Input sequence differs from the live contract")
    log, = build.glob("*_kv_ded_test_*/sim.log")
    content = log.read_text()
    events = re.findall(r"^LIVE_PROGRESS retired=(\d+) slot=(\d+) pos=(\d+) ded=(\d+)$",content,re.M)
    expected=[(i,s,p,int(bool(bad))) for i,(s,p,bad) in enumerate(trace,1)
              if i%32==0 or i in (depth+63,len(trace)) or bad]
    if [tuple(map(int,e)) for e in events]!=expected:
        raise ValueError("Missing or incorrect token checkpoint")
    base = depth*(depth+1)//2+198
    counts = [base+(depth+1 if l<=layer else 0)+(depth+2 if l<layer else 0)
              for l in range(32)]
    rows = re.findall(r"^KV_CADENCE layer=(\d+) reads=(\d+) beats=(\d+)$",content,re.M)
    if sorted(tuple(map(int,row)) for row in rows)!=[(i,n,n) for i,n in enumerate(counts)]:
        raise ValueError("Incorrect per-layer SRAM reads or Flash beats")
    tag = (f"[NEW_UVM_PASS] layers=32 fault_layer={layer} value_bank={int(not short)} "
           f"retired={len(trace)} ded_tokens=2 recovered=2")
    if content.count(tag)!=1 or any(not re.search(r"^UVM_"+k+r"\s*:\s*0\s*$",content,re.M)
                                    for k in ("FATAL","ERROR")):
        raise ValueError("Invalid simulator result")
    metrics = dict(depth=depth,retired=len(trace),ded=2,layer_events=len(trace)*32,
                   peer_results=128,reads=sum(counts),by_layer=counts)
    (build/"live_audit.json").write_text(json.dumps(metrics,indent=2)+"\n")
    print("LIVE_AUDIT",depth,len(trace),sum(counts))


if __name__=="__main__":
    audit(Path(sys.argv[1]))

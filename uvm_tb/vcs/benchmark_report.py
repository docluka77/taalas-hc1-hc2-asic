"""Collect compact benchmark evidence. Requires completed, passing suite manifests."""
import argparse
import csv
import hashlib
import json
import re
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent


def require(ok, message):
    if not ok:
        raise ValueError(message)


def read(path):
    return json.loads(path.read_text())


def suite(run, name):
    with (run/"results.tsv").open() as report:
        rows = [r for r in csv.DictReader(report, delimiter="\t") if r["suite"]==name]
    tests = [line.split("\t") for line in (HERE/name/"tests.tsv").read_text().splitlines()
             if line and not line.startswith("#")]
    require(len(rows)==len(tests), f"incomplete {name}")
    logs = []
    for i,(r,t) in enumerate(zip(rows,tests),1):
        want = "EXPECTED_FAIL" if "EXPECTED_FAIL" in t[3:] else "PASS"
        require([r["test"],r["seed"],r["verdict"]]==[t[0],t[1],want], f"failed {name} {i}")
        log = (run/name/f"{i:02d}_{t[0]}_{t[1]}"/"sim.log").read_text()
        if want=="PASS":
            require("[NEW_UVM_PASS]" in log and all(re.search(r"^UVM_"+k+r"\s*:\s*0\s*$",log,re.M)
                    for k in ("ERROR","FATAL")), f"bad transcript {name} {i}")
            logs.append(log)
    return logs


def prefix(a,b):
    return next((i for i,(x,y) in enumerate(zip(a,b)) if x!=y),min(len(a),len(b)))


def quality(root):
    out = {}
    base = None
    deltas = {}
    sample = np.random.default_rng(8203).integers(0,32,size=(20000,32))
    for folder in ("int3","mixed36","mixed36_mse","mixed36_head6","int6","int8_head"):
        result = read(root/folder/"result.json")
        log = (root/folder/"sim.log").read_text()
        require("[NEW_UVM_PASS]" in log and all(re.search(r"^UVM_"+k+r"\s*:\s*0\s*$",log,re.M)
                for k in ("ERROR","FATAL")), f"failed model simulation {folder}")
        require(f"outputs={result['dots']} attention={result['attention_groups']}" in log,
                "model coverage mismatch")
        v = result["validation"].copy()
        require(result["weight_mode"]==("int8" if folder=="int8_head" else folder), "weight mode")
        require((v["stories"],v["positions"])==(32,1536), "need 48 targets in every story")
        signature = [result["checkpoint_sha"],result["tokenizer_sha"],v["file_sha256"],
                     v["float_next_token_correct"],v["float_perplexity"],
                     [g["float_ids"] for g in result["generation"]]]
        if base is None:
            base = signature
        require(base==signature, "reference or data changed")
        delta = np.asarray(v.pop("story_delta_nll"))
        deltas[folder] = delta
        ratio = v["rtl_perplexity"]/v["float_perplexity"]
        require(delta.shape==(32,) and np.isclose(np.exp(delta.mean()/48),ratio), "paired NLL")
        v["ppl_ratio_ci95"] = np.percentile(np.exp(delta[sample].mean(axis=1)/48),[2.5,97.5]).tolist()
        v["greedy_common_prefix"] = [prefix(g["float_ids"],g["rtl_ids"]) for g in result["generation"]]
        v["generated_lengths"] = [[len(g["float_ids"]),len(g["rtl_ids"])] for g in result["generation"]]
        for k in ("dots","attention_groups","matrices","rtl_head_decisions","scale_rounding_changes"):
            if k in result:
                v[k] = result[k]
        out[folder] = v
    for name in ("int8_head","mixed36_head6"):
        require(out[name].get("rtl_head_decisions",0)>0, "missing hardware decisions")
    comparisons = {}
    for new,old in (("mixed36_mse","mixed36"),("mixed36_head6","mixed36_mse"),("int6","mixed36_head6")):
        paired = deltas[new]-deltas[old]
        comparisons[new+"_over_"+old] = dict(
            ratio=float(np.exp(paired.mean()/48)),
            ci95=np.percentile(np.exp(paired[sample].mean(axis=1)/48),[2.5,97.5]).tolist(),
            stories_lower_nll=int((paired<0).sum()))
    return dict(checkpoint_sha256=base[0],tokenizer_sha256=base[1],modes=out,paired=comparisons)


def projection(run):
    from llama_projection.prepare import shapes
    log, = suite(run,"llama_projection")
    records = re.findall(r"^PROJECTION name=(\w+) rows=(\d+) width=(\d+) cycles=(\d+) drain=(\d+) id=(\d+) score=(-?\d+)$",log,re.M)
    require(len(records)==len(shapes), "missing matrices")
    out = []
    for (name,*numbers),shape in zip(records,shapes):
        rows,width,cycles,drain,token,score = map(int,numbers)
        require((name,rows,width)==shape and cycles*16==rows*width and drain==(3 if name=="classifier" else 2) and 0<=token<rows,
                "matrix dimensions, cycles or index")
        out.append(dict(name=name,rows=rows,width=width,beats=cycles,drain=drain,winner=token,score=score))
    four, = suite(run.parent/"four","vocab_four")
    match = re.search(r"FOUR rows=128256 width=4096 cycles=(\d+) drain=(\d+) id=(\d+) score=(-?\d+)",four)
    require(match is not None, "missing four-bank measurement")
    cycles,drain,token,score = map(int,match.groups())
    require(cycles*4==out[-1]["beats"] and drain==5 and
            (token,score)==(out[-1]["winner"],out[-1]["score"]), "banked classifier mismatch")
    return dict(matrices=out,four_bank=dict(beats=cycles,drain=drain,winner=token,score=score))


def hc2(run):
    rows = []
    for log in suite(run,"hc2_host_replay"):
        mode,accepted,delivered,crc,replay = re.search(
            r"mode=(\w+) accepted=(\d+) delivered=(\d+) good=\d+ crc=(\d+) replay=(\d+)",log).groups()
        frames,first,span = map(int,re.search(
            r"HC2_LINK_TIMING frames=(\d+) first_latency_cycles=(\d+) retirement_span_cycles=(\d+)",log).groups())
        require(int(accepted)==int(delivered)==frames==288 and crc==replay, "HC2 count")
        rows.append(dict(mode=mode,frames=frames,crc=int(crc),replays=int(replay),first_cycles=first,span_cycles=span))
    scale, = suite(run,"hc2_mx_scale_space")
    require("blocks=8192 lane_results=65536" in scale, "scale sweep")
    return dict(link=rows,scale_lane_results=65536)


def reticle(run,name):
    import sys
    sys.path.insert(0,str(HERE/"reticle_bench"))
    from check import check, check_manifest
    suite(run,name)
    directory = run/name
    traces = sorted(directory.glob("*/events.txt"))
    rows = [check(p) for p in traces]
    check_manifest(directory,traces,rows)
    for path,row in zip(traces,rows):
        row["trace_sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
    return rows


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("root",type=Path)
    p.add_argument("section",choices=("quality","projection","hc2","sweep","reticle","rank"))
    args = p.parse_args()
    root = args.root
    if args.section=="quality":
        data = quality(root)
    elif args.section=="projection":
        data = projection(root/"projection")
    elif args.section=="hc2":
        data = hc2(root/"hc2")
    elif args.section=="rank":
        log, = suite(root/"rank","scaled_argmax")
        cycles,frames = map(int,re.search(r"RANK cycles=(\d+) frames=(\d+)",log).groups())
        stream, = suite(root/"vocab","vocab_stream")
        beats,count = map(int,re.search(r"VOCAB cycles=(\d+) frames=(\d+)",stream).groups())
        data = dict(cycles=cycles,frames=frames,stream_cycles=beats,stream_frames=count)
    else:
        data = reticle(root/args.section,"reticle_sweep" if args.section=="sweep" else "reticle_bench")
    print(json.dumps(data,indent=2,allow_nan=False))


if __name__=="__main__":
    main()

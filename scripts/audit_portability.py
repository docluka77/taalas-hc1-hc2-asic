#!/usr/bin/env python3
"""Read-only check of the current tracked checkout. No external modules or network."""
import collections
import hashlib
import json
import os
from pathlib import Path
import posixpath
import re
import subprocess
import sys
from urllib.parse import unquote, urlsplit
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
# Scan paths even inside Yosys symbol names and command-line fields.
HOST_PATH = re.compile(
    rb"(?i)/(?:home|nfs|users|scratch|cluster|root|mnt)/|[a-z]:\\+users\\+"
    rb"|\b(?:node\d{2,}|ict-eda-\d+|gpu0\d)\b"
)
SECRET = re.compile(
    rb"(?i)-----BEGIN (?:[A-Z ]+ )?PRIVATE KEY-----|(?:gh[pousr]_|github_pat_|hf_)[a-z0-9_]{22,}"
    rb"|(?:sk|xox[baprs])-[a-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|(?:https?|ssh)://[^/\s]+:[^/\s]+@"
    rb"|(?:LM_|SNPSLMD_|CDS_)LICENSE_FILE\s*=\s*['\"]?(?:\d+@|/)"
    rb"|(?:password|passwd|auth_token|api_key|access_key|secret_key|client_secret)\s*[=:]\s*['\"][^\s'\"]{5,}"
)
FORBIDDEN = re.compile(
    r"(?i)(?:^|/)(?:simv[^/]*|[^/]*\.(?:ndm|vdb)|csrc|\.env(?!\.example$)(?:\..*)?)(?:/|$)"
    r"|\.(?:lib|lef|db|gds|gdsii|ndm|odb|spef|sdf|vcd|vpd|fsdb|fst|vdb|safetensors|bin|pt|pth|ckpt|onnx"
    r"|gguf|weights|ddc|svf|sldb|pkl|npz|npy|hex|tar|zip|pack|lic|pem|p12)(?:\.(?:gz|bz2|xz|zip))?$"
)
ROM = re.compile(r"compiler/generated/taalas_compiled_rom_(?:llama31_8b|qwen25_coder_05b|qwen25_coder_7b|smollm2_135m)_hc[12]\.hex")
CDN = re.compile(r"https://cdn\.jsdelivr\.net/gh/docluka77/taalas-hc1-hc2-asic@([0-9a-f]{40})/(docs/figures/[a-z]+\.svg)")


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)


def check():
    paths = set(git("ls-files", "-z").decode().split("\0")) - {""}
    dirs = {str(p) for f in paths for p in Path(f).parents}
    errors = []
    counts = collections.Counter(tracked=len(paths))
    docs = {}
    figures = set()
    pins = set()
    available = set()

    def require(ok, path, reason):
        if not ok:
            errors.append(f"{path} ({reason})")

    for f in sorted(paths):
        p = ROOT / f
        if not p.is_file() or p.is_symlink() or ROOT not in p.resolve().parents:
            errors.append(f"{f} (missing file or symlink)")
            continue
        data = p.read_bytes()
        if ROM.fullmatch(f):
            require(data.isascii() and re.fullmatch(rb"[\da-fA-F\s]+", data), f, "unexpected ROM contents")
            counts["legacy_rom"] += 1
        else:
            require(not FORBIDDEN.search(f), f, "restricted file type")
        require(not HOST_PATH.search(data), f, "host path or node ID")
        require(not SECRET.search(data), f, "credential pattern")
        if f.endswith(".json"):
            json.loads(data)
            counts["json"] += 1
        if f.endswith(".md"):
            docs[f] = data.decode("utf-8")
        if f.startswith("docs/figures/") and f.endswith((".drawio", ".svg")):
            ET.fromstring(data)
            counts["drawings"] += 1
        if re.fullmatch(r"synth/(?:ys_v3/)?[^/]+\.ys", f):
            counts["synthesis"] += 1
            for token in data.decode().replace(";", " ").split():
                if token.endswith((".sv", ".v", ".lib")):
                    require(not token.startswith("/") and ".." not in token.split("/"), f, "nonportable input")
                if token.endswith(".sv"):
                    require(token in paths, f, "missing RTL source")
        if f.startswith("compiler/generated/") and f.endswith(".sv"):
            init = re.search(rb'ROM_INIT_FILE\s*=\s*"([^"]+)"', data)
            require(init and init[1].decode() == f[:-3] + "_hc1.hex" and init[1].decode() in paths, f, "ROM_INIT_FILE")
            counts["rom_sv"] += 1

    counts["markdown"] = len(docs)
    for f, body in docs.items():
        body = re.sub(r"(?ms)^ {0,3}(\x60{3}|~~~)[^\n]*\n.*?^ {0,3}\1[^\n]*$", "", body)
        targets = re.findall(r'\]\(([^\s)]+(?:\([^)]*\)[^\s)]*)*)(?:\s+"[^"]*")?\)', body)
        targets += re.findall(r"(?m)^ {0,3}\[[^\]]+\]:\s*<?([^<>\s]+)>?", body)
        targets += re.findall(r'''(?i)<(?:img|a)\b[^>]*\b(?:src|href)=["']([^"']+)["']''', body)
        for target in targets:
            cdn = CDN.fullmatch(target)
            if cdn:
                sha, filename = cdn.groups()
                pins.add(sha)
                figures.add(filename)
                require(filename in paths and posixpath.relpath(filename, posixpath.dirname(f) or ".") in targets,
                        f, "missing local figure link")
                continue
            u = urlsplit(target.strip("<>"))
            if u.scheme or u.netloc:
                continue
            path = unquote(u.path)
            dst = posixpath.normpath(posixpath.join(posixpath.dirname(f), path)) if path else f
            counts["links"] += 1
            require(dst in paths or dst in dirs, f, "missing relative link " + dst)
            if u.fragment and dst in docs:
                counts["anchors"] += 1
                headings = re.findall(r"(?m)^#{1,6}\s+([^\n]+)", docs[dst])
                ids = {re.sub(r"[^\w -]", "", h.strip().lower()).replace(" ", "-") for h in headings}
                require(unquote(u.fragment) in ids or 'id="' + u.fragment + '"' in docs[dst], f, "heading link")

    counts["figures"] = len(figures)
    require(figures == {f for f in paths if re.fullmatch(r"docs/figures/\w+\.svg", f)}, "figures", "embed set")
    for sha in pins:
        if subprocess.call(["git", "cat-file", "-e", sha + "^{commit}"], cwd=ROOT, stderr=subprocess.DEVNULL):
            print("Pinned artwork unavailable in shallow history:", sha, file=sys.stderr)
            counts["unavailable_pins"] += 1
            if git("rev-parse", "--is-shallow-repository").strip() != b"true":
                errors.append("missing pinned commit " + sha)
        else:
            available.add(sha)
    for f, body in docs.items():
        for sha, name in CDN.findall(body):
            if sha in available:
                require(git("show", sha + ":" + name) == (ROOT / name).read_bytes(), f, "stale figure " + name)
                counts["verified_pins"] += 1
    def offsets(pattern, source):
        pairs = re.findall(pattern, (ROOT / source).read_text(encoding="utf-8"))
        require(len(pairs) == 35, source, "register count")
        return {name: int(val, 16) for name, val in pairs}
    rtl = offsets(r"localparam\s+logic\s+\[7:0\]\s+CSR_(\w+)\s*=\s*8'h([0-9a-fA-F]+)",
                  "rtl_v3/taalas_stories260k_soc_top.sv")
    hdr = offsets(r"#define\s+TAALAS_REG_(\w+)\s+\(0x([0-9A-Fa-f]+)U\)", "sw/taalas_regs.h")
    regs = json.loads((ROOT / "sw/taalas_csr_map.json").read_bytes())["registers"]
    csr = {v["name"]: int(v["offset"], 16) for v in regs}
    require(len(regs) == len(csr) == len(set(csr.values())) == 35 and csr == hdr == rtl, "sw", "CSR mismatch")
    counts["csr"] = len(csr)
    print(json.dumps(dict(counts), sort_keys=True))
    if errors:
        raise SystemExit("\n".join(errors))
    print("PORTABILITY_CHECK_PASS")


if __name__ == "__main__":
    check()

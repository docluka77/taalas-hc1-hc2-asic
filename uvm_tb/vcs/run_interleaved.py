"""Build matched eight-user runs without editing the working RTL or manifests."""
import argparse
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
VCS = Path('uvm_tb/vcs')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--positions', type=int, default=513)
    parser.add_argument('--feedback', action='store_true', help='wait for each slot to retire and feed its actual sample back')
    parser.add_argument('--serial-front', action='store_true')
    parser.add_argument('--short-control', action='store_true',
                        help='disable preview and substitute only the historical two-cycle Flash')
    args = parser.parse_args()
    if not 1 <= args.positions <= 513:
        parser.error('positions must be in 1..513')
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    src = out/'src'
    suites = ['hc1_interleaved','reticle_interleaved']

    def copy(path):
        target = src/path
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ROOT/path, target)

    for directory in [VCS, Path('golden_model')]:
        for path in (ROOT/directory).glob('*.py'):
            copy(path.relative_to(ROOT))
    copy('uvm_tb/long_context_probe.svh')
    for name, depth in zip(suites, [4,32]):
        suite = VCS/name
        for file in ['sources.f','check.py','prepare.args','tests.tsv','timeout.txt','top.txt']:
            copy(suite/file)
        manifest = src/suite/'sources.f'
        for line in manifest.read_text().splitlines():
            if line and not line.startswith(('+','#')):
                copy(line)
        if args.serial_front or args.short_control:
            manifest.write_text('+define+SERIAL_FRONT\n'+manifest.read_text())
        (src/suite/'prepare.args').write_text('uvm_tb/vcs/long_context_vectors.py %d 8 %d%s\n'
                                             % (depth,args.positions,' feedback' if args.feedback else ''))
        tests = src/suite/'tests.tsv'
        traffic = '+TRIALS=%d ' % (8*args.positions)
        if args.feedback:
            traffic += '+SLOT_FEEDBACK '
        tests.write_text(tests.read_text().splitlines()[0].replace('+TRIALS=520 ', traffic)+'\n')
    if args.short_control:
        flash = 'rtl_v3/taalas_flash_decode_attention.sv'
        rev = 'a1d121eabfc1a9bf355f5170c958733a8b388ec6'
        historical = subprocess.check_output(['git','show',rev+':'+flash],cwd=ROOT)
        anchor = b"    parameter int DATA_W    = 16\n"
        if historical.count(anchor) != 1:
            raise ValueError("unexpected historical Flash parameter list")
        # The current tile always supplies this parameter. The historical
        # implementation already isolates operands at every invalid cycle.
        compat = anchor.rstrip(b"\n") + b",\n    parameter bit ISOLATE_SCORE_INPUTS = 1'b1\n"
        (src/flash).write_bytes(historical.replace(anchor, compat))
    subprocess.run([sys.executable,'-B',str(src/VCS/'run.py'),*suites,'--out',str(out/'run')],
                   cwd=src,check=True)


if __name__ == '__main__':
    main()

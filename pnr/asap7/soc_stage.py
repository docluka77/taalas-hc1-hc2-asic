"""Run a single real mapped SoC OpenROAD stage in a fresh working directory."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import time
from synth_soc import TOP, SRAM, FLOW, GATE, ABC_SHA, DFF_SHA, digest, require, source_hashes, write

# predecessor, PVT, input artifacts, output artifacts
STAGES = {
    'floorplan': ('map', 'ss', ['mapped.v'], ['floorplan_pdn.odb']),
    'gpl': ('floorplan', 'ss', ['floorplan_pdn.odb'], ['gpl.odb']),
    'cts': ('gpl', 'ss', ['gpl.odb'], ['placed_cts.odb', 'cts.rpt']),
    'grt': ('cts', 'ff', ['placed_cts.odb'], ['grt.odb', 'route.guide', 'route.segments']),
    'drt': ('grt', 'ss', ['grt.odb', 'route.guide'], ['routed.odb', 'routed.v', 'drc.rpt']),
}
for corner in ('ss', 'tt', 'ff'):
    STAGES['sta_'+corner] = ('grt', corner, ['grt.odb', 'route.segments'],
                             ['max.rpt', 'min.rpt', 'ram_hold.rpt'])


def physical_inputs():
    return {name: digest(FLOW/name) for name in (
        'soc.sdc', 'soc_macros.tsv', 'stories_corners.tcl', 'soc_floorplan.tcl',
        'soc_pdn.tcl', 'stories_stage.tcl')}


def upstream(stage, path):
    parent, _, inputs, _ = STAGES[stage]
    require(path.is_absolute() and path.resolve() == path, 'Use a canonical input directory')
    meta = path / ('synthesis.json' if parent == 'map' else 'stage.json')
    require(meta.resolve() == meta and meta.is_file(), 'Missing upstream receipt')
    info = json.loads(meta.read_text())
    require(info['top'] == TOP, 'Wrong top')
    if parent == 'map':
        require(info['stage'] == 'mapped' and info['mode'] == 'map' and info['macros'] == SRAM, 'No SoC mapping')
        require(info['source_sha256'] == source_hashes(), 'Stale RTL or mapping recipe')
        require(info['abc_sha256'] == ABC_SHA and info['dff_sha256'] == DFF_SHA, 'Wrong mapping')
        require(info['types'].get(GATE) == 1 and all(info['types'].get(k) == n for k, n in SRAM.items()),
                'Expected one ICG and the 77 RAMs')
        expected = {'mapped.v': info['netlist_sha256']}
    else:
        require(info['stage'] == parent and info['completed'], 'Invalid prior stage')
        require(info['physical_inputs'] == physical_inputs(), 'Implementation inputs changed')
        expected = info['output_sha256']
    hashes = {}
    for name in inputs:
        src = path / name
        require(src.resolve() == src and src.is_file() and src.stat().st_size, name)
        hashes[name] = digest(src)
        require(hashes[name] == expected[name], 'Upstream file drift ' + name)
    return hashes


def run(stage, path):
    require(not any(Path.cwd().glob('*.odb')) and not Path('openroad.log').exists(), 'Use fresh directory')
    config = physical_inputs()
    hashes = upstream(stage, path)
    _, corner, _, outputs = STAGES[stage]
    env = dict(os.environ, STORIES_MODE='soc', STORIES_STAGE=stage, STORIES_CORNER=corner,
               STORIES_FLOW=str(FLOW), STORIES_INPUT=str(path), SOC_PLAN_DIR=str(FLOW),
               SOC_CDC_REVIEW='0', MACRO_PLAN=str(FLOW/'soc_macros.tsv'), OMP_NUM_THREADS='1')
    env.pop('SOC_MAPPED_V', None)
    if stage == 'floorplan':
        env['SOC_MAPPED_V'] = str(path/'mapped.v')
    tcl = FLOW / ('soc_pdn.tcl' if stage == 'floorplan' else 'stories_stage.tcl')
    start = time.monotonic()
    with open('openroad.log', 'x') as log:
        p = subprocess.run([env.get('OPENROAD', 'openroad'), '-no_init', '-threads', '1',
                            '-exit', str(tcl)], stdout=log, stderr=subprocess.STDOUT, env=env)
    text = Path('openroad.log').read_text(errors='replace')
    if p.returncode or re.search(r'(?m)^(\[ERROR|Error:|Fatal:)', text):
        print('\n'.join(text.splitlines()[-12:]))
        raise RuntimeError(f'OpenROAD {stage} stopped, rc={p.returncode}')
    if stage == 'floorplan':
        require('SOC_PLACED full=1 macros=77 signals=12798 supply=154 off_track=0' in text and
                'SOC_PDN_SAVED' in text.splitlines() and 'SOC_LINK_CHECK cells=' in text, 'Placement incomplete')
    else:
        require(f'STORIES_END mode=soc step={stage} top={TOP} corner={corner}' in text.splitlines() and
                'STORIES_RAM_LOCK count=77 pg=154' in text.splitlines(), 'Missing stage or macro checks')
    for name in outputs:
        f = Path(name)
        require(f.is_file() and not f.is_symlink(), 'Missing ' + name)
        require((f.stat().st_size == 0) == (name == 'drc.rpt'), 'Unexpected artifact size ' + name)
    if stage.startswith('sta_'):
        require('STORIES_RAM_INPUTS data=5884 address=799 controls=154 excluded_clocks=77' in text,
                'Missing SRAM input report')
        for name in outputs:
            require('slack (' in Path(name).read_text(), 'No path in ' + name)
    require(config == physical_inputs(), 'Implementation inputs changed during stage')
    info = dict(physical_inputs=config, stage=stage, top=TOP, corner=corner, completed=True, elapsed_s=round(time.monotonic()-start, 2),
                input_sha256=hashes, output_sha256={n:digest(n) for n in outputs},
                driver_sha256=digest(tcl), log_sha256=digest('openroad.log'),
                rc_estimate_only=stage.startswith('sta_'), signoff=False)
    write('stage.json', json.dumps(info,indent=2)+'\n')
    print('REAL_SOC_STAGE_OK', stage, corner)


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('stage', choices=sorted(STAGES))
    ap.add_argument('previous', type=Path)
    args = ap.parse_args()
    run(args.stage, args.previous)

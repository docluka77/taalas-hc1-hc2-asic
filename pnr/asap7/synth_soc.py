"""ASAP7 SoC synthesis with the decoder's audited mapping recipe."""
import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess as sp

FLOW = Path(__file__).resolve().parent
REPO = FLOW.parents[1]
RTL = REPO / 'rtl_v3'
TOP = 'taalas_stories260k_soc_top'
PILOT = 'taalas_sram_mbist_ctrl'
GATE = 'ICGx2_ASAP7_75t_R'
SRAM = {'fakeram_2048x128': 21, 'fakeram_512x128': 12,
        'fakeram7_2048x39': 36, 'fakeram7_256x32': 8}
SOURCES = ('reset_sync async_cdc_fifo sram_mbist_ctrl jtag_tap_ctrl sram_secded_ecc '
           'icg_cell dvfs_pvt_controller flash_decode_attention stories_sram '
           'stories260k_top stories260k_soc_top').split()
ABC_SHA = 'b6fd8fe4cc6ee06b3635643498639a71db88c85b0138cc4ea9a6dcee3643e246'
DFF_SHA = 'e099ac5d1386359f2edbd5f51ebf3ecce59a7495aa6093d8c7de476f13faf987'


def require(ok, why):
    if not ok:
        raise ValueError(why)


def digest(p):
    h = hashlib.sha256()
    with Path(p).open('rb') as src:
        for chunk in iter(lambda: src.read(524288), b''):
            h.update(chunk)
    return h.hexdigest()


def source_hashes():
    paths = [RTL/f'taalas_{name}.sv' for name in SOURCES]
    paths += [FLOW/name for name in ('asap7_dff_techmap.v', 'synth_soc.py',
                                     'synth_stories.sh', 'soc_macros.tsv')]
    return {str(p.relative_to(REPO)): digest(p) for p in paths}


def write(p, text):
    with Path(p).open('x') as f:
        f.write(text)


def run(script, log):
    with open(log, 'x') as out:
        p = sp.run(['yosys', '-m', 'slang', '-s', script], stdout=out, stderr=sp.STDOUT)
    if p.returncode:
        print('\n'.join(Path(log).read_text(errors='replace').splitlines()[-14:]))
        raise SystemExit(p.returncode)
    text = Path(log).read_text(errors='replace')
    require('End of script.' in text and 'ERROR:' not in text, 'Incomplete Yosys log')
    require('is used but has no driver' not in text and
            not re.search(r'Found and reported [1-9][0-9]* problems', text), 'Structural check failed')
    return text


def check_names(prefix):
    plan = [r.split('\t')[:2] for r in (FLOW/'soc_macros.tsv').read_text().splitlines()]
    require(len(plan) == len(dict(plan)) == 77 and Counter(dict(plan).values()) == SRAM, 'Bad plan')
    got = {}
    for master in SRAM:
        for line in Path(f'{prefix}.{master}').read_text().splitlines():
            top, _, name = line.partition('/')
            name = name.replace('\\', '').replace('/', '.')
            require(top == TOP and name not in got, line)
            got[name] = master
    diff = set(map(tuple, plan)) ^ set(got.items())
    require(not diff, 'Macro inventory mismatch ' + str(sorted(diff)[:4]))


def inventory(prefix):
    lines = [f'select -assert-count 1 t:{GATE}']
    for master, n in SRAM.items():
        lines.append(f'select -assert-count {n} t:{master}')
        lines.append(f'tee -o {prefix}.{master} select -list t:{master}')
    return '\n'.join(lines) + '\n'


def execute(mode):
    pdk = Path(os.environ['ASAP7']).resolve(strict=True)
    sources = source_hashes()
    pilot = mode == 'pilot'
    top = PILOT if pilot else TOP
    work = Path.cwd()
    require(REPO not in work.parents and work != REPO, 'Use an external build directory')
    require(not any(re.search(r'\s', str(p)) for p in [work, REPO, pdk]), 'Spaces in path')
    require(digest(FLOW/'asap7_dff_techmap.v') == DFF_SHA, 'Unexpected DFF map')
    # Reuse the exact library join, light ABC script and driving constraints.
    sp.run(['bash', str(FLOW/'synth_stories.sh'), str(work/'views'), 'prepare'], check=True)
    require(digest('views/map.abc') == ABC_SHA, 'Unexpected ABC script')
    views = work/'views'
    cells = set(re.findall(r'(?m)^\s*cell\s*\(\s*"?(\w+)', (views/'ss.lib').read_text()))
    require(len(cells) == 202 and GATE in cells, 'Incomplete RVT library')
    if pilot:
        read = f'read_slang -j 1 --top {top} {RTL}/{top}.sv'
    else:
        write('icg.sv', f'(* blackbox *) module {GATE}(output wire GCLK, input wire ENA, SE, CLK); endmodule\n')
        files = [views/'ram39.sv', Path('icg.sv')]
        files += [pdk/'verilog'/(m+'.sv') for m in SRAM if m != 'fakeram7_2048x39']
        files += [RTL/f'taalas_{name}.sv' for name in SOURCES]
        read = (f'read_slang -j 1 --top {top} -G MAC_ROWS=4 -G HEAD_BITS=10 -G OPT_KV_ECC=1 '
                '-G OPT_SQRT_RADIX4=1 -G MBIST_NUM_BANKS=4 -G MBIST_ADDR_W=12 '
                '-D TAALAS_STORIES_ASAP7 ' + ' '.join(map(str, files)))
    front = read + f'\nhierarchy -check -top {top}\nflatten\n'
    front += '' if pilot else inventory('elab')
    front += 'tee -o elaborate.rpt stat\ncheck -assert\n'
    if mode != 'elaborate':
        front += 'write_rtlil front.il\n'
    write('front.ys', front)
    run('front.ys', 'front.log')
    if not pilot:
        check_names('elab')
    report = Path('elaborate.rpt').read_text()
    checks = sum(map(int, re.findall(r'(?m)^\s*\$check\s+(\d+)', report)))
    data = dict(top=top, mode=mode, monitors=checks, dff_sha256=DFF_SHA, abc_sha256=ABC_SHA,
                macros={} if pilot else SRAM, stage='elaborated',
                source_sha256=sources, ss_lib_sha256=digest(views/'ss.lib'),
                front_sha256=digest('front.ys'), pilot=pilot)
    print('FRONT_OK', top, 'monitors', checks, flush=True)
    if mode != 'elaborate':
        # Count the captured monitors before removing non-fabrication logic.
        stage = f'read_rtlil front.il\nselect -assert-count {checks} t:$check\nchformal -remove\n'
        stage += f'''synth -top {top} -flatten -noabc
check -assert
dfflegalize -cell $_DFF_P_ 01 -cell $_DFF_N_ 01 -cell $_DFF_PN0_ 01 -cell $_DFF_PN1_ 01 -cell $_DFFSR_PNN_ 01
techmap -map {FLOW}/asap7_dff_techmap.v
opt_clean -purge
abc -script {views}/map.abc -constr {views}/drive.constr -D 1400 -liberty {views}/ss.lib -dont_use *x1p*_ASAP7* -dont_use *xp*_ASAP7* -dont_use SDF* -dont_use ICG*
opt_clean -purge
hilomap -singleton -hicell TIEHIx1_ASAP7_75t_R H -locell TIELOx1_ASAP7_75t_R L
setundef -zero
opt_clean -purge
'''
        if not pilot:
            stage = stage.replace("check -assert\n", "check -assert\n" + inventory("preabc"), 1)
            stage += "write_rtlil postabc.il\n"
            stage += inventory('mapped')
        stage += '''tee -o area.rpt stat -liberty views/ss.lib
write_verilog -noattr -noexpr -nohex -simple-lhs mapped.v
'''
        write('synth.ys', stage)
        log = run('synth.ys', 'synth.log')
        require('ABC RESULTS:' in log, 'Missing ABC results')
        if not pilot:
            check_names('mapped')
        rpt = Path('area.rpt').read_text()
        total = int(re.search(r'Number of cells:\s+(\d+)', rpt)[1])
        types = {k:int(v) for k,v in re.findall(r'(?m)^\s+(\S+)\s+(\d+)\s*$', rpt.split('Number of cells:')[1].split('\n\n')[0])}
        require(sum(types.values()) == total, 'Cell summary does not add up')
        require(set(types) <= cells | set(SRAM), 'Unmapped cell ' + str(set(types)-cells-set(SRAM)))
        require(types.get('DFFASRHQNx1_ASAP7_75t_R', 0) > 0, 'No mapped reset flops')
        require(Path('mapped.v').stat().st_size > 0, 'Empty netlist')
        data.update(synth_sha256=digest('synth.ys'), stage='mapped', cells=total, types=types, logic_area_um2=float(re.search(
            r'Chip area for module .*?:\s+([0-9.]+)', rpt)[1]), netlist_sha256=digest('mapped.v'),
            netlist_bytes=Path('mapped.v').stat().st_size,
            ff_count=sum(n for k,n in types.items() if k.startswith('DFF')))
        print('MAP_OK', top, total, data['netlist_sha256'], flush=True)
    require(sources == source_hashes(), 'Source changed during synthesis')
    write('synthesis.json', json.dumps(data, indent=2)+'\n')


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('mode', choices=['pilot','elaborate','map'])
    execute(ap.parse_args().mode)

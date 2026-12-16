"""Collect one completed physical stage without mixing netlist revisions."""
import argparse
import csv
import json
from pathlib import Path
import re

from clock_limits import audit, bounds, flop_bounds, CELLS, CORNERS
from timing import collect, worst
from verify import digest


def routing_totals(log):
    from route_capacity import capacity
    capacity(log, 'STORIES_STRICT_INT10 1' in log)
    def number(pattern):
        values = re.findall(pattern,log,re.M)
        if len(values)!=1:
            raise ValueError('missing or ambiguous routing metric')
        return int(values[0])
    overflow = number(r'^Total\s+\d+\s+\d+\s+[\d.]+%\s+\d+\s*/\s*\d+\s*/\s*(\d+)\s*$')
    if overflow:
        raise ValueError('global routing overflow')
    return dict(overflow=overflow,
                routed_nets=number(r'GRT-0014\] Routed nets: (\d+)'),
                wire_length_um=number(r'GRT-0018\] Total wirelength: (\d+) um'))


def receipt(work, stage, bits, views, corners):
    log = (work/f'{stage}.log').read_text()
    if log.splitlines()[-1:] != [f'STORIES_STAGE_OK {bits} {stage}']:
        raise ValueError('incomplete OpenROAD stage')
    if re.search(r'(?m)^\[(ERROR|FATAL)',log):
        raise ValueError('OpenROAD error')
    mapped = json.loads((work/f'{stage}.inputs.json').read_text())
    if mapped != json.loads((work/'floor.inputs.json').read_text()):
        raise ValueError('map changed')
    limits = {}
    for corner,suffix in CORNERS.items():
        root = views if corner=='tt' else corners
        pairs = {bounds((root/(cell+'_'+suffix+'.lib')).read_text()) for cell in CELLS}
        if len(pairs)!=1:
            raise ValueError('different SRAM limits')
        limits[corner] = pairs.pop()
    path = work/f'{stage}.slew.tsv'
    with path.open() as f:
        slews = audit(csv.DictReader(f,delimiter='\t'),limits,78+4*bits)
    area = re.findall(r'Design area ([\d.]+) u\^2',log)
    if len(area)!=1:
        raise ValueError('ambiguous area')
    data = dict(stage=stage, bits=bits, mapped=mapped, area_mm2=float(area[0])/1e6,
                clock_limits=slews, slew_report_sha256=digest(path))
    flop_path = work/f'{stage}.flops.tsv'
    counts = re.findall(r'(?m)^REGISTER_CLOCK_PINS (\d+)$',log)
    if counts or flop_path.exists():
        if len(counts)!=1:
            raise ValueError('missing register count')
        limits = {}
        for c,suffix in CORNERS.items():
            lib = (views if c=='tt' else corners)/('sg13g2_stdcell_'+suffix.replace('m55C','m40C')+'.lib')
            limits[c] = flop_bounds(lib.read_text())
        with flop_path.open() as f:
            data['register_limits'] = audit(csv.DictReader(f,delimiter='\t'),limits,int(counts[0]),flops=True)
        data['register_report_sha256'] = digest(flop_path)
    if stage!='baseline_clock':
        data['timing'] = collect(work,stage)
        paths = {}
        for group in ('first_pair','flash_partial','flash_feedback','flash_denom','key','residual_input_q','square_input_q','square',
                      'squares','variance','mac_group','mac_sum','total_q'):
            report = work/f'{stage}.{group}.rpt'
            if report.exists():
                paths[group] = worst(report,'ss','max',stage)
        if paths:
            if 'flash_partial' in paths and 'first_pair' not in paths:
                raise ValueError('missing first pair report')
            data['slow_setup_groups'] = paths
        if stage in ('drive','span','shorten','strengthen'):
            counts = re.findall(r'(?m)^SETUP_DRIVERS (\d+)$',log)
            if len(counts)!=1:
                raise ValueError('missing driver count')
            data['isolated_drivers'] = int(counts[0])
        for c in CORNERS:
            for sense in ('min','max'):
                text = (work/f'{stage}.{c}.{sense}.rpt').read_text()
                if 'clock network delay (propagated)' not in text:
                    raise ValueError('missing propagated clock evidence')
    if stage=='route_global':
        data['routing']=routing_totals(log)
    if stage in ('balance','trim','ports','handshake','input_hold'):
        entries = re.findall(r'(?m)^INPUT_DELAYS (\d+) (\d+) (\d+)$',log)
        if len(entries)!=1:
            raise ValueError('missing input delay counts')
        data['ports'],data['branches'],data['delay_cells']=map(int,entries[0])
    if stage in ('balance','trim','ports','handshake','input_hold','route_global','extracted'):
        reports = {c:work/f'{stage}.{c}.inputs.rpt' for c in CORNERS}
        if stage in ('balance','trim','ports','handshake','input_hold') or any(p.exists() for p in reports.values()):
            data['input_setup']={c:worst(p,c,'max',stage) for c,p in reports.items()}
    if stage in ('fanout','shorten','critical'):
        entries = re.findall(r'(?m)^DATA_TREES (\d+) (\d+) (\d+)$',log)
        if len(entries)!=1:
            raise ValueError('missing data tree counts')
        data['trees'],data['removed_buffers'],data['added_buffers'] = map(int,entries[0])
    if stage.startswith('batch'):
        entries = re.findall(r'(?m)^DELAY_TOTAL (\d+) (\d+)$',log)
        if len(entries)!=1:
            raise ValueError('missing delay counts')
        data['modified_sinks'],data['delay_cells'] = map(int,entries[0])
    return data


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('work',type=Path)
    p.add_argument('stage')
    p.add_argument('views',type=Path)
    p.add_argument('corners',type=Path)
    p.add_argument('--bits',type=int,choices=(8,10),default=10)
    a=p.parse_args()
    print(json.dumps(receipt(a.work,a.stage,a.bits,a.views,a.corners),indent=2))

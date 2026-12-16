"""Audit activity, per-instance SRAM power, node voltages and resistor currents."""
import argparse
import csv
import hashlib
import json
import math
from pathlib import Path
import re


def activity(work):
    rows = (work/'activity.tsv').read_bytes()
    obj = json.loads((work/'activity.json').read_text())
    if (obj['activity_sha256'] != hashlib.sha256(rows).hexdigest()
            or obj['qualifiers'] != {'complete': 5881} or obj['annotated'] != 5881
            or obj['macro_instances'] != 118 or obj['cycles'] < 2
            or len(rows.splitlines()) != 5881 or not obj['enabled_macro_cycles']):
        raise ValueError('incomplete activity or hash mismatch')
    return obj


def coverage(report):
    rows = re.findall(r'^Found (\d+) (?:partially )?unannotated drivers\.$', report, re.M)
    if rows != ['0','0'] or 'Found 0 partially unannotated drivers.' not in report or 'Found 0 unannotated drivers.' not in report:
        raise ValueError('incomplete parasitic annotation')


def number(v):
    n = float(v)
    if not math.isfinite(n):
        raise ValueError('non-finite report value')
    return n


def power(prefix, count):
    text = Path(str(prefix)+'.total.rpt').read_text()
    sram = Path(str(prefix)+'.sram.rpt').read_text()
    rows = [l.split() for l in text.splitlines() if l.startswith('Total ')]
    rams = [l.split() for l in sram.splitlines() if l.lstrip()[:1].isdigit()]
    if len(rows)!=1 or len(rams)!=count or len({r[-1] for r in rams})!=count:
        raise ValueError('wrong power or SRAM count')
    if count==118 and any(not r[-1].endswith('.ram/ram') for r in rams):
        raise ValueError('unexpected SRAM names')
    total = number(rows[0][4])
    values = [number(r[3]) for r in rams]
    if min(values)<=0 or sum(values)>total*1.00001:
        raise ValueError('invalid SRAM contribution')
    return dict(total_W=total,sram_W=sum(values),srams=len(rams))


def rail(prefix, net, log, expected):
    if net not in ['VDD','VSS']:
        raise ValueError(net)
    a = f'STORIES_GRID {net} TT '
    b = 'STORIES_GRID_REPORT '+net
    if log.count(a)!=1 or log.count(b)!=1:
        raise ValueError('incomplete supply report')
    region = log.split(a)[1].split(b)[0]
    def metric(key):
        row = re.findall('^'+key+r'\s*:\s*(\S+)',region,re.M)
        if len(row)!=1:
            raise ValueError('missing '+key)
        return number(row[0])
    ir, peak = metric('Worstcase IR drop'), metric('Maximum current')
    if ir<=0 or peak<=0 or metric('Supply voltage')!=(1.2 if net=='VDD' else 0.0):
        raise ValueError('unexpected rail or zero load')
    p = str(prefix)+'.'+net
    max_i = 0
    count = 0
    with open(p+'.currents.csv', newline='') as f:
        for row in csv.DictReader(f):
            count+=1
            max_i=max(max_i,abs(number(row['Current'])))
    if count!=metric('Number of resistors') or not math.isclose(max_i,peak,rel_tol=.006):
        raise ValueError('inconsistent resistor report')
    terms = set()
    with open(p+'.voltages.csv', newline='') as f:
        for row in csv.DictReader(f):
            number(row['Voltage'])
            if row['Terminal'] in (['VDD!','VDDARRAY!'] if net=='VDD' else ['VSS!']):
                key=(row['Instance'],row['Terminal'])
                if key in terms:
                    raise ValueError('duplicate SRAM supply terminal')
                terms.add(key)
    if len({i for i,_ in terms})!=expected or len(terms) != expected * (2 if net=='VDD' else 1):
        raise ValueError('missing SRAM supply terminals')
    return dict(worst_drop_V=ir, peak_branch_A=max_i,branches=count,macro_terminals=len(terms))


if __name__=='__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('work',type=Path)
    parser.add_argument('mode',choices=['activity','VDD','VSS'])
    args=parser.parse_args()
    work,net=args.work,args.mode
    result={'samples':activity(work)}
    if net!='activity':
        label='power_'+net
        log=(work/(label+'.log')).read_text()
        if 'STORIES_ACTIVITY_OK 5881' not in log or not log.endswith('STORIES_STAGE_OK 10 '+label+'\n'):
            raise ValueError('incomplete power stage')
        result.update(power(work/label,118))
        result[net]=rail(work/'grid', net, log, 118)
    print(json.dumps(result,indent=2))

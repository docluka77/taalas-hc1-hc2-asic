"""Reconcile the per-corner endpoint reports with the propagated worst paths."""
import argparse
import collections
from decimal import Decimal
import json
from pathlib import Path
import re


def scan(text, corner, sense):
    if text.strip() == 'No paths found.':
        return []
    records = text.split('Startpoint: ')[1:]
    if not records or len(records) >= 100000:
        raise ValueError('empty or possibly truncated report')
    by_pin = {}
    for record in records:
        def one(pattern):
            found = re.findall(pattern, record, re.M)
            if len(found) != 1:
                raise ValueError('missing or repeated field ' + pattern)
            return found[0]
        if one(r'^Corner:\s*(\S+)') != corner or one(r'^Path Type:\s*(\S+)') != sense:
            raise ValueError('wrong corner or path type')
        if 'clock network delay (propagated)' not in record:
            raise ValueError('ideal clock')
        source = record.split()[0]
        target = one(r'^Endpoint: (\S+)')
        arrivals = record.partition('data arrival time')
        if not arrivals[1]:
            raise ValueError('incomplete path')
        pins = re.findall(r'\s[\^v]\s+(\S+)\s+\(', arrivals[0])
        if not pins or not (pins[-1] == target or pins[-1].startswith(target + '/')):
            raise ValueError('missing destination pin ' + target)
        pin = pins[-1]
        if pin in by_pin:
            raise ValueError('duplicate pin ' + pin)
        slack, status = one(r'(-?[0-9.]+)\s+slack \((MET|VIOLATED)\)')
        value = Decimal(slack)
        if (status == 'VIOLATED') != (value < 0) and value != 0:
            raise ValueError('inconsistent slack status')
        by_pin[pin] = (value, source, pin, status)
    return sorted(by_pin.values())


def audit(work, stage):
    result = {}
    for c in ('ss', 'tt', 'ff'):
        result[c] = {}
        for sense in ('max', 'min'):
            prefix = stage + '.' + c + '.'
            worst = (work / (prefix + sense + '.rpt')).read_text()
            slack, status = re.findall(r'(-?[0-9.]+)\s+slack \((MET|VIOLATED)\)', worst)[0]
            report = 'setup' if sense == 'max' else 'targets'
            rows = scan((work / (prefix + report + '.rpt')).read_text(), c, sense)
            failures = [x for x in rows if x[3] == 'VIOLATED']
            if bool(failures) != (status == 'VIOLATED') or (failures and
                    abs(failures[0][0] - Decimal(slack)) > Decimal('0.00006')):
                raise ValueError('worst-path mismatch ' + prefix + sense)
            counts = collections.Counter(row[1] for row in failures)
            result[c][sense] = dict(slack_ns=float(slack), failing_pins=len(failures),
                                    sum_negative_pin_slack_ns=float(sum(r[0] for r in failures)),
                                    worst_sources=counts.most_common(10))
    return result


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('work', type=Path)
    p.add_argument('stage', choices=('handshake', 'route_global', 'extracted'))
    a = p.parse_args()
    print(json.dumps(audit(a.work, a.stage), indent=2))


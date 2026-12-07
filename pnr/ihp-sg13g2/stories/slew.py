"""Diagnose the worst slow SRAM address hold path in a full-clock report.

This deliberately narrow checker accepts the IHP 4096x16 address bus
format and nanosecond units. Linear extrapolation reproduces the STA
calculation outside the table. It cannot characterize a physical SRAM.
"""
import argparse
import bisect
import json
from pathlib import Path
import re


def weight(axis, value):
    if len(axis) < 2 or any(a >= b for a, b in zip(axis, axis[1:])):
        raise ValueError('invalid transition axis')
    i = max(0, min(len(axis)-2, bisect.bisect_right(axis, value)-1))
    return i, (value-axis[i])/(axis[i+1]-axis[i])


def lookup(xs, ys, grid, x, y):
    if len(grid) != len(xs) or any(len(row) != len(ys) for row in grid):
        raise ValueError('wrong table dimensions')
    i, u = weight(xs, x)
    j, v = weight(ys, y)
    def row(k):
        return (1-v)*grid[k][j] + v*grid[k][j+1]
    return (1-u)*row(i) + u*row(i+1)


def one(pattern, text):
    hits = re.findall(pattern, text, re.M | re.S)
    if len(hits) != 1:
        raise ValueError(f'expected one {pattern}, got {len(hits)}')
    return hits[0]


def diagnose(report, lib):
    chunk = report.split('Startpoint:', 2)[1]
    if 'Corner: ss' not in chunk or 'Path Type: min' not in chunk:
        raise ValueError('expected slow min report')
    endpoint = one(r'^Endpoint:\s*(\S+)', chunk)
    def terminal(pin):
        return one(r'^\s*([\d.]+)\s+[\d.]+\s+[\d.]+\s+([\^v])\s+'
                   + re.escape(endpoint) + '/(' + pin + r') \(RM_IHPSG13_1P_4096x16_c3_bm_bist\)', chunk)
    clk, edge, _ = terminal('A_CLK')
    data, transition, pin = terminal(r'A_ADDR\[\d+\]')
    if edge != '^' or not re.search(r'time_unit\s*:\s*"1ns"', lib):
        raise ValueError('expected rising clock and ns units')
    template = one(r'lu_table_template\(SIG2SRAM_constraint_template\)\s*\{([^}]+)', lib)
    if not (re.search(r'variable_1\s*:\s*related_pin_transition', template) and
            re.search(r'variable_2\s*:\s*constrained_pin_transition', template)):
        raise ValueError('unexpected table axes')
    bus = re.split(r'\b(?:bus|pin)\s*\(', lib.split('pin(A_ADDR[11:0])', 1)[1], maxsplit=1)[0]
    arcs = re.split(r'\btiming\s*\(\s*\)\s*\{', bus)[1:]
    holds = [arc for arc in arcs if re.search(r'timing_type\s*:\s*hold_rising\s*;', arc)
             and re.search(r'related_pin\s*:\s*"A_CLK"', arc)]
    if len(holds) != 1:
        raise ValueError('expected one rising-clock address hold arc')
    bus = holds[0]
    kind = 'rise' if transition == '^' else 'fall'
    table = re.search(kind + r'_constraint\("SIG2SRAM_constraint_template"\)\s*\{([^}]+)', bus)[1]
    def nums(s):
        return [float(t) for t in s.split(',')]
    xs, ys = [nums(one(f'index_{i}'+r'\("([^"]+)"\)', table)) for i in (1, 2)]
    grid = [nums(s) for s in re.findall(r'"([^"]+)"', table.split('values', 1)[1])]
    x, y = float(clk), float(data)
    calculated = lookup(xs, ys, grid, x, y)
    reported = float(one(r'^\s*([-\d.]+)\s+[-\d.]+\s+library hold time', chunk))
    # OpenROAD prints slew and hold rounded to four decimals.
    if abs(calculated-reported) > 0.002:
        raise ValueError(f'hold reconstruction differs: {calculated} vs {reported}')
    return dict(endpoint=endpoint, pin=pin, transition=kind, clock_slew_ns=x,
                data_slew_ns=y, clock_axis_ns=[xs[0], xs[-1]], data_axis_ns=[ys[0], ys[-1]],
                outside_table=not (xs[0] <= x <= xs[-1] and ys[0] <= y <= ys[-1]),
                reported_hold_ns=reported, reconstructed_hold_ns=round(calculated, 6))


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('report', type=Path)
    p.add_argument('lib', type=Path)
    a = p.parse_args()
    print(json.dumps(diagnose(a.report.read_text(), a.lib.read_text()), indent=2))

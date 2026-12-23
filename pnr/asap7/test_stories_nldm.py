"""Negative controls for the small nominal SRAM views. Never edit PDK data."""
from pathlib import Path
import re
import sys
from check_stories_nldm import lookup, ram_view, MASTERS

rejected = 0
for master, count in MASTERS.items():
    with lookup([Path(d) for d in sys.argv[1:]], master + '.lib') as source:
        data = source.read()
    ram_view(master, count, data)
    for pattern, change in [
        (r'bit_width\s*:\s*\d+', 'bit_width : 1'),
        (r'hold_rising', 'absent'),
        (r'setup_rising', 'absent'),
        (r'related_pin\s*:\s*"?clk"?', 'related_pin : "other"'),
        (r'nom_voltage\s*:\s*[\d.]+', 'nom_voltage : 1.0'),
        (r'direction\s*:\s*output', 'direction : input'),
        (r'time_unit\s*:\s*"1ns"', 'time_unit : "1ps"'),
    ]:
        mutated, matches = re.subn(pattern, change, data, count=1)
        if matches != 1:
            raise RuntimeError('Fixture drift ' + pattern)
        try:
            ram_view(master, count, mutated)
        except ValueError:
            rejected += 1
        else:
            raise RuntimeError('Accepted ' + master + ' with ' + change)
print('SRAM negative controls rejected', rejected)

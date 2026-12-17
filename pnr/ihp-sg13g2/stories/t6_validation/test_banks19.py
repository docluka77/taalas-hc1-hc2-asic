import json
import unittest
from pathlib import Path

from banks19 import ORIGINAL, SHIFTED, LAYERS, check_capacity
from pair_access.generate import window


class Geometry(unittest.TestCase):
    def test_preserve_phase(self):
        a, x, orig = window()
        b, y, moved = window(True)
        self.assertEqual((a, b, y - x), (0, 1, 10125 * 480))
        self.assertEqual([(k, u - y, v, o) for k, u, v, o in moved],
                         [(k + 1, u - x, v, o) for k, u, v, o in orig])

    def test_record(self):
        data = json.loads(Path(__file__).with_name('banks19.json').read_text())
        self.assertEqual(set(data['cases']), {'base', 'rows', 'phase', 't6'})
        for variant, record in data['cases'].items():
            check_capacity(variant, record['capacity'])
            self.assertEqual(record['annotated'], 456)
            self.assertEqual(record['drc'][-1], 0)
            self.assertEqual(record['short'][1:], list(map(len, record['short_sources_after_repairs'])))

    def test_reject_other_phase(self):
        for variant, counts in [('base', SHIFTED), ('rows', SHIFTED), ('phase', ORIGINAL), ('t6', ORIGINAL)]:
            with self.assertRaises(ValueError):
                check_capacity(variant, dict(zip(LAYERS, counts)))

    def test_reject_same_sum(self):
        counts = dict(zip(LAYERS, SHIFTED))
        counts['Metal2'] += 1
        counts['Metal3'] -= 1
        with self.assertRaises(ValueError):
            check_capacity('t6', counts)


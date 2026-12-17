"""Grid-edge checks use nm and half-open intervals, independent of route direction."""
import unittest

from edge_routes import select, trace


class EdgeTests(unittest.TestCase):
    def test_vertical_reverse_via_and_offset(self):
        r = trace(('Vertical', 0, 10, 20, 20),
                  [(10, 15, 'M2', 10, 0, 'M2'), (10, 15, 'M2', 10, 15, 'M3'),
                   (10, 15, 'M3', 30, 15, 'M3'), (30, 15, 'M4', 30, 30, 'M4')])
        self.assertEqual(r['wire_nm'], {'M2': 15, 'M3': 20, 'M4': 15})
        self.assertEqual(r['layer_changes'], 1)
        self.assertEqual(r['low'], dict(offset_nm=0, inside=True, layer='M2'))
        self.assertEqual(r['high'], dict(offset_nm=20, inside=False, layer='M4'))

    def test_horizontal_nearest(self):
        r = trace(('Horizontal', 0, 0, 6, 6), [(-5, 0, 'M3', 9, 0, 'M3'),
                  (-9, 4, 'M5', 6, 4, 'M5')])
        self.assertEqual(r['low'], dict(offset_nm=1, inside=True, layer='M5'))
        self.assertEqual(r['high'], dict(offset_nm=-3, inside=True, layer='M3'))

    def test_no_crossing(self):
        r = trace(('Vertical', 0, 0, 10, 10), [(0, 3, 'M3', 100, 3, 'M3')])
        self.assertIsNone(r['low'])
        self.assertIsNone(r['high'])

    def test_invalid_wire(self):
        for wire in [(0, 0, 'M2', 1, 1, 'M2'), (1, 0, 'M4', 1, 1, 'M3')]:
            with self.assertRaises(ValueError):
                trace(('Vertical', 0, 0, 10, 10), [wire])

    def test_export(self):
        data = b'abc\n(\n0 0 Metal2 0 5 Metal2\n)\n'.splitlines()
        self.assertEqual(select(data, {b'abc'}), {'abc': [(0, 0, 'Metal2', 0, 5, 'Metal2')]})
        for rows in (data + data, data[:3], data[1:], [], [b'abc', b'(', b')']):
            with self.assertRaises(ValueError):
                select(rows, {b'abc'})


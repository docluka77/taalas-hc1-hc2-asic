import unittest

from route_progress import progress
from track_pins import signals, misses
from endpoint_budget import scan


class PhysicalChecks(unittest.TestCase):
    def test_joined_columns(self):
        text = ('[INFO DRT-0195] Start 0th optimization iteration.\n'
                '[INFO DRT-0199]   Number of violations = 1198675.\n'
                'Viol/Layer        Via1 Metal2\n'
                'Short              7191197956\n'
                '[INFO DRT-0195] Start 1st optimization iteration.\n'
                '    Completing 10% with 4000 violations.\n')
        data = progress(text)
        self.assertEqual(data['iterations'][0]['layers']['Metal2'], 1197956)
        self.assertNotIn('total', data['iterations'][1])
        self.assertFalse(data['detail_stage_finished'])
        with self.assertRaises(ValueError):
            progress(text.replace('1198675', '1198674'))

    def test_track(self):
        lef = ('  PIN A_CLK\n    USE SIGNAL ;\n      LAYER Metal2 ;\n'
               '        RECT 0.06 0 0.32 0.26 ;\n  END A_CLK\n')
        pins = signals(lef)
        self.assertEqual(misses(pins, 'R0', 0, 1080, 0, 480), ['A_CLK'])
        self.assertEqual(misses(pins, 'R180', 0, 1080, 0, 480), [])
        with self.assertRaises(ValueError):
            signals(lef.replace('Metal2', 'Metal4'))

    def test_endpoints(self):
        path = ('Startpoint: s (register)\nEndpoint: d (register)\n'
                'Path Type: max\nCorner: ss\n clock network delay (propagated)\n'
                ' 1.2 ^ d/D (sg13g2_dfrbpq_1)\n 1.2 data arrival time\n'
                ' -1.02000 slack (VIOLATED)\n')
        self.assertEqual(scan('No paths found.', 'ff', 'min'), [])
        self.assertEqual(scan(path, 'ss', 'max')[0][2], 'd/D')
        for bad in (path + path, path.replace('ss', 'ff'), path.replace('d/D', 'd2/D'),
                    path.replace('VIOLATED', 'MET'), path.replace('propagated', 'ideal'), ''):
            with self.assertRaises(ValueError):
                scan(bad, 'ss', 'max')


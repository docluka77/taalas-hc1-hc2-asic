"""Check that targeted hold repair refuses unrelated or stale paths."""
from pathlib import Path
import tempfile
import unittest

from hold_targets import targets


class HoldTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.w = Path(tmp.name)
        self.name = r'kv_group\[2\].ram/boundary_A_DIN_3_0'
        for corner in ('ss', 'tt', 'ff'):
            (self.w / f'repair.{corner}.min.rpt').write_text(
                'Startpoint: launch\n kv_group[2].ram/boundary_A_DIN_3_0/X '
                '(sg13g2_buf_1)\n -0.01 slack (VIOLATED)\n')
        for stage, cell in [('legal', 'sg13g2_dlygate4sd3_1'), ('repair', 'sg13g2_buf_1')]:
            (self.w / f'{stage}.pins.tsv').write_text(f'I\t{self.name}\t{cell}\tA\ta\tX\tx\n')

    def test_deduplicate_corners(self):
        self.assertEqual(targets(self.w), [self.name])

    def test_missing_original(self):
        (self.w / 'legal.pins.tsv').write_text('')
        with self.assertRaises(ValueError):
            targets(self.w)

    def test_unrelated(self):
        (self.w / 'repair.ff.min.rpt').write_text('Startpoint: x\n -1 slack (VIOLATED)\n')
        with self.assertRaises(ValueError):
            targets(self.w)


if __name__ == '__main__':
    unittest.main()

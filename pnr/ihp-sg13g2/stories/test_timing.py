"""Exercise report parsing independently of OpenROAD."""
from pathlib import Path
import tempfile
import unittest

from timing import collect, worst


class Reports(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for corner in ('ss', 'tt', 'ff'):
            for sense in ('min', 'max'):
                p = self.root / f'legal.{corner}.{sense}.rpt'
                p.write_text(f'Startpoint: a\nEndpoint: b\nCorner: {corner}\n'
                             f'Path Type: {sense}\n  0.5000 slack (MET)\n')
        self.path = self.root / 'legal.ff.min.rpt'

    def test_worst_later_path(self):
        self.assertTrue(collect(self.root, 'legal')['all_reported_paths_met'])
        text = self.path.read_text()
        self.path.write_text(text + text.replace('b\n', 'c\n').replace(
            '0.5000 slack (MET)', '-0.0609 slack (VIOLATED)'))
        result = collect(self.root, 'legal')
        self.assertFalse(result['all_reported_paths_met'])
        self.assertEqual(result['corners']['ff']['hold']['end'], 'c')

    def test_corrupt_or_incomplete(self):
        text = self.path.read_text()
        for bad in ('', text.split('0.5')[0], text.replace('ff', 'tt'),
                    text.replace('min', 'max'), text.replace('MET', 'VIOLATED')):
            with self.subTest(report=bad), self.assertRaises(ValueError):
                self.path.write_text(bad)
                collect(self.root, 'legal')

    def test_wrong_clock_or_scope(self):
        with self.assertRaisesRegex(ValueError, 'propagated'):
            worst(self.path, 'ff', 'min', 'cts')
        self.path.write_text(self.path.read_text().replace('a\n', 'a (input port clocked by core)\n'))
        with self.assertRaisesRegex(ValueError, 'unexpected port'):
            worst(self.path, 'ff', 'min', 'internal')

    def test_missing_corner(self):
        self.path.unlink()
        with self.assertRaises(FileNotFoundError):
            collect(self.root, 'legal')


if __name__ == '__main__':
    unittest.main()

"""Exercise buffer contraction and ensure real pin/cell changes remain visible."""
from pathlib import Path
import tempfile
import unittest

from graph import graph


class ConnectivityTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name) / 'pins.tsv'
        self.base = 'P\tin\tINPUT\tn\nI\tu\tinv1\tA\tn\tY\tq\nP\tout\tOUTPUT\tq\n'
        self.aliases = {'inv1': 'inv', 'inv2': 'inv', 'buf': None}

    def sig(self, text):
        self.path.write_text(text)
        return graph(self.path, self.aliases)['signatures']

    def test_tree_and_resize(self):
        changed = ('I\tb\tbuf\tX\tx\tA\tn\n' +
                   self.base.replace('inv1\tA\tn', 'inv2\tA\tx'))
        self.assertEqual(self.sig(self.base), self.sig(changed))

    def test_mutations(self):
        for old, new in [('inv1', 'nand'), ('A\tn', 'A\tq'), ('A\tn', 'A\t'),
                         ('OUTPUT', 'INPUT'), ('Y\tq', 'Y\tother')]:
            with self.subTest(change=new):
                self.assertNotEqual(self.sig(self.base), self.sig(self.base.replace(old, new)))

    def test_clock_load_is_preserved(self):
        load = 'I\tclkload0\tbuf\tA\tn\tX\t\n'
        self.assertNotEqual(self.sig(self.base), self.sig(self.base+load))
        self.assertNotEqual(self.sig(self.base+load), self.sig(self.base+load.replace('\tn\t','\tq\t')))

    def test_invalid_buffer(self):
        for net in ('', 'n'):
            with self.assertRaises(ValueError):
                self.sig(self.base + 'I\tb\tbuf\tA\tn\tX\t' + net + '\n')


if __name__ == '__main__':
    unittest.main()

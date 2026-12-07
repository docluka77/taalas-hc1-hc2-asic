from pathlib import Path
import tempfile
import unittest

from check_cts import check


class ClockTree(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.a, self.b = [Path(tmp.name) / x for x in ('a', 'b')]
        self.base = 'P\tclk\tINPUT\tclk\nI\tf\tff\tCLK\tclk\tD\td\n'
        self.tree = self.base.replace('CLK\tclk', 'CLK\tn') + 'I\tb\tbuf\tA\tclk\tX\tn\n'
        self.a.write_text(self.base)

    def test_buffer(self):
        self.b.write_text(self.tree)
        self.assertEqual(check(self.a, self.b, {'buf'})['buffer_depth_histogram'], {1: 1})

    def test_load_requires_open_output_and_clock_input(self):
        for cell, pin in [('buf', 'X'), ('sg13g2_inv_1', 'Y')]:
            row = f'I\tclkload0\t{cell}\tA\tn\t{pin}\t'
            self.b.write_text(self.tree + row + '\n')
            self.assertEqual(check(self.a, self.b, {'buf'})['unused_output_loads'], 1)
            for bad in (row + 'd', row.replace('\tn\t', '\td\t')):
                self.b.write_text(self.tree + bad + '\n')
                with self.assertRaises(ValueError):
                    check(self.a, self.b, {'buf'})

    def test_reject_miswiring(self):
        for bad in (self.tree.replace('A\tclk', 'A\tn'), self.tree.replace('A\tclk', 'A\td'),
                    self.tree.replace('D\td', 'D\tn'), self.tree.replace('buf', 'inv'),
                    self.tree.replace('CLK\tn', 'CLK\t'), self.tree + self.tree):
            with self.subTest(tree=bad), self.assertRaises(ValueError):
                self.b.write_text(bad)
                check(self.a, self.b, {'buf'})


if __name__ == '__main__':
    unittest.main()

import tempfile
import unittest
from pathlib import Path

from routed_receipt import short_reports, spef_sections


class Extraction(unittest.TestCase):
    def test_only_complete_sections(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)/'test.spef'
            net = '*D_NET\t*1 0.25\n*CAP\n*END\n'
            p.write_text(net+net)
            self.assertEqual(spef_sections(p),2)
            for bad in ('', '*END\n', net+'*D_NET *2 1\n', '*D_NET *2 1\n'+net):
                p.write_text(bad)
                with self.assertRaises(ValueError):
                    spef_sections(p)

    def test_missing_and_mislabeled_short_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            w = Path(tmp)
            corners = {}
            for c in ('ss','tt','ff'):
                corners[c] = dict(hold=dict(slack_ns=0.1,status='MET'))
                (w/f'extracted.{c}.targets.rpt').write_text('No paths found.\n')
            timing = dict(corners=corners)
            self.assertEqual(short_reports(w,'extracted',timing)['ff']['violating_endpoints'],0)
            corners['ff']['hold'] = dict(slack_ns=-0.01,status='VIOLATED')
            with self.assertRaises(ValueError):
                short_reports(w,'extracted',timing)
            p = w/'extracted.ff.targets.rpt'
            row = 'Startpoint: a\nPath Type: min\nCorner: ff\n -0.01 slack (VIOLATED)\n'
            p.write_text(row)
            self.assertEqual(short_reports(w,'extracted',timing)['ff']['violating_endpoints'],1)
            p.write_text(row.replace('Corner: ff','Corner: ss'))
            with self.assertRaises(ValueError):
                short_reports(w,'extracted',timing)

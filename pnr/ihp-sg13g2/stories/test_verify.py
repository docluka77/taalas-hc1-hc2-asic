"""Negative tests for the cross-run trace and replay checks."""
import json
import tempfile
import unittest
from pathlib import Path

from verify import compare, digest


class ReplayTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.old, self.new = [Path(tmp.name) / p for p in ('old', 'new')]
        hw = dict(rows=4, head_bits=10, macro_models={'ram': 'test'})
        for root in (self.old, self.new):
            root.mkdir()
            (root / 'hardware.json').write_text(json.dumps(hw))
            (root / 'image.txt').write_text('test image')
            rows = []
            for i, (case, n) in enumerate(zip(
                    ('smoke', 'greedy', 'long', 'quality'), (30, 162, 512, 1536))):
                d = root / f'{i+1:02d}_stories_test_{8600+i}'
                d.mkdir()
                (d / 'events.txt').write_text(case)
                (d / 'sim.log').write_text(
                    f'[STORIES_SCOREBOARD] requests={(5,2,1,32)[i]} positions={n}\n'
                    '[NEW_UVM_PASS]\nUVM_ERROR : 0\nUVM_FATAL : 0\n')
                row = dict(case=case, positions=n, layer_outputs=n*5, logits_checked=n*512,
                           stage_bits=n*183936, stage_lanes=n*6228, logit_bits=n*512*32,
                           requests=[dict(decode_intervals=256, mean_gap_cycles=1,
                                          last_gap_cycles=1)] * (5,2,1,32)[i])
                rows.append(row)
                (d / 'metrics.json').write_text(json.dumps(row))
            (root / 'verified.json').write_text(json.dumps(dict(
                checkpoint='model', tokenizer='tok', corpus='corpus', hardware=hw,
                image=digest(root / 'image.txt'), results=rows)))
        self.first = self.new / '01_stories_test_8600'

    def test_matching(self):
        self.assertEqual(len(compare(self.new, self.old, 10)), 4)

    def test_trace(self):
        (self.first / 'events.txt').write_text('changed')
        with self.assertRaisesRegex(ValueError, 'trace differs'):
            compare(self.new, self.old, 10)

    def test_fatal(self):
        log = self.first / 'sim.log'
        log.write_text(log.read_text().replace('FATAL : 0', 'FATAL : 1'))
        with self.assertRaisesRegex(ValueError, 'FATAL'):
            compare(self.new, self.old, 10)

    def test_image(self):
        (self.new / 'image.txt').write_text('changed')
        with self.assertRaisesRegex(ValueError, 'model image'):
            compare(self.new, self.old, 10)

    def test_stale(self):
        (self.first / 'metrics.json').write_text('{}')
        with self.assertRaisesRegex(ValueError, 'stale metrics'):
            compare(self.new, self.old, 10)

    def test_wrong_head(self):
        with self.assertRaisesRegex(ValueError, 'configuration'):
            compare(self.new, self.old, 8)


if __name__ == '__main__':
    unittest.main()

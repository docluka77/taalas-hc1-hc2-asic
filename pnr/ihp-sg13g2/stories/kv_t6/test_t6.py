import unittest,json
from unittest.mock import Mock
from copy import deepcopy
from pathlib import Path
from compare import crosscheck
from plan import slots
from halo import edge_audit

class T6(unittest.TestCase):
    def setUp(self):
        self.data=json.loads(Path(__file__).with_name('results.json').read_text())
    def test_comparison(self):
        crosscheck(self.data)
    def test_reject_variants(self):
        for field,bad in [('drc',[1]),('netlist_sha256','corrupted'),('activity_sha256','stale'),
                          ('fixture_sha256','moved'),('annotated',455),('signals',227)]:
            with self.subTest(field=field):
                data=deepcopy(self.data)
                data['rows'][field]=bad
                with self.assertRaises(ValueError):crosscheck(data)
    def test_phase(self):
        self.data['t6']['macros'][0]['dx_nm']=-160
        with self.assertRaises(ValueError):crosscheck(self.data)
    def test_gaps(self):
        self.assertIsNone(slots(0,480,480,{0},240))
        self.assertEqual(slots(0,1920,960,{0,480},480),960)
    def test_reported_rows(self):
        self.assertEqual(self.data['base']['metal2_totals'][0],51)
        self.assertEqual(self.data['t6']['metal2_totals'][0],47)
        for case in self.data.values():
            self.assertEqual(len(case['metal2_totals']),len(case['drc']))
            self.assertEqual(case['metal2_totals'][-1],0)
    def test_missing_geometry(self):
        cells=Mock()
        cells.open.return_value=[]
        with self.assertRaises(ValueError):edge_audit(cells,[])

if __name__=='__main__':unittest.main()

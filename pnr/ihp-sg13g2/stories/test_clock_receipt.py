import unittest
from clock_receipt import routing_totals


class Routing(unittest.TestCase):
    def test_require_complete_zero_overflow_report(self):
        text = ('Total  1000  200  20.00%  0 / 0 / 0\n'
                '[INFO GRT-0014] Routed nets: 123\n'
                '[INFO GRT-0018] Total wirelength: 456 um\n')
        self.assertEqual(routing_totals(text),
                         dict(overflow=0,routed_nets=123,wire_length_um=456))
        for bad in ('',text+text,text.replace('/ 0\n','/ 1\n'),text.splitlines()[0]):
            with self.assertRaises(ValueError):
                routing_totals(bad)

    def test_short_paths_count_endpoints_not_unique_sources(self):
        from routed_receipt import count_short
        bad='Startpoint: cfg[0] (input)\n  -0.1 slack (VIOLATED)\n'
        good='Startpoint: cfg[1] (input)\n  0.01 slack (MET)\n'
        self.assertEqual(count_short(bad+bad+good),
                         dict(reported_endpoints=3,violating_endpoints=2,
                              violating_startpoints=['cfg[0]']))
        with self.assertRaises(ValueError):
            count_short(bad+'Startpoint: incomplete')

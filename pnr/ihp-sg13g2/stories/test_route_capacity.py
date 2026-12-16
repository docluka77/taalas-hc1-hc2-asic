import unittest
from route_capacity import capacity
from clock_receipt import routing_totals


class CapacityTests(unittest.TestCase):
    def test_inflated_capacity_with_zero_overflow(self):
        report = ('[WARNING GRT-0114] Underflow in reduce: cap, reducedCap: 0, 65531\n'
                  'Total 100 10 10.00% 0 / 0 / 0\n'
                  '[INFO GRT-0014] Routed nets: 123\n'
                  '[INFO GRT-0018] Total wirelength: 456 um\n')
        with self.assertRaisesRegex(ValueError, 'underflow'):
            routing_totals(report)

    def test_all_layers(self):
        data = dict(Metal1=0, Metal2=100, Metal3=99, Metal4=15494269,
                    Metal5=1, TopMetal1=23, TopMetal2=4)
        init = ''.join(f'{k} Vertical 30000000 {v} 0.00%\n' for k, v in data.items())
        final = ''.join(f'{k} {v} 1 1.00% 0 / 0 / 0\n' for k, v in data.items())
        report = init + final + f'Total {sum(data.values())} 7 1.00% 0 / 0 / 0\n'
        self.assertEqual(capacity(report, True), data)
        for bad in (init, final, report + init, report.replace('15494269', '16738644'),
                    report.replace('0 / 0 / 0', '0 / 1 / 1', 1), report.replace('23 1 ', '24 1 '),
                    report.replace('TopMetal2', 'TopMetal1')):
            with self.assertRaises(ValueError):
                capacity(bad, True)



class MarkerTests(unittest.TestCase):
    def test_geometry_and_branch(self):
        from congestion import markers
        sample = ('violation type: Vertical congestion\n'
                  '\tsrcs: net:flash_leg_1_out net:data_tree_9113_out net:net59395\n'
                  '\tcomment: capacity:2 usage:3 overflow:1\n'
                  '\tbbox = (1732.5000, 2173.5000) - (1738.8000, 2179.8000) on Layer -\n')
        rec=markers(sample)
        self.assertEqual(rec['flash_branch_rows'],1)
        self.assertEqual(rec['by_direction'],{'Vertical':1})
        self.assertEqual(rec['hot_100um_tiles'],[((1700,2100),1)])
        for bad in ['',sample+sample,sample+sample[:70],sample.replace('usage:3','usage:5')]:
            with self.assertRaises(ValueError):
                markers(bad)

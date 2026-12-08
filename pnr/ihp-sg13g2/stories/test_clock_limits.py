import itertools
import unittest

from clock_limits import audit, bounds, CORNERS


class ClockCoverage(unittest.TestCase):
    def setUp(self):
        self.limits = {c:(0.01,0.38) for c in CORNERS}
        self.rows = [dict(pin=p+'/A_CLK',corner=c,edge=e,bound=b,slew_ns=0.1)
                     for p,c,e,b in itertools.product(('a','b'),CORNERS,
                                                       ('rise','fall'),('min','max'))]

    def test_complete(self):
        result = audit(self.rows, self.limits, 2)
        self.assertTrue(result['passed'])
        self.assertEqual(result['observations'],24)

    def test_each_limit(self):
        for value in (0.0099,0.3801):
            self.rows[-1]['slew_ns'] = value
            result = audit(self.rows, self.limits, 2)
            self.assertFalse(result['passed'])
            self.assertEqual(result['corners']['ff']['failing_pins'],1)

    def test_incomplete(self):
        for rows in (self.rows[:-1], self.rows+self.rows[:1], []):
            with self.assertRaises(ValueError):
                audit(rows,self.limits,2)

    def test_nonfinite(self):
        self.rows[0]['slew_ns'] = 'nan'
        with self.assertRaises(ValueError):
            audit(self.rows,self.limits,2)

    def test_intersection(self):
        text = 'time_unit : "1ns";\n'
        for name,axis in [('CLKTRAN_constraint','0.01,1.0'),
                          ('SIG2SRAM_constraint','0.004,0.38'),
                          ('SIG2SRAM_delay','0.004,0.38')]:
            text += f'lu_table_template({name}_template) {{index_1("{axis}");}}\n'
        self.assertEqual(bounds(text),(0.01,0.38))

    def test_flop_coverage(self):
        from clock_limits import flop_bounds
        text = 'time_unit : "1ns"; pin (CLK) { max_transition : 2.5074; }'
        self.assertEqual(flop_bounds(text), (0.,2.5074))
        with self.assertRaises(ValueError):
            flop_bounds(text+' pin (CLK) { max_transition : 1; }')
        for row in self.rows:
            row['pin'] = row['pin'].replace('/A_CLK','/CLK')
        result = audit(self.rows,self.limits,2,flops=True)
        self.assertEqual(result['registers'],2)
        self.rows[0]['slew_ns'] = 10
        self.assertFalse(audit(self.rows,self.limits,2,flops=True)['passed'])
        with self.assertRaises(ValueError):
            audit(self.rows[1:],self.limits,2,flops=True)

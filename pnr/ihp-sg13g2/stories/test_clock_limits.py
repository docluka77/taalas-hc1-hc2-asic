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

import unittest
from measure import spef, connections


class CheckRC(unittest.TestCase):
    def test_rc(self):
        header='*C_UNIT 1 PF\n*R_UNIT 1 OHM\n*1 n0\n*2 drive\n*3 bank0\n'
        body='*D_NET *1 0.002\n*CONN\n*I *2:X O\n*I *3:A_DIN[0] I\n*CAP\n1 *2:X 0.002\n*RES\n1 *2:X *3:A_DIN[0] 1.3\n*END\n'
        text=header+body
        nets={'n0':{'drive:X','bank0:A_DIN[0]'}}
        self.assertEqual(spef(text,nets),{'n0':0.002})
        for bad in (text.replace('*R_UNIT 1 OHM','*R_UNIT 1 KOHM'),text.replace('bank0','bank1'),
                    text.replace('A_DIN[0]','A_DIN[1]'),text.replace('0.002','0.0'),text+body,
                    text.replace('*RES','*CUT'),text[:-6],text.replace('0.002','nan')):
            with self.assertRaises(ValueError):spef(bad,nets)

    def test_empty(self):
        with self.assertRaises(ValueError):connections('module kv();endmodule')

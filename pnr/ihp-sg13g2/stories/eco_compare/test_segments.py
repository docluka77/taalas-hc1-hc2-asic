import unittest
from io import BytesIO
from segments import read

class SegmentTest(unittest.TestCase):
    def test_steps(self):
        one=b'net58678\n(\n0 0 Metal1 0 0 Metal2\n0 0 Metal2 0 1010 Metal2\n)\n'
        second=one.replace(b'net58678',b'common_leg_1_out')
        self.assertEqual(read(BytesIO(one),'original')['wire_um'],1.01)
        self.assertEqual(read(BytesIO(one+second),'bend')['layer_changes'],2)
        for bad in [one+one,one[:-2],one.replace(b'0 1010',b'25 1010'),
                    one.replace(b'Metal1',b'Metal4'),one.replace(b'0 1010',b'0 0')]:
            with self.assertRaises(ValueError):read(BytesIO(bad),'original')
        with self.assertRaises(ValueError):read(BytesIO(one),'split')

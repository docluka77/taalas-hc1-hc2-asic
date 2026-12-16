from io import BytesIO
import unittest
from exact_delta import check, BUFFER, TAPS, SOURCE, TARGET


class DeltaTest(unittest.TestCase):
    def test_one_branch_only(self):
        fixed = (b'P\tfoo\tINPUT\tfoo\n'
                 b'I\twire58678\tsg13g2_buf_16\tX\tnet58678\tA\tfeed\n'
                 b'I\t_1286566_\tsg13g2_buf_16\tX\tlocal\tA\tnet58678\n')
        taps = b''.join(b'I\t'+inst+b'\tsg13g2_a22oi_1\t'+pin+b'\tnet58678\n'
                        for inst, pin in TAPS.items())
        old = fixed + taps
        new = fixed + BUFFER + taps.replace(SOURCE, TARGET)
        self.assertEqual(check(BytesIO(old), BytesIO(new))['candidate_rows'], 7)
        for bad in (new + BUFFER, new.replace(BUFFER, b''), new[:-4],
                    new.replace(b'\tfoo', b'\tbar'), new.replace(b'\tlocal', b'\tother'),
                    new.replace(b'buf_16', b'buf_8', 1), new.replace(b'\tB1', b'\tB2'),
                    new.replace(TARGET, SOURCE), new.replace(SOURCE, TARGET, 1)):
            with self.assertRaises(ValueError):
                check(BytesIO(old), BytesIO(bad))

import unittest,tempfile
from pathlib import Path
from retire import verify

class Retire(unittest.TestCase):
    def setUp(self):
        d=tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.a=Path(d.name)/'live'
        self.b=Path(d.name)/'gold'
        self.good=(b'B 10\nI 11 256\nD 0 256\n'+b''.join(b'L %d 0\n'%i for i in range(512))+b'R 20 0 0 1 1 20\n')
        self.b.write_bytes(self.good)

    def test_complete(self):
        self.a.write_bytes(self.good)
        self.assertEqual(verify(self.a,self.b,1,True)['logits'],512)
        with self.assertRaises(ValueError):verify(self.a,self.b,2,True)

    def test_live(self):
        self.a.write_bytes(self.good[:-4])
        self.assertEqual(verify(self.a,self.b,1)['positions'],0)
        with self.assertRaises(ValueError):verify(self.a,self.b,1,True)

    def test_changed(self):
        for old,new in [(b'D 0 256',b'D 0 0'),(b'L 1 0',b'L 1 1'),(b'R 20',b'R 21')]:
            self.a.write_bytes(self.good.replace(old,new))
            with self.assertRaises(ValueError):verify(self.a,self.b,1)
        self.a.write_bytes(self.good+self.good)
        with self.assertRaises(ValueError):verify(self.a,self.b,1)

    def test_jointly_bad(self):
        for old,new in [(b'L 1 0',b'L 0 0'),(b'L 511 0\n',b''),(b'1 20\n',b'1 21\n'),(b'R 20 0 0',b'R 20 0 512')]:
            for p in (self.a,self.b):p.write_bytes(self.good.replace(old,new))
            with self.assertRaises(ValueError):verify(self.a,self.b,1,True)

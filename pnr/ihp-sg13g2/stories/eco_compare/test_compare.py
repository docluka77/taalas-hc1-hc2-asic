import unittest
from compare import NORMAL, overflow, feedback, compare


def table():
    init=''.join(f'{key} Vertical 30000000 {n} 0.00%\n' for key,n in NORMAL.items())
    final=''.join(f'{key} {n} 1 0.00% 0 / 0 / 0\n' for key,n in NORMAL.items())
    return init+final+f'Total {sum(NORMAL.values())} 7 0.00% 0 / 0 / 0\n'


class ExactCapacity(unittest.TestCase):
    def test_normal(self):
        text=table()
        self.assertEqual(sum(overflow(text).values()),0)
        congested=text.replace('0 / 0 / 0','0 / 1 / 5',1)
        for bad in (text+'GRT-0114\n',text.replace('15494269','15494268'),text.replace(' 7 0.00%',' 8 0.00%'),
                    text.replace('Metal4','Metal3'),congested):
            with self.assertRaises(ValueError):overflow(bad)
        self.assertEqual(sum(overflow(congested[:-10]+'0 / 1 / 5\n').values()),5)

    def test_feedback_group(self):
        text='Startpoint: a (ff)\nEndpoint: b (ff)\nCorner: ss\nPath Type: max\nclock network delay (propagated)\n -0.2 slack (VIOLATED)\n'
        self.assertEqual(feedback(text)['slack_ns'],-0.2)
        for bad in (text*2,text.replace('ss','tt'),text.replace('propagated','ideal')):
            with self.assertRaises(ValueError):feedback(bad)

    def test_map(self):
        with self.assertRaises(ValueError):compare({'inputs':'a'},{'inputs':'b'})
        with self.assertRaises(ValueError):
            compare(dict(inputs='a',normalized_graph='x'),dict(inputs='a',normalized_graph='y'))

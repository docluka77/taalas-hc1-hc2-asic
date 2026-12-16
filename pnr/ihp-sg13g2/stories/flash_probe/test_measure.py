import unittest
from measure import parasitics


class Connectivity(unittest.TestCase):
    def test_single_branch(self):
        nets = {
          'src':['src','wire58678:A'],
          'nearby':['nearby','_1286566_:X'],
          'a':['a','_1326742_:Y'],
          'b':['b','_1326869_:Y'],
          'c':['c','_1327120_:Y'],
          'net58678':['wire58678:X','_1286566_:A','common_leg_1:A'],
          'common_leg_1_out':['common_leg_1:X','_1326742_:B1','_1326869_:A2','_1327120_:A2']}
        names=list(nets)+[i.split(':')[0] for i in ['wire58678','_1286566_','_1326742_','_1326869_','_1327120_','common_leg_1']]
        text='*C_UNIT 1 PF\n'
        for i,n in enumerate(names):
            text+='*%d %s\n'%(i+1,n)
        for net,terms in nets.items():
            text+='*D_NET *%d 0.04\n*CONN\n'%(names.index(net)+1)
            for term in terms:
                if ':' in term:
                    cell,pin=term.split(':')
                    text+='*I *%d:%s I\n'%(names.index(cell)+1,pin)
                else:
                    text+='*P '+term+' I\n'
            text+='*CAP\n*RES\n*END\n'
        self.assertEqual(len(parasitics(text,'bend')),2)
        for bad in [text.replace(':B1 ',':A2 '),text.replace(' 0.04',' 0.00'),
                    text.replace('*RES','*XXX'),text[:-10],text.replace('*C_UNIT 1 PF','*C_UNIT 1 FF')]:
            with self.assertRaises(ValueError):
                parasitics(bad,'bend')
        with self.assertRaises(ValueError):
            parasitics(text,'split')

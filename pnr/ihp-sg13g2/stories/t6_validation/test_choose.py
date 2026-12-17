import math,unittest
from choose import choose, NORMAL

def row(tag,loss=0,setup=0.2,hold=0.05):
    def ep(s):
        return dict(slack_ns=s,failing_pins=int(s<0))
    by=dict.fromkeys(NORMAL,0)
    by['Metal4']=loss
    return dict(inputs='A',normalized_graph='B',variant=tag,overflow=loss,by_layer=by,
                worst_setup_ns=setup,worst_hold_ns=hold,global_wire_um=1234,
                endpoints={c:dict(max=ep(setup),min=ep(hold)) for c in ('ss','tt','ff')},
                branch=dict(wire_um=500,layer_changes=50),ss_feedback=dict(slack_ns=setup))

class Gates(unittest.TestCase):
    def pair(self,a,b):
        return choose(dict(split=a,bend=b))
    def test_clean(self):
        self.assertEqual(self.pair(row('split'),row('bend',setup=.3))['t6_parent'],'bend')
        self.assertEqual(self.pair(row('split',hold=.09),row('bend'))['t6_parent'],'split')
        self.assertFalse(self.pair(row('split'),row('bend',hold=-.01))['diagnostic'])
    def test_congestion(self):
        d=self.pair(row('split',loss=1),row('bend',loss=5,setup=.8))
        self.assertEqual(d['t6_parent'],'split')
        self.assertTrue(d['diagnostic'])
        self.assertEqual(self.pair(row('split',loss=5),row('bend',setup=-.3))['t6_parent'],'bend')
    def test_timing(self):
        self.assertEqual(self.pair(row('split',hold=-.1),row('bend',setup=-.02))['t6_parent'],'bend')
        self.assertEqual(self.pair(row('split',setup=.01),row('bend',setup=2,hold=-.01))['t6_parent'],'split')
    def test_wire(self):
        b=row('bend')
        for name in ('wire_um','layer_changes'):
            b['branch'][name]+=1
            self.assertEqual(self.pair(row('split'),b)['t6_parent'],'split')
            b['branch'][name]-=1
    def test_bad(self):
        for mutate in [lambda d:d.update(inputs='X'), lambda d:d.update(variant='bend'),
                       lambda d:d.update(normalized_graph='Y'),lambda d:d.update(overflow=1),
                       lambda d:d['endpoints'].pop('ff'),lambda d:d['by_layer'].pop('Metal4'),
                       lambda d:d['endpoints']['tt']['min'].update(slack_ns=math.nan),
                       lambda d:d['endpoints']['tt']['max'].update(failing_pins=9),
                       lambda d:d.update(worst_hold_ns=.2)]:
            s=row('split')
            mutate(s)
            with self.assertRaises(ValueError):self.pair(s,row('bend'))
if __name__=='__main__':unittest.main()

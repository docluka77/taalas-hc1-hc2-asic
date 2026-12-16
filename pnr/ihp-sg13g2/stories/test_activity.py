import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from activity_pins import pins, convert
from check_power import activity, coverage, power, rail
from drc_sources import analyze
from marker_nets import classify


class Activity(unittest.TestCase):
    def test_scope_order(self):
        self.assertEqual(len(pins('tb_stories.host_activity')[1]),203)
        for k,n in [('wide',80),('narrow',47)]:
            scope='tb_stories.dut.kv_group[1].ram.'+k+'_activity.unnamed$$_1'
            name,rows=pins(scope)
            self.assertEqual(name,'kv_group[1].ram/ram/')
            self.assertEqual(len(rows),n)
            self.assertEqual(rows[:4],['A_MEN','A_WEN','A_REN','A_ADDR[0]'])
        with self.assertRaises(ValueError):
            pins('wrong.ram.wide_activity')

    def test_activity_window_and_hash(self):
        with TemporaryDirectory() as root:
            p=Path(root)
            lines=[]
            for i in range(119):
                mode='narrow' if i<114 else 'wide'
                scope=f'tb_stories.dut.group[{i}].ram.{mode}_activity' if i!=118 else 'tb_stories.host_activity'
                for j in range(len(pins(scope)[1])):
                    lines.append(f'POWER_SAMPLE {scope} {j} 4 4 2 3 2\n')
            def run(data):
                (p/'log').write_text(''.join(data))
                result=convert(p/'log',p/'activity.tsv')
                (p/'activity.json').write_text(json.dumps(result))
                return activity(p)
            self.assertEqual(run(lines)['annotated'],5881)
            with (p/'activity.tsv').open('a') as f:
                f.write('changed')
            with self.assertRaises(ValueError):
                activity(p)
            for bad in [lines[:-1],lines+lines[:1],lines[:-1]+[lines[-1].replace('4 4 2 3 2','4 0 0 0 0')],
                        lines[:-1]+[lines[-1].replace('4 4 2 3 2','4 3 2 1 1')]]:
                with self.assertRaises(ValueError):
                    run(bad)

    def test_coverage(self):
        s='Found 0 unannotated drivers.\nFound 0 partially unannotated drivers.\n'
        coverage(s)
        for bad in [s+s,s.replace('0','1'),'',s.splitlines()[0]]:
            with self.assertRaises(ValueError):
                coverage(bad)

    def test_power_report(self):
        with TemporaryDirectory() as root:
            p=Path(root)
            (p/'x.total.rpt').write_text('Total 0 0 0 0.2 100%\n')
            (p/'x.sram.rpt').write_text(' 0 0 0 0.1 ram\n')
            self.assertEqual(power(p/'x',1)['sram_W'],.1)
            for v in ['nan','0.3','0']:
                (p/'x.sram.rpt').write_text(' 0 0 0 '+v+' ram\n')
                with self.assertRaises(ValueError):
                    power(p/'x',1)

    def test_rail(self):
        text=('STORIES_GRID VSS TT 0.0 BUMPS 140 140 70 3\nSupply voltage : 0.0 V\n'
              'Worstcase IR drop: 1e-6 V\nMaximum current : 1e-5 A\nNumber of resistors: 1\n'
              'STORIES_GRID_REPORT VSS\n')
        with TemporaryDirectory() as root:
            p=Path(root)
            (p/'x.VSS.voltages.csv').write_text('Instance,Terminal,Voltage\nram,VSS!,0\n')
            (p/'x.VSS.currents.csv').write_text('Current\n-1e-5\n')
            self.assertEqual(rail(p/'x','VSS',text,1)['branches'],1)
            for bad in [text+text,text.replace('1e-5','1e-6'),text.replace('1e-6','NaN'),text[:-8]]:
                with self.assertRaises(ValueError):
                    rail(p/'x','VSS',bad,1)

    def test_markers(self):
        s=('violation type: Short\n\tsrcs: net:A net:B\n'
           '\tbbox = (1.0, 2.0) - (3.0, 4.0) on Layer Metal2\n')
        self.assertEqual(analyze(s)['metal2']['Short'],1)
        with TemporaryDirectory() as root:
            p=Path(root)
            (p/'mark').write_text(s)
            (p/'db').write_text('I\tinst\tRM_IHPSG13_1P\tA_ADDR[0]\tA\tA_MEN\tB\n')
            result=classify(p/'db',[p/'mark'])
            self.assertEqual(result['mark']['Short']['direct_sram'],1)

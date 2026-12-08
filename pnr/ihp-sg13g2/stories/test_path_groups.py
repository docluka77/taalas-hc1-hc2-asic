import tempfile
import unittest
from pathlib import Path

from path_groups import groups, physical_groups


class Groups(unittest.TestCase):
    def test_split_first_pair_from_feedback(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            netlist = root/'isolated.v'
            names = ['key[0]', 'es[2]', 'kv_group[0].flash.prior_acc_q[1]',
                     'kv_group[0].flash.gen_reuse.head[1].lane[0].partial[42]']
            netlist.write_text(''.join(
                f'  sg13g2_dfq_1 _{n}_ (\n    .Q(\\{net} )\n  );\n'
                for n,net in enumerate(names)))
            self.assertEqual(groups(netlist)['flash_partial'], ['_3_'])
            physical_groups(root,root/'report.tcl')
            script = (root/'report.tcl').read_text()
            self.assertIn('set sources [get_cells {_2_}]',script)
            self.assertIn('set sinks [get_cells {_3_}]',script)
            self.assertIn('-from $sources -to $sinks',script)
            netlist.write_text('')
            with self.assertRaises(ValueError):
                groups(netlist)

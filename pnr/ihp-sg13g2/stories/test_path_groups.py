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
                     'kv_group[0].flash.gen_reuse.head[1].lane[0].partial[42]',
                     'square_input_q[31]', 'square[0]', 'sums[3] [42]',
                     'genblk1[2].mac.groups[7].group_q[32]', 'total_q[11]',
                     'history_valid','kv_group[0].flash.gen_score_pipeline.partial_q[1] [69]',
                     'act_product_q[63]','activated_q[31]','up_q[2]','vec[86] [27]',
                     'weighted_q[5]','norm_part[2] [12]','norm_join_q[3]','norm_wb_q[19]','query[15]']
            netlist.write_text(''.join(
                f'  sg13g2_dfq_1 _{n}_ (\n    .Q(\\{net} )\n  );\n'
                for n,net in enumerate(names)))
            self.assertEqual(groups(netlist)['flash_partial'], ['_3_'])
            for n, group in enumerate(('square_input_q','square','mac_sum','mac_group','total_q'),4):
                self.assertEqual(groups(netlist)[group], [f'_{n}_'])
            physical_groups(root,root/'report.tcl')
            script = (root/'report.tcl').read_text()
            self.assertEqual(groups(netlist)['score_partial'], ['_10_'])
            self.assertIn('set history_valid [get_cells {_9_}]',script)
            self.assertIn('set score_partial [get_cells {_10_}]',script)
            self.assertIn('-from $history_valid -to $score_partial',script)
            self.assertIn('set sources [get_cells {_2_}]',script)
            self.assertIn('set sinks [get_cells {_3_}]',script)
            self.assertIn('-from $sources -to $sinks',script)
            for group in ('weighted_q','norm_part','norm_join_q','norm_wb_q','mac_group','mac_sum','key','query'):
                self.assertIn('$stage.'+group+'.rpt',script)
            self.assertIn('set up_q [get_cells {_13_}]',script)
            self.assertIn('set vec [get_cells {_14_}]',script)
            self.assertIn('-from $up_q -to $vec',script)
            for group in ('act_product_q','activated_q','vec','up_to_vec'):
                self.assertIn('$stage.'+group+'.rpt',script)
            netlist.write_text('')
            with self.assertRaises(ValueError):
                groups(netlist)

from pathlib import Path
import tempfile
import unittest

from audit_cts import audit


class PostTreePower(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.w = Path(tmp.name)
        for name in ('floor.inputs.json', 'audit_cts.inputs.json', 'cts.odb', 'cts.pins.tsv'):
            (self.w / name).write_text('{}')
        self.log = self.w / 'audit_cts.log'
        self.text = ('All shapes on net VDD are connected.\n'
                     'All shapes on net VSS are connected.\n'
                     'STORIES_STAGE_OK 10 audit_cts\n')
        self.log.write_text(self.text)

    def test_incomplete(self):
        self.assertTrue(audit(self.w, 10)['placement_checked'])
        for bad in ('', self.text.replace('VDD', 'VSS'), self.text.replace('10', '8'),
                    '[ERROR PSM] failed\n' + self.text):
            self.log.write_text(bad)
            with self.assertRaises(ValueError):
                audit(self.w, 10)

    def test_error_file(self):
        (self.w / 'cts.VSS.errors').write_text('open')
        with self.assertRaises(ValueError):
            audit(self.w, 10)

    def test_changed_inputs(self):
        (self.w / 'audit_cts.inputs.json').write_text('changed')
        with self.assertRaises(ValueError):
            audit(self.w, 10)


if __name__ == '__main__':
    unittest.main()

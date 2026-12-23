"""Negative tests for the SoC stage boundary. Never run OpenROAD on these data."""
import json
from pathlib import Path
import tempfile
import unittest

from synth_soc import ABC_SHA, DFF_SHA, GATE, SRAM, TOP, digest, source_hashes
from soc_stage import physical_inputs, upstream


class StageInputTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name).resolve()
        self.net = self.path/'mapped.v'
        self.net.write_bytes(b'unit test sentinel')
        self.info = dict(top=TOP, stage='mapped', mode='map', macros=dict(SRAM),
                         types={**SRAM, GATE: 1}, source_sha256=source_hashes(),
                         abc_sha256=ABC_SHA, dff_sha256=DFF_SHA,
                         netlist_sha256=digest(self.net))

    def handoff(self, **changes):
        meta = self.path/'synthesis.json'
        meta.write_text(json.dumps({**self.info, **changes}))
        return upstream('floorplan', self.path)

    def test_metadata(self):
        self.assertEqual(self.handoff(), {'mapped.v': digest(self.net)})
        for change in (dict(top='soc_geometry'), dict(top='taalas_stories260k_top'),
                       dict(mode='pilot'), dict(stage='elaborated'), dict(macros={}),
                       dict(source_sha256={}), dict(abc_sha256=''), dict(dff_sha256=''),
                       dict(types=SRAM), dict(types={**self.info['types'], 'fakeram7_2048x39':20})):
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.handoff(**change)

    def test_modified_netlist(self):
        self.net.write_bytes(b'changed')
        with self.assertRaisesRegex(ValueError, 'Upstream file drift'):
            self.handoff()

    def test_linked_file(self):
        neighbor = self.path/'other'
        self.net.rename(neighbor)
        self.net.symlink_to(neighbor)
        with self.assertRaisesRegex(ValueError, 'mapped.v'):
            self.handoff()

    def test_grt_pair(self):
        hashes = {}
        for name in ('grt.odb','route.guide','route.segments'):
            file = self.path/name
            file.write_text('unit test '+name)
            hashes[name] = digest(file)
        info = dict(top=TOP, completed=True, stage='grt', physical_inputs=physical_inputs(),
                    output_sha256=hashes)
        meta = self.path/'stage.json'
        meta.write_text(json.dumps(info))
        self.assertEqual(set(upstream('drt', self.path)), {'grt.odb','route.guide'})
        for corner in ('ss','tt','ff'):
            self.assertEqual(set(upstream('sta_'+corner,self.path)), {'grt.odb','route.segments'})
        (self.path/'route.guide').write_text('another global route')
        with self.assertRaisesRegex(ValueError, 'Upstream file drift'):
            upstream('drt',self.path)
        info['physical_inputs']['soc.sdc'] = 'new clock definitions'
        meta.write_text(json.dumps(info))
        with self.assertRaisesRegex(ValueError, 'Implementation inputs changed'):
            upstream('sta_ss',self.path)


if __name__ == '__main__':
    unittest.main(verbosity=2)

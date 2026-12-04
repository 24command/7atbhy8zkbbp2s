"""4.0.4 binary round-trip; set PHIGROS_404_IPA. UnityPy enables a second parser."""
import os
import struct
import sys
import tempfile
import unittest
from collections import Counter
from pathlib import Path
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import pause_offset_donor as donor
from native_os_donors import SerializedFile, ptr
from test_pause_offset_stock_scene import paths

try:
    import UnityPy
except ImportError:
    UnityPy = None


@unittest.skipUnless(os.getenv('PHIGROS_404_IPA'), 'requires stock 4.0.4 IPA')
class PauseOffsetDonor(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with ZipFile(os.environ['PHIGROS_404_IPA']) as ipa:
            cls.files = {n: ipa.read('Payload/Phigros.app/Data/' + n)
                         for n in ['level10', 'level12', *donor.RESOURCES]}
        cls.raw = donor.build(cls.files['level10'], cls.files['level12'])
        cls.out = SerializedFile(cls.raw)

    def test_stock_preservation_and_hierarchy(self):
        old = SerializedFile(self.files['level12'])
        new = self.out
        for oid, record in old.objects.items():
            if oid != 133:
                self.assertEqual(new.objects[oid], record, oid)
        i, host = new.objects[133]
        self.assertEqual(old.objects[133], (i, host[:52] + struct.pack('<I', 4) + host[56:104] + host[116:]))
        root_rect, = struct.unpack_from('<q', host, 108)
        rect = new.objects[root_rect][1]
        root, = struct.unpack_from('<q', rect, 4)
        self.assertEqual(new.objects[root][1][-1], 0)
        self.assertEqual(struct.unpack_from('<I', new.objects[root][1])[0], 1)
        self.assertEqual(rect[-52:-40], ptr(133))
        self.assertEqual(struct.unpack('<10f', rect[-40:]), (1, 0, 1, 0, -48, 36, 600, 144, 1, 0))
        prefix = 'PauseCanvas/Pause Bar/PhiModChartOffset'
        tree = paths(new)
        src_paths = paths(SerializedFile(self.files['level10']))
        stem = 'Canvas/FrameContainer/Frames/Play/Scroll View/Viewport/Content/Items/Offset'
        self.assertEqual({p[len(prefix):] for p in tree.values() if p.startswith(prefix)},
                         {p[len(stem):] for p in src_paths.values() if p.startswith(stem) and 'TipText' not in p})
        self.assertEqual(len(new.objects) - len(old.objects), 57)

    def test_install_is_fail_closed_and_only_writes_level(self):
        with tempfile.TemporaryDirectory() as tmp:
            data = Path(tmp)
            for name, value in self.files.items():
                (data/name).write_bytes(value)
            for name in self.files:
                (data/name).write_bytes(b'bad input')
                with self.assertRaises(ValueError):
                    donor.install(data)
                self.assertEqual((data/'level12').read_bytes(), b'bad input' if name == 'level12' else self.files['level12'])
                (data/name).write_bytes(self.files[name])
            donor.install(data)
            with self.assertRaises(ValueError):  # already installed; never append a second root
                donor.install(data)
            for name, value in self.files.items():
                self.assertEqual((data/name).read_bytes(), self.raw if name == 'level12' else value)

    @unittest.skipUnless(UnityPy, 'install UnityPy for independent serialized-file validation')
    def test_external_objects_and_all_cloned_components(self):
        def parse(raw):
            return next(iter(UnityPy.load(raw).files.values()))

        result = parse(self.raw)
        src = parse(self.files['level10'])
        old = parse(self.files['level12'])
        externals = [e.path for e in result.externals]
        self.assertEqual(externals, [e.path for e in old.externals])
        scripts = parse(self.files[externals[0]])
        fonts = parse(self.files[externals[3]])
        font = fonts.objects[50].read_typetree()
        self.assertEqual(font['m_Name'], 'Source Han Sans & Saira Hybrid-Regular')
        mat = fonts.objects[font['m_DefaultMaterial']['m_PathID']].read_typetree()
        tex = fonts.objects[font['m_Texture']['m_PathID']]
        self.assertEqual(tex.type.name, 'Texture2D')
        self.assertEqual(tex.read_typetree()['m_StreamData']['size'], 0)  # embedded, no resS
        self.assertEqual(mat['m_SavedProperties']['m_TexEnvs'][0][1]['m_Texture'], font['m_Texture'])
        shader = mat['m_Shader']
        self.assertEqual(fonts.externals[shader['m_FileID']-1].path, 'Library/unity default resources')
        builtins = parse(self.files['unity default resources'])
        self.assertEqual(builtins.objects[shader['m_PathID']].read_typetree()['m_ParsedForm']['m_Name'], 'GUI/Text Shader')

        root = 'PauseCanvas/Pause Bar/PhiModChartOffset'
        tree = paths(self.out)
        names = Counter()
        for oid, o in result.objects.items():
            if oid in old.objects:
                continue
            raw = o.get_raw_data()
            if o.type.name == 'GameObject':
                for ref in o.read_typetree()['m_Component']:
                    component = result.objects[ref['component']['m_PathID']]
                    self.assertEqual(donor.REF.unpack_from(component.get_raw_data()), (0, oid))
                continue
            if o.type.name == 'RectTransform':
                for c in o.read_typetree()['m_Children']:
                    self.assertEqual(result.objects[c['m_PathID']].read_typetree()['m_Father']['m_PathID'], oid)
            if o.type.name != 'MonoBehaviour':
                o.read_typetree()  # check built-in component structure
                continue
            go = donor.REF.unpack_from(raw)[1]
            self.assertTrue(tree[go].startswith(root + '/'))
            f, script_id = donor.REF.unpack_from(raw, 16)
            self.assertEqual(externals[f-1], 'globalgamemanagers.assets')
            typ = result.types[o.type_id]
            entry = result.script_types[typ.script_type_index]
            self.assertEqual((entry.local_serialized_file_index, entry.local_identifier_in_file), (f, script_id))
            self.assertTrue(any(t.script_id == typ.script_id and t.old_type_hash == typ.old_type_hash for t in src.types))
            kind = scripts.objects[script_id].read_typetree()['m_ClassName']
            names[kind] += 1
            if kind in ('Text', 'MultiLanguageText'):
                self.assertEqual(donor.REF.unpack_from(raw, 88), (4, 50))
                if kind == 'MultiLanguageText':
                    self.assertIn('谱面延时'.encode(), raw)
            if kind in ('Slider', 'Button'):
                slider = kind == 'Slider'
                event = 356 if slider else 308
                self.assertEqual(raw[event:], bytes(4))
                self.assertNotIn(b'ChangeOffset', raw)
                for pos, suffix in ([(300, '/Handle Slide Area/Handle'), (312, '/Fill Area/Fill'),
                                     (324, '/Handle Slide Area/Handle')] if slider else [(296, '')]):
                    f, target = donor.REF.unpack_from(raw, pos)
                    target_go = donor.REF.unpack_from(result.objects[target].get_raw_data())[1]
                    self.assertEqual((f, tree[target_go]), (0, tree[go] + suffix))
                if slider:
                    self.assertEqual(struct.unpack_from('<ffI', raw, 340), (-80, 120, 1))
        self.assertEqual(names, Counter(LeanPolygon=6, Text=3, MultiLanguageText=1, Slider=1, Image=1, Button=2))


if __name__ == '__main__':
    unittest.main()

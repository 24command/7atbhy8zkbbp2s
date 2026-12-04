"""Read-only 4.0.4 donor and pause-host checks; PHIGROS_404_IPA is the stock IPA."""
import os
import struct
import sys
import unittest
from pathlib import Path
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
from native_os_donors import SerializedFile, ptr, string


def paths(sf):
    """Resolve actual Transform parents rather than matching duplicate object names."""
    transforms = {}
    for tid, (index, transform) in sf.objects.items():
        if sf.types[index] not in (4, 224):
            continue
        go, = struct.unpack_from('<q', transform, 4)
        count, = struct.unpack_from('<I', transform, 52)
        parent, = struct.unpack_from('<q', transform, 60 + 12 * count)
        obj = sf.objects[go][1]
        components, = struct.unpack_from('<I', obj)
        offset = 8 + 12 * components
        size, = struct.unpack_from('<I', obj, offset)
        name = obj[offset + 4:offset + 4 + size].decode()
        transforms[tid] = (go, name, parent)

    def full(tid):
        _, name, parent = transforms[tid]
        return full(parent) + '/' + name if parent else name

    return {go: full(tid) for tid, (go, _, _) in transforms.items()}


@unittest.skipUnless(os.getenv('PHIGROS_404_IPA'), 'requires stock 4.0.4 IPA')
class StockPauseOffset(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with ZipFile(os.environ['PHIGROS_404_IPA']) as ipa:
            cls.setting, cls.level = (SerializedFile(ipa.read('Payload/Phigros.app/Data/level' + str(n)))
                                      for n in (10, 12))

    def test_offset_widgets_and_global_callbacks(self):
        sf = self.setting
        tree = paths(sf)
        root = 'Canvas/FrameContainer/Frames/Play/Scroll View/Viewport/Content/Items/Offset/'
        for component, leaf in [(743, 'OffsetSettingText'), (700, 'OffsetText'),
                                (714, 'OffsetSetting/OffsetSettingSlider'),
                                (697, 'OffsetSetting/SubButton'), (827, 'OffsetSetting/AddButton')]:
            owner, = struct.unpack_from('<q', sf.objects[component][1], 4)
            self.assertEqual(tree[owner], root + leaf)
        self.assertEqual(sf.objects[817][1][44:68], ptr(700) + ptr(714))
        for component, mode, delta in [(714, 1, 0), (697, 3, -1), (827, 3, 1)]:
            # One enabled persistent call to the scene's Setting component (#817).
            target_type = 'Setting, Assembly-CSharp' if component == 714 else ''
            event = (struct.pack('<I', 1) + ptr(817) + string(target_type) + string('ChangeOffset')
                     + struct.pack('<I', mode) + ptr(0) + string('UnityEngine.Object, UnityEngine')
                     + struct.pack('<ifIII', delta, 0, 0, 0, 2))
            self.assertTrue(sf.objects[component][1].endswith(event), component)

    def test_native_pause_host_is_not_continue_animation(self):
        sf = self.level
        tree = paths(sf)
        pause = sf.objects[182][1]
        host, = struct.unpack_from('<q', pause, 4)
        self.assertEqual(tree[host], 'PauseCanvas/Pause Bar')
        self.assertEqual(sf.objects[host][1][-1], 0)  # stock m_IsActive
        progress, = struct.unpack_from('<q', pause, 48)
        self.assertEqual(sf.objects[progress][1][80:92], ptr(host))  # progress.pauseBar
        self.assertIn('ContinuePrefab/Pause Bar', tree.values())


if __name__ == '__main__':
    unittest.main()

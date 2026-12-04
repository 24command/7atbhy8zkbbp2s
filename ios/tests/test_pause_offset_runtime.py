"""Cross-check the runtime's exact donor paths against packaged 4.0.4 objects."""
import os
from pathlib import Path
import re
import struct
import sys
import unittest
from zipfile import ZipFile

TESTS = Path(__file__).resolve().parent
SRC = TESTS.parent / 'PhiMod' / 'Sources'
sys.path.insert(0, str(TESTS.parent / 'tools'))
from native_os_donors import SerializedFile
from test_pause_offset_stock_scene import paths
import pause_offset_donor


class PauseOffsetRuntime(unittest.TestCase):
    @unittest.skipUnless(os.getenv('PHIGROS_404_IPA'), 'requires 4.0.4 IPA')
    def test_packaged_binding(self):
        with ZipFile(os.environ['PHIGROS_404_IPA']) as z:
            data = [z.read('Payload/Phigros.app/Data/level' + str(n)) for n in (10,12)]
        sf = SerializedFile(pause_offset_donor.build(*data)); tree = paths(sf)
        source = (SRC/'PMPauseOffset.mm').read_text(encoding='utf8')
        root = re.search(r'find\(r.call\(host,"get_transform"\),"([^"]+)"', source)[1]
        base = 'PauseCanvas/Pause Bar/' + root
        self.assertEqual(root,pause_offset_donor.ROOT)
        self.assertEqual(sum(path==base for path in tree.values()),1)
        self.assertFalse(any(path.endswith('/'+root) and path!=base for path in tree.values()))
        widgets = re.findall(r'part\((\w+),"([^"]+)","([^"]+)"\)',source)
        self.assertEqual({w[0] for w in widgets},{'Slider','Text','Minus','Plus'})
        for slot,path,kind in widgets:
            owner, = (go for go,name in tree.items() if name==base+'/'+path)
            payload, = (b for t,b in sf.objects.values() if sf.types[t]==114 and
                        struct.unpack_from('<q',b,4)[0]==owner and
                        pause_offset_donor.MONOS.get(struct.unpack_from('<q',b,20)[0])==kind)
            if kind in ('Slider','Button'):
                self.assertEqual(payload[356 if kind=='Slider' else 308:],bytes(4))
        self.assertIn('SetValueWithoutNotify',source)
        self.assertNotIn('ChangeOffset',source)

    def test_legacy_slider_configured_while_cold(self):
        source=(SRC/'PMPauseOffset.mm').read_text(encoding='utf8')
        bind=source.split('void bind(',1)[1].split('void tick(',1)[0]
        cold=bind.index('"get_activeSelf"')
        listeners=bind.index('!r.count(calls)')
        self.assertLess(cold,listeners)
        for prop in ('minValue','maxValue','wholeNumbers'):
            setter=bind.index('r.call(slider,"set_'+prop+'"')
            self.assertLess(listeners,setter)
            self.assertLess(setter,bind.index('r.call(slider,"get_'+prop+'"'))
        tick=source.split('void tick(',1)[1].split('void close(',1)[0]
        self.assertLess(tick.index('PMChartOffsetMilliseconds(row.key)'),tick.index('render(true)'))
        self.assertLess(tick.index('render(true)'),tick.index('active(row.get(Root),true)'))

    def test_hook_and_exit_boundaries(self):
        hook=(SRC/'PMHookBackend.mm').read_text(encoding='utf8')
        for entry in ('void onAwake(', 'void onDestroy('):
            start=hook.index(entry)
            self.assertLess(hook.index('pmchartoffset::clear();',start), hook.index('pmpauseoffset::clear();',start))
        self.assertIn('if(self==currentLevel){pmchartoffset::clear();',hook)
        runtime=(SRC/'PMChartOffsetRuntime.mm').read_text(encoding='utf8')
        guard=runtime.split('bool bound(P progress) {',1)[1].split('\n}',1)[0]
        self.assertIn('currentLevel()==active.level',guard)
        self.assertNotRegex(guard,r'\.alive\(|\.get<|mainGame\(')
        owns=runtime.split('bool owns(P progress)',1)[1].split('\n}',1)[0]
        self.assertLess(owns.index('!bound(progress)'),owns.index('r.alive('))
        for name in ('onPress','onPointerClick','onSubmit'):
            start=hook.index('void '+name+'('); body=hook[start:hook.index('pmpauseoffset::press(self',start)+len('pmpauseoffset::press(self')]
            self.assertLess(body.index('pmnativecoordinator::'),body.index('pmpauseoffset::press(self'))
        store=(SRC/'PMPauseOffset.mm').read_text(encoding='utf8')
        eligible=store.split('bool eligible() {',1)[1].split('\n}',1)[0]
        self.assertLess(eligible.index('!pmchartoffset::bound(pc)'),eligible.index('r.get<bool>(pc'))
        self.assertIn('try { hide(false);',store)  # final save must not preview the retired clock
        self.assertIn('UIApplicationWillResignActiveNotification',store)
        self.assertNotRegex(store,r'\bput\s*\(|SaveFloat|PMSetActiveChartOffsetMilliseconds')

if __name__=='__main__': unittest.main()

"""Run only the chart offset feature tests. Optional PHIGROS_404_FRAMEWORK is
an extracted, unmodified iOS 4.0.4 UnityFramework (never writes the binary).
"""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import uuid

TESTS = Path(__file__).resolve().parent
SRC = TESTS.parent / 'PhiMod' / 'Sources'


class ChartOffset(unittest.TestCase):
    @unittest.skipUnless(os.getenv('PHIGROS_404_FRAMEWORK'), 'requires stock 4.0.4 UnityFramework')
    def test_native_timing(self):
        blocks = {
            # Start.MoveNext: captured LevelStartInfo.chartAddressableKey -> AssetStore.Get
            0x1584D3C: '681a40f9 486100b4 152940f9',
            # chart.offset -> (file + GameInformation.offset) + static mainOffset -> info.offset
            0x1584FD4: '951240f9 954c00b4 011440bd',
            0x1584FF0: '221140bd 03ad40bd 2128231e 4128211e a12200bd',
            # SortForNoteWithFloorPosition -> SetCodeForNote (our hook) -> SetInformation
            0x15850B0: 'e00314aa c8f3ff97 e00314aa 4af3ff97 e00314aa 82f4ff97',
            # Progress.Update: latch info.offset -> _offset; use audioTime - _offset -> nowTime
            0x1593718: '681240f9 483400b4 002140bd 609a00bd',
            0x1593788: '004140bd 60ba00bd 619a40bd 0038211e 609200bd',
        }
        with open(os.environ['PHIGROS_404_FRAMEWORK'], 'rb') as f:
            for pc, words in blocks.items():
                with self.subTest(pc=hex(pc)):
                    f.seek(pc)
                    expected = bytes.fromhex(words)
                    self.assertEqual(f.read(len(expected)), expected)

    @unittest.skipUnless(sys.platform == 'darwin', 'requires macOS Foundation')
    def test_native_host(self):
        with tempfile.TemporaryDirectory() as tmp:
            host = Path(tmp) / 'host'
            def run(*args):
                subprocess.run(args, check=True)
            run(sys.executable, TESTS/'test_pause_offset_runtime.py')
            for case in ('PMChartOffsetClockTest.cpp','PMPauseOffsetEditTest.cpp'):
                run('clang++', '-std=c++17', TESTS/case, '-o', host)
                run(host)
            run('clang++', '-std=c++17', '-fobjc-arc', '-framework', 'Foundation', '-framework', 'CoreFoundation',
                TESTS/'PMChartOffsetIdentityTest.mm', SRC/'PMChartOffsetStore.mm', '-o', host)
            run(host)
            run('clang', '-std=c99', '-framework', 'CoreFoundation', TESTS/'PMChartOffsetPreferenceTest.c', '-o', host)
            domain = 'org.phimod.test.chart-offset.' + uuid.uuid4().hex
            for stage in ('write', 'edit', 'verify'):
                run(host, domain, stage)


if __name__ == '__main__':
    unittest.main()

"""Set PHIMOD_404_IPA to verify the native presentation contract locally."""
import os
from pathlib import Path
import plistlib
import re
import struct
import unittest
import zipfile


SOURCE = (Path(__file__).resolve().parents[1] / 'PhiMod/Sources/PMTapLoginPresentation.mm').read_text('utf-8')


class TapPresentation(unittest.TestCase):
    def test_scope_and_forwarding(self):
        self.assertIn('isEqualToString:@"4.0.4"', SOURCE)
        self.assertIn('strcmp(actual, types) == 0', SOURCE)
        self.assertIn('caller == route.caller && object_getClass(manager) == route.auth', SOURCE)
        self.assertIn('!get(phone, route.first)', SOURCE)
        self.assertIn('!get(phone, route.second)', SOURCE)
        self.assertEqual(SOURCE.count('method_setImplementation('), 1)
        self.assertIn('method_setImplementation(app,', SOURCE)
        self.assertIn('present(manager, method_getName(route.web), permissions, nil, nil, state);', SOURCE)
        self.assertIn('route.original(manager, cmd, permissions, state);', SOURCE)
        self.assertNotRegex(SOURCE, r'UIApplication|openURL|canOpenURL|NSURL|NSLog|WKWebView')

    @unittest.skipUnless(os.environ.get('PHIMOD_404_IPA'), 'local IPA required')
    def test_native_chooser(self):
        with zipfile.ZipFile(os.environ['PHIMOD_404_IPA']) as ipa:
            root = 'Payload/Phigros.app/'
            info = plistlib.loads(ipa.read(root + 'Info.plist'))
            self.assertEqual(info['CFBundleShortVersionString'], '4.0.4')
            image = ipa.read(root + 'Frameworks/UnityFramework.framework/UnityFramework')
        uuid = SOURCE.split('imageUUID[] = {')[1].split('}')[0]
        expected = bytes(int(x, 16) for x in uuid.split(','))
        offset = 32
        for _ in range(struct.unpack_from('<I', image, 16)[0]):
            cmd, size = struct.unpack_from('<II', image, offset)
            if cmd == 0x1B:
                self.assertEqual(image[offset + 8:offset + size], expected)
                break
            offset += size
        else:
            self.fail('Missing UnityFramework UUID')
        # ARM64 cbz w26, fallback / forward manager, permissions, state / bl app.
        caller = int(re.search(r'appReturn = (0x\w+)', SOURCE)[1], 16)
        self.assertEqual(image[caller-20:caller].hex(), 'da000034e00318aae20313aae30316aafde5ab94')
        # Second phone handler absent -> ordinary popup with nil optional arguments.
        self.assertEqual(image[0x1143510:0x1143514].hex(), 'fa0700b4')
        self.assertEqual(image[0x114360c:0x1143624].hex(), 'e00318aae20313aa030080d2040080d2e50316aa68e5ab94')


if __name__ == '__main__':
    unittest.main()

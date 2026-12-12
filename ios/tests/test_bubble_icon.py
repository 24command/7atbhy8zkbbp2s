from pathlib import Path
import unittest


SOURCES = Path(__file__).resolve().parents[1] / 'PhiMod' / 'Sources'
UI = (SOURCES / 'PhiModBootstrap.mm').read_text(encoding='utf-8')


class BubbleIconContracts(unittest.TestCase):
    def test_settings_use_single_local_image_copy(self):
        for action in ('chooseBubbleIcon', 'restoreDefaultBubbleIcon'):
            self.assertEqual(UI.count(f'action:@selector({action})'), 1)
        self.assertIn('initForOpeningContentTypes:@[UTTypeImage] asCopy:YES', UI)
        self.assertIn('picker.allowsMultipleSelection = NO', UI)
        self.assertIn('if (!url.isFileURL) return;', UI)

    def test_bounds_and_orientation_before_storage(self):
        decoder = (SOURCES / 'PMCoverImage.mm').read_text(encoding='utf-8')
        self.assertIn('kCGImageSourceCreateThumbnailWithTransform', decoder)
        self.assertIn('kCGImageSourceThumbnailMaxPixelSize', decoder)
        self.assertIn('readDataUpToLength:maxInput + 1', UI)
        self.assertLess(UI.index('input.length > maxInput'), UI.index('PMDecodeCoverData(input'))
        self.assertIn('PMBubbleIconSide = 156', UI)
        self.assertIn('format.scale = 1', UI)
        self.assertIn('bezierPathWithOvalInRect:', UI)
        self.assertIn('UIImagePNGRepresentation(icon)', UI)
        self.assertIn('png.length <= PMBubbleIconMaxBytes ? png : nil', UI)

    def test_late_or_failed_import_cannot_replace_reset(self):
        reset = UI.split('- (void)restoreDefaultBubbleIcon {')[1].split('- (void)chooseBubbleIcon')[0]
        self.assertIn('++self.bubbleIconRequest', reset)
        self.assertIn('removeObjectForKey:PMBubbleIconKey', reset)
        self.assertIn('[self refreshBubbleIcon]', reset)
        save = UI.index('setObject:png forKey:PMBubbleIconKey')
        self.assertLess(UI.index('if (request != self.bubbleIconRequest) return;'), save)
        self.assertLess(UI.index('if (!png.length)'), save)
        self.assertIn('[self refreshBubbleIcon]', UI[save:UI.index('- (void)buildInWindow:')])

    def test_rebuild_restores_image_or_default_on_existing_button(self):
        build = UI.split('- (void)buildInWindow:')[1].split('[self restoreBubblePosition]')[0]
        self.assertIn('[self refreshBubbleIcon]', build)
        self.assertIn('@selector(togglePanel)', build)
        self.assertIn('@selector(dragBubble:)', build)
        self.assertIn('dataForKey:PMBubbleIconKey', UI)
        self.assertIn('setBackgroundImage:icon', UI)
        self.assertIn('setTitle:icon ? nil : @"Φ"', UI)

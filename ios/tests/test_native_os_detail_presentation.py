"""Presentation-only boundaries plus optional local retail metadata/IL evidence."""
from pathlib import Path
import os
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / 'PhiMod/Sources/PMNativeOSDetail.mm').read_text('utf-8-sig')
HEADER = (ROOT / 'PhiMod/Sources/PMNativeOSDetail.hpp').read_text('utf-8-sig')
HELPER = (ROOT / 'PhiMod/Sources/PMNativeOSDetailPresentation.hpp').read_text('utf-8-sig')

class DetailPresentation(unittest.TestCase):
    def test_compatible_interface(self):
        self.assertEqual(HEADER.count('P coverSprite=nullptr, NSDictionary *presentation=nil'), 2)
        self.assertIn('bool tick(Runtime&, uint64_t visit);', HEADER)
        self.assertIn('bool tick(Runtime&, uint64_t visit, double elapsedSeconds);', HEADER)
        self.assertIn('std::chrono::steady_clock::now()', SOURCE)

    def test_cover_prepared_once_per_path(self):
        prepare = SOURCE[SOURCE.index('P prepareCover('):SOURCE.index('void restoreAT(')]
        self.assertLess(prepare.index('v.covers.find(key)'), prepare.index('CGImageSourceCreateWithURL'))
        self.assertIn('NSData *data=prepared;', prepare)
        self.assertIn('if(!data){', prepare)
        self.assertIn('v.covers.emplace(key,std::move(asset))', prepare)
        self.assertIn('"LoadImage"', prepare)
        self.assertIn('"Create",{"UnityEngine.Texture2D","UnityEngine.Rect","UnityEngine.Vector2","System.Single"}', prepare)
        self.assertIn('o.coverData.length<=32u*1024u*1024u', SOURCE)
        destroy = SOURCE[SOURCE.index('~Cover()'):SOURCE.index('struct Visit')]
        self.assertIn('sprite.get(),texture.get()', destroy)
        self.assertIn('"Destroy"', destroy)

    def test_frame_path_never_reads_or_uploads_cover(self):
        present = SOURCE[SOURCE.index('void present('):SOURCE.index('void validateRow(')]
        tick = SOURCE[SOURCE.index('bool tick('):SOURCE.index('void close(Runtime &r')]
        for token in ('prepareCover(', 'CGImage', 'LoadImage', 'Texture2D', 'dataWithContents', 'readFile', 'Sprite'):
            self.assertNotIn(token, present + tick)
        for guard in ('NSThread.isMainThread', 'current->id!=token', '&current->root.r!=&r', 'clock.advance'):
            self.assertIn(guard, tick)

    def test_native_difficulty_names_and_numbers_and_actual_at_object(self):
        bind = SOURCE[SOURCE.index('void bindPresentation('):SOURCE.index('void present(')]
        for token in ('addDifficulty(c,"difficulty")', 'addDifficulty(c,"level")',
                      'addDifficulty(slider,"difficultyText")', 'addDifficulty(slider,"levelText")',
                      'addDifficulty(info,"difficulty")', 'addDifficulty(info,"level")',
                      'i==3&&!o.showAT', 'member(r,info,"mainObject")',
                      'active(r,v.atObject.get(),false)'):
            self.assertIn(token, bind)
        self.assertNotIn('r.call(info,"SetActive"', bind)
        self.assertIn('within(r,v.root.get(),tr)', bind)
        self.assertIn('within(r,v.root.get(),text)', bind)
        for name in ('targetDifficulty', 'targetPosition', 'currentDifficulty', 'selectorPanel'):
            self.assertNotRegex(SOURCE, r'r\.put[^\n]*"'+name+'"')

    def test_lock_replaces_only_grade_and_never_takes_input(self):
        lock = SOURCE.split('void bindLock(',1)[1].split('void clearLocks(',1)[0]
        for token in ('member(r,info,"difficulty")','get_fontSize','get_rect','set_raycastTarget",false','setBool(r,grade,"set_enabled",false)'):
            self.assertIn(token, lock)
        self.assertNotIn('member(r,info,"level")',lock)
        self.assertIn('lock->wasEnabled',SOURCE.split('void clearLocks(',1)[1].split('void restoreAT(',1)[0])
        for fn in ('restorePresentation','dispose'):
            self.assertIn('clearLocks(r,v)', SOURCE.split('void '+fn+'(',1)[1].split('}',1)[0])

    def test_reset_before_native_update(self):
        update = SOURCE[SOURCE.index('bool update('):SOURCE.index('bool tick(')]
        self.assertLess(update.index('restorePresentation(r,v)'), update.index('bindC8(r,v'))
        self.assertIn('v.coverOverride&&!coverSprite', update) # restart stock C9 cover loads
        restore = SOURCE[SOURCE.index('void restorePresentation('):SOURCE.index('void bindPresentation(')]
        self.assertIn('entry->original', restore)
        self.assertIn('restoreAT(r,v)', restore)

    def test_unicode_modes_and_original_encoding(self):
        for value in ('@"normal"', '@"custom"', '@"scramble"', '@"characters"', '@"interval"'):
            self.assertIn(value, SOURCE)
        self.assertIn('rangeOfComposedCharacterSequenceAtIndex', SOURCE)
        self.assertIn('"get_Default"', SOURCE)
        self.assertIn('"GetEncoding",{"System.String"},{r.managedString(@"Shift-JIS")}', SOURCE)
        self.assertIn('entry->byteCount=presentation::originalByteCounts[i]', SOURCE)
        self.assertNotIn('UnityEngine","Random"', SOURCE)
        self.assertIn('originalInterval = 0.08', HELPER)
        self.assertIn('Mode::custom && !base)text.mode=presentation::Mode::normal', SOURCE)

    def test_no_gameplay_or_overlay_writes(self):
        for name in ('songsName', 'composer', 'charter', 'difficulty', 'levels', 'records', 'songInfo'):
            self.assertNotRegex(SOURCE, r'r\.put[^\n]*"'+name+'"')
        for token in ('UIKit', 'UILabel', 'PMMetal', 'Shader', 'SaveInt', 'SaveFloat'):
            self.assertNotIn(token, SOURCE)
        self.assertIn('const char *c9[]={"titleText","composerText"}', SOURCE)

    @unittest.skipUnless(os.environ.get('PHIGROS_404_ANALYSIS'), 'set PHIGROS_404_ANALYSIS for retail dump evidence')
    def test_retail_reflection_fields(self):
        dump = (Path(os.environ['PHIGROS_404_ANALYSIS']) / 'dump.cs').read_text('utf-8-sig')
        def body(cls):
            return re.search(r'^public class ' + cls + r'\b[^\n]*\n\{.*?^\}', dump, re.M | re.S)[0]
        contracts = {
            'Chapter8SelectMusicControl': ('Text songNameText;', 'Text songArtistText;', 'Text charterText;', 'Text difficulty;', 'Text level;'),
            'Chapter9SongDetailsControl': ('Text titleText;', 'Text composerText;', 'Image songCoverImage;'),
            'LevelBarController': ('LevelInfo[] levelInfos;',),
            'LevelInfo': ('RectTransform mainObject;', 'Text level;', 'Text difficulty;'),
            'LevelSliderController': ('Text levelText;', 'Text difficultyText;'),
        }
        for cls, fields in contracts.items():
            for field in fields:
                with self.subTest(cls=cls, field=field): self.assertIn(field, body(cls))
        self.assertNotIn('charter', body('Chapter9SongDetailsControl'))
        for signature in ('Encoding get_Default()', 'Encoding GetEncoding(string name)', 'string GetString(byte[] bytes, int index, int count)'):
            self.assertIn(signature, dump)

    @unittest.skipUnless(os.environ.get('SINMAI_DETAIL_IL'), 'run dump_detail_presentation_evidence.ps1 for local IL')
    def test_original_algorithm_evidence(self):
        il = Path(os.environ['SINMAI_DETAIL_IL']).read_text('utf-8-sig')
        for name in ('RandomMojibakeText::initialize', 'RandomMojibakeText::GetRandomMojibakeText',
                     'RandomMojibakeText/<UpdateText>d__8::MoveNext', 'MusicChainCardObejct::SetMusicData'):
            self.assertIn(name, il)
        for value in ('ldc.r4 0.08', 'ldc.i4.s 20', 'ldc.i4.s 15', 'ldstr "Shift-JIS"',
                      'System.Text.Encoding::get_Default()', '_titleTextScroll', '_noteDesignerNameText', '_artistNameTextScroll'):
            self.assertIn(value, il)
        alphabet = re.search(r'originalCharacters =\s*"([^"]+)"', HELPER)[1]
        self.assertIn('ldstr "' + alphabet + '"', il)

if __name__ == '__main__': unittest.main()

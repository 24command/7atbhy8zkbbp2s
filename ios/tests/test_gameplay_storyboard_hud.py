"""Pre-load/pre-apply contracts, not a post-set_text workaround."""
from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[1]/'PhiMod/Sources'
def src(name): return (ROOT/name).read_text('utf-8')
C=src('PMContentRuntime.mm');R=src('PMGameplayPresentationRuntime.inc')
H=src('PMRPEHudRuntime.inc');P=src('PMNativeOSGameplayPresentation.hpp')
class GameplayStoryboardHud(unittest.TestCase):
    def test_registration_filters_only_target_not_controller_or_chart(self):
        block=C.split('void afterChart(',1)[1].split('void beforeInformation(',1)[0]
        self.assertIn('if(allowsGameplayStoryboardHud(code))hudLines[code]=(int)i;',block)
        self.assertLess(block.index('uiControlLines.insert((int)i)'),block.index('if(allowsGameplayStoryboardHud(code))'))
        # No blanket chart early-return/filter: note-floor and identity repair remain.
        self.assertIn('for(NSDictionary*sourceLine in currentChart[@"judgeLineList"])',block)
        self.assertIn('for(const auto&entry:extras)',block)
        self.assertIn('ordered.push_back((int)i)',block)
    def test_bind_gate_precedes_native_discovery_and_wrapper(self):
        bind=H.split('void bindHud(',1)[1].split('void updateHud(',1)[0]
        gate=bind.index('if(code<1||code>7||!allowsGameplayStoryboardHud(code))return;')
        for op in ['target(r,hudLevel)', 'r.get<P>(ui,fields[code-1])', 'r.gchandle_new(element', 'newHudRect(', 'hudClip(', '"set_layer"', '"SetParent"', '"CanvasGroup"', 'r.children(']:
            self.assertLess(gate,bind.index(op),op)
    def test_update_gate_precedes_binding_event_load_and_all_display_writes(self):
        update=H.split('void updateHud(',1)[1].split('void validateHud(',1)[0]
        gate=update.index('if(code<1||code>7||!allowsGameplayStoryboardHud(code))return;')
        for op in ['hudBindings[code]', 'bindHud(', 'source[@"pmDecor"]', 'trackValue(', 'sourceLineAlpha(', '"set_localScale"', '"set_localEulerAngles"', '"set_localPosition"', '"set_alpha"', '"set_interactable"', '"set_blocksRaycasts"', '"set_color"']:
            self.assertLess(gate,update.index(op),op)
    def test_excluded_control_lines_do_not_fall_through_to_story_text_or_images(self):
        visual=C.split('void visuals(',1)[1]
        start=visual.index('if(uiControlLines.count(i))')
        end=visual.index('if(inertLineVisuals.count(i))',start)
        branch=visual[start:end]
        self.assertIn('binding!=hudLines.end()&&now>=0',branch)
        self.assertIn('continue;',branch)
        self.assertNotIn('updateStory(',branch)
        self.assertNotIn('trackValue(',branch)
        self.assertNotIn('textEvents',branch)
        self.assertLess(end,visual.index('bool story='))
    def test_reuses_attempt_slots_no_parallel_config_cache_or_error_fallback(self):
        gate=R.split('bool allowsGameplayStoryboardHud(',1)[1].split('void endGameplayPresentation',1)[0]
        self.assertIn('pmnativegameplay::allowsStoryboardHud(code,gameplayTextSlots[0].text,gameplayTextSlots[1].text)',gate)
        for forbidden in ['failed','playing','get_text','revision','NSDictionary','PMContentStore','r.call']:
            self.assertNotIn(forbidden,gate)
        self.assertIn('titleHudCode=6, difficultyHudCode=7',P)
        self.assertIn('return !title.ownsText()',P);self.assertIn('return !difficulty.ownsText()',P)
    def test_rebind_retries_failed_labels_without_changing_plan(self):
        block=C.split('void afterChart(',1)[1].split('// Match Android',1)[0]
        self.assertIn('releaseGameplayText(r,slot);slot.failed=false;',block)
        self.assertLess(block.index('releaseGameplayText'),block.index('clearHud(r)'))
        self.assertLess(block.index('clearHud(r)'),block.index('hudLevel=r.gchandle_new'))
        self.assertNotIn('beginGameplayPresentation',block)
    def test_retry_and_destroy_retire_wrappers_before_next_plan(self):
        begin=C.split('void levelBegin(',1)[1].split('void levelEnd(',1)[0]
        self.assertLess(begin.index('clearGameplayPresentation(r)'),begin.index('clearHud(r)'))
        self.assertLess(begin.index('clearHud(r)'),begin.index('beginGameplayPresentation(r)'))
        end=R.split('void endGameplayPresentation(',1)[1].split('void setGameplayPresentations(',1)[0]
        self.assertIn('clearGameplayPresentation(r)',end);self.assertIn('try{clearHud(r);}',end)
        clear=H.split('void clearHud(',1)[1].split('void bindHud(',1)[0]
        for op in ['releaseHudBinding(r,entry.second)','hudBindings.clear()','hudClips.clear()','hudLines.clear()','hudErrors.clear()','hudLevel=0']:
            self.assertIn(op,clear)
    def test_other_information_writers_are_not_storyboard_targets(self):
        # Metadata formatting and cut-in labels are not attachUI storyboard mods.
        pager=src('PMDifficultyPager.inc').split('void difficultyGameplayLabel(',1)[1].split('void difficultyIntro(',1)[0]
        self.assertIn('"levelUICont"',pager);self.assertIn('"songsLevel"',pager)
        story=C.split('void updateStory(',1)[1].split('void visuals(',1)[0]
        self.assertIn('r.call(v.graphic,"set_text"',story)
        self.assertNotIn('allowsGameplayStoryboardHud',story)
        self.assertIn('difficultyGameplayLabel(r,progress);',C)
        # Compatibility feature edits a LevelControl intro Text, NOT LevelUICont.
        features=src('PMRuntimeFeatures.mm')
        self.assertIn('r.get<P>(level,"songsLevel")',features)
        self.assertNotIn('allowsGameplayStoryboardHud',features)
if __name__=='__main__':unittest.main(verbosity=2)

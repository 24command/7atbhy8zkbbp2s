"""Source-level gameplay HUD contracts; runtime policy is exercised by the C++ test."""
from pathlib import Path
import re,unittest
ROOT=Path(__file__).resolve().parents[1]
def source(name): return (ROOT/'PhiMod/Sources'/name).read_text('utf-8')
R=source('PMGameplayPresentationRuntime.inc'); C=source('PMContentRuntime.mm'); H=source('PMHookBackend.mm'); O=source('PMNativeOSCoordinator.mm')
class GameplayContracts(unittest.TestCase):
    def test_normal_no_bind_no_read_no_restore(self):
        frame=R[R.index('void gameplayPresentationFrame'):]
        self.assertLess(frame.index('!slot.text.ownsText()||slot.failed'),frame.index('P level=target'))
        self.assertLess(frame.index('!gameplayTextSlots[0].text.ownsText()'),frame.index('gameplayPresentationClock.advance'))
        self.assertIn('if(!value || [mode isEqual:@"normal"])continue',R)
        self.assertNotIn('originalText',R);self.assertNotIn('get_text',R[:R.index('void gameplayPresentationFrame')])
    def test_bridge_is_independent(self):
        bridge=source('PMNativeOSSongPresentation.h')
        for s in ['if(spec.hasGameplay)', 'if(spec.gameplay.hasTitle)', 'if(spec.gameplay.hasDifficulty)', 'd[@"gameplay"]=[gameplay copy]']:
            self.assertIn(s,bridge)
        self.assertIn('config=gameplayPresentationPlans[levelID]',R)
        self.assertIn('row[@"presentation"][@"gameplay"]',R)
        self.assertNotIn('row[@"difficultyText"]',R)
    def test_mode_renderer_uses_original_hud_objects(self):
        for s in ['"levelUICont"','"songsName","songsLevel"','r.children(go,r.type("UnityEngine.UI","Text"))']:
            self.assertIn(s,R)
        hud=source('PMRPEHudRuntime.inc');self.assertIn('"songsName","songsLevel"',hud)
        visuals=C[C.index('void visuals('):]
        self.assertLess(visuals.index('GameplayTextTail'),visuals.index('difficultyGameplayLabel'))
        self.assertLess(visuals.index('GameplayTextTail'),visuals.index('updateHud('))
        self.assertIn('~GameplayTextTail(){gameplayPresentationFrame(r);}',visuals)
    def test_existing_feature_hook_still_renders_native_mode(self):
        hook=H[H.index('void onJudgeUpdate'):H.index('void onAddressableAudioUpdate')]
        self.assertLess(hook.index('pmfeatures::tick('),hook.index('pmcontent::gameplayPresentationFrame('))
    def test_only_text_mutation_no_score_shader_geometry(self):
        calls=re.findall(r'r\.call\([^\n]*?,"([^"]+)"',R)
        self.assertEqual(set(calls),{'get_text','set_text'})
        for s in ['r.put(', 'set_alpha', 'set_color', 'SetActive', 'set_material','set_localScale', 'PMMetal', 'SaveInt', 'UnityEngine","Random', 'dataWithContents']:
            self.assertNotIn(s,R)
    def test_retry_and_destroy_release_without_text_restore(self):
        clear=R[R.index('void releaseGameplayText'):R.index('std::vector<std::string> gameplayCharacters')]
        self.assertIn('r.gchandle_free(handle)',clear);self.assertIn('slot=GameplayTextSlot{}',clear)
        self.assertIn('gameplayPresentationClock={}',clear);self.assertNotIn('set_text',clear)
        begin=C[C.index('void levelBegin'):C.index('bool assetConstructor')]
        self.assertGreaterEqual(begin.count('clearGameplayPresentation(r)'),2)
        self.assertIn('beginGameplayPresentation(r)',begin)
        destroy=H[H.index('void onDestroy'):H.index('void onProgressStart')]
        self.assertLess(destroy.index('self!=currentLevel'),destroy.index('pmcontent::endGameplayPresentation'))
        self.assertLess(destroy.index('pmcontent::endGameplayPresentation'),destroy.index('pmfeatures::levelEnd'))
    def test_snapshot_scope_and_invalidation(self):
        self.assertIn('gameplayPresentationRevision!=PMContentStore.shared.revision',R)
        self.assertIn('plans.count?[plans copy]:nil',R)
        self.assertIn('pmcontent::setGameplayPresentations(p.bySong)',O)
        self.assertGreaterEqual(O.count('pmcontent::setGameplayPresentations(nil)'),2)
        self.assertIn('else {pmnativecoordinator::ordinaryChapter(key);setGameplayPresentations(nil);pmnativecoordinator::abortSelectorEntry(r);}',C)
        self.assertNotIn('setGameplayPresentations',O[O.index('void detach('):O.index('namespace {',O.index('void detach('))])
    def test_unicode_and_original_algorithm_reuse(self):
        for s in ['rangeOfComposedCharacterSequenceAtIndex','originalCharacters','originalInterval','originalSourceLength','PMOSMojibake(value,pmnativedetail::presentation::originalByteCounts[0])','steady_clock::now()']:
            self.assertIn(s,R)
        self.assertIn('PMNativeOSDetailPresentation.hpp',source('PMNativeOSGameplayPresentation.hpp'))
    def test_missing_labels_retry_and_failures_bounded(self):
        for s in ['if(!r.alive(level))continue','if(!labels||!r.array_length(labels))continue','if(stale)releaseGameplayText(r,slot)','slot.failed=true','r.array_length(labels)>64']:
            self.assertIn(s,R)
    def test_zero_handle_rejected_and_partial_bindings_released(self):
        bind=R[R.index('for(uintptr_t j=0;'):R.index('if(slot.labels.empty())continue;')]
        self.assertIn('uint32_t handle=r.gchandle_new(label,false);',bind)
        self.assertIn('if(!handle)throw std::runtime_error(',bind)
        self.assertLess(bind.index('if(!handle)throw'),bind.index('slot.labels.push_back(handle)'))
        self.assertIn('catch(...){r.gchandle_free(handle);throw;}',bind)
        self.assertIn('catch(const std::exception&e){releaseGameplayText(r,slot);slot.failed=true;',R)

if __name__=='__main__':unittest.main(verbosity=2)

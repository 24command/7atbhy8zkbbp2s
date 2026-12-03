from pathlib import Path
import unittest
R=Path(__file__).resolve().parents[1]/'PhiMod/Sources'
class CoveredPlay(unittest.TestCase):
 def test_existing_hooks_hold_while_native_load_can_progress(self):
  s=(R/'PMHookBackend.mm').read_text('utf-8')
  for name,gate in [('onProgressUpdate','blockProgress'),('onJudgeUpdate','blockJudge'),('onNoteManager','blockNotes')]:
   body=s.split('void '+name+'(P self,P mi){',1)[1].split('\n}',1)[0]
   self.assertIn('pmnativeblackplay::'+gate+'(R(),self)',body)
   self.assertLess(body.index('pmnativeblackplay::'),body.index('songinterruption::'))
  self.assertIn('pmnativeblackplay::levelAwake(R(),self)',s)
  self.assertIn('pmnativeblackplay::levelInformationReady(R(),self)',s)
  source=(R/'PMNativeOSBlackPlay.mm').read_text('utf-8')
  for contract in ['p->gate.load()', 'p->gate.ready(ready)', 'state!=3', 'state==2', 'get_isInitialized', 'state.fullPath==hash[i]', 'pmfeatures::preloadOpening', 'cut::ready(p->ticket)', 'p->r.call(p->progress,"Play"']:
   self.assertIn(contract,source)
  self.assertNotIn('StopAllCoroutines',source)
  self.assertIn('if(p->age>30){cut::cancel(p->ticket);finish(p,false)',source)
  self.assertIn('\"LevelBreak\",{\"System.String\"}',source)
 def test_movie_only_routes_after_success_and_revalidates_actual_info(self):
  s=(R/'PMNativeOSBlackPlay.mm').read_text('utf-8')
  covered=s.split('void onCovered(',1)[1].split('bool sample(',1)[0]
  self.assertIn('PMPresentTransitionMedia(p->moviePath,nil,0,-1,nil,nil,ended)',covered)
  self.assertIn('p->movieSkippable ? PMPresentSkippableCoveredMovie(p->moviePath,ended)',covered)
  skip=(R/'PMCoveredMovieSkip.inc').read_text('utf8')
  self.assertIn('PMPresentTransitionMedia(path,nil,0,-1,nil,nil,done)',skip)
  self.assertIn('self.load ||',skip)
  self.assertIn('_timeline.phase!=PMHeldTransition::Phase::Playing',skip);self.assertIn('[self finish:YES]',skip)
  self.assertIn('ended(NO)',covered)
  completion=covered.split('auto ended=',1)[1].split('};',1)[0]
  self.assertIn('!owns(p)||!p->gate.endMovie(completed)',completion)
  self.assertRegex(completion,r'if\(!completed\)\{fail\([^\n]*?;return;\}')
  self.assertLess(completion.index('if(!completed)'),completion.index('request(p)'))
  request=s.split('void request(',1)[1].split('void onCovered(',1)[0]
  self.assertLess(request.index('p->gate.load()'),request.index('require(p->arm(p->r,p->info)'))
  self.assertLess(request.index('require(p->arm(p->r,p->info)'),request.index('r.put(g,"levelStartInfo",p->info)'))
  self.assertLess(request.index('r.put(g,"levelStartInfo",p->info)'),request.index('load(p->r,12)'))
 def test_scene_value_not_a_boxed_int(self):
  s=(R/'PMNativeOSBlackPlay.mm').read_text('utf-8')
  self.assertIn('return sceneHandle(r,r.stat',s)
  self.assertIn('return sceneHandle(r,r.call',s)
  self.assertIn('protection failed at ',s)
  self.assertIn('||p->recovering)return;',s)
 def test_default_native_and_explicit_black_path(self):
  s=(R/'PMNativeOSCoordinator.mm').read_text('utf-8')
  self.assertIn('else started=scene::play',s)
  self.assertIn('if(black){resume(YES);return started;}',s)
  self.assertIn('pmnativeblackplay::begin',s)
  self.assertIn('songPresentation(first,card)',s)
  self.assertIn('songPresentation(e,detail)',s)
 def test_resources_not_merely_scene_loaded(self):
  s=(R/'PMNativeOSBlackPlay.mm').read_text('utf-8')
  for contract in ['p.initialized&&info&&p.r.get<bool>(info,"chartLoaded")','get_loadState','get_clip','ready.features=pmfeatures::preloadOpening','frame<=p->readyFrame','PMMetalShadersSetPreloadHold(true)','PMMetalShadersSetPreloadHold(false)']:
   self.assertIn(contract,s)
  self.assertIn('void sceneLoaded',s)
  body=s.split('void sceneLoaded',1)[1]
  self.assertNotIn('cut::ready',body)
if __name__=='__main__':unittest.main()

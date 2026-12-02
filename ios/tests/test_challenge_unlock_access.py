from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[1]
class ChallengeAccess(unittest.TestCase):
 def test_chapter_filter_uses_parent_and_membership(self):
  s=(ROOT/'PhiMod/Sources/PMUnlockRuntime.mm').read_text(encoding='utf-8')
  hidden=s[s.index('bool hiddenByChapter('):s.index('uint32_t aggregateOwner=')]
  self.assertIn('chapterBlocked(r,group,subject)',hidden)
  self.assertNotIn('opened(r,subject[@"id"])',hidden)
  access=s[s.index('bool selectorAccess('):s.index('bool blockChallengeButton(')]
  self.assertIn('"RemoveAt"',access);self.assertIn('"Add",{"SongSelectorItem"}',access)
  self.assertIn('restoreChallengeButtons(r)',access)
  self.assertIn('if(r.count(items)==0)',access)
 def test_buttons_recheck_selected_and_all_queued_slots(self):
  s=(ROOT/'PhiMod/Sources/PMUnlockRuntime.mm').read_text(encoding='utf-8')
  guard=s[s.index('bool blockChallengeButton('):s.index('void tick(')]
  for text in ('"selectButton"','"playButton"','"challengeSongItems"','"levelIndex"','"nowLevel"'):self.assertIn(text,guard)
  hook=(ROOT/'PhiMod/Sources/PMHookBackend.mm').read_text(encoding='utf-8')
  block=hook.split('void onSelector(',1)[1].split('void onSelectorOff(',1)[0]
  self.assertIn('access=pmunlock::selectorAccess(R(),self)',block)
  self.assertIn('||!access){pmnativecoordinator::abortSelectorEntry(R());return;}',block)
  self.assertLess(block.index('||!access){pmnativecoordinator::abortSelectorEntry(R());return;}'),block.rindex('orig<VoidFn>'))
  # The earlier occurrence is a deferred trampoline passed to the covered
  # coordinator, not an executed Update. Check its independent access fence too.
  coordinator=(ROOT/'PhiMod/Sources/PMNativeOSCoordinator.mm').read_text(encoding='utf-8')
  staged=coordinator.split('bool stageSelector(',1)[1].split('void detach(',1)[0]
  self.assertLess(staged.index('if(!pmunlock::selectorAccess(r,owner))'),staged.index('if(nativeUpdate)nativeUpdate()'))
  self.assertIn('if(cutTicket)cancelRouteCut();else abortSelectorEntry(r);',staged)
  self.assertIn('if(pmunlock::blockChallengeButton(R(),self))return true;',hook)
  self.assertIn('if(pmunlock::blockChallengeButton(R(),self))return;',hook)
  press=hook.split('void onPress(P self,P mi){',1)[1].split('void onPointerClick(',1)[0]
  self.assertLess(press.index('if(dispatchModButton(self))return;'),press.index('auto stock='))
  self.assertIn('orig<VoidFn>(h::button)(self,mi);',press)
  self.assertIn('if(!pmnativecoordinator::chapterPlay(R(),self,stock))stock();',press)
 def test_navigation_remains_independent(self):
  s=(ROOT/'PhiMod/Sources/PMUnlockRuntime.mm').read_text(encoding='utf-8')
  self.assertIn('r.put(item,"<Unlocked>k__BackingField",true)',s)
  self.assertIn('bool blocked=lockUIBlocked,playable=!blocked;',s)
if __name__=='__main__':unittest.main()

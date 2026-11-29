// Compile the production Gameplay<> controller, not a second state-machine model.
#include <algorithm>
#include <memory>
#include "../PhiMod/Sources/PMSongInterruptionState.hpp"
#include <array>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <functional>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
#define PM_SONG_INTERRUPTION_GAMEPLAY_TEST
#include "../PhiMod/Sources/PMSongInterruptionGameplay.inc"
using songinterruption::Entry;

struct FakeHost {
 using Object=int;
 struct Owner {int level=0,pc=0,scene=0;};
 struct Snapshot {bool canPause=true,canOver=true,stopJudge=false,playing=true;float now=159,audio=159.1f,wrapper=159.2f;};
 Snapshot state;
 int currentLevel=1,currentScene=7,roots=0,pauses=0,resumes=0,quits=0,protects=0,triggers=0,captures=0,ends=0;
 bool sound=true,playFlag=true,uiPlaying=false,uiBlocking=false,ready=true,denyTrigger=false,failPresentation=false;
 bool failAcquire=false,failCapture=false,failPause=false,failHold=false;
 int resumeFailures=0;
 bool audioLoaded=true,levelOver=false,leaving=false,levelBreak=false,inChallenge=false,secret=false,ending=false;
 int matchReads=0,liveReads=0,eligibilityReads=0,timeReads=0,dueReads=0;
 std::array<int,5> probes()const{return {matchReads,liveReads,eligibilityReads,timeReads,dueReads};}
 pmsonginterruption::Owner<std::shared_ptr<int>> uiState;
 int activeScene=7,levelProgress=11;
 bool checkNativeOwner=false;
 int beginCalls=0,completions=0,outcomeCancels=0;
 std::vector<std::string> events,errors;
 std::function<bool()> configuredGuard,playingGuard,freezeCallback;
 std::function<void()> configuredInvalidation,playingInvalidation,quitCallback,completedCallback;
 std::vector<std::string> calls;
 void arm(std::string id="installed-OS",int slot=3){assert(uiState.arm(std::make_shared<int>(1),id,slot,159,2));}
 void cancel(){uiState.cancelLaunch();}
 void configure(std::function<bool()>guard,std::function<void()>invalidated){configuredGuard=guard;configuredInvalidation=invalidated;}
 bool pending(){return uiState.pending();}
 bool begin(std::string id,int slot){
  auto previous=playingInvalidation;
  ++beginCalls;
  bool ok=uiState.begin(id,slot); // Actual PMBeginSongInterruption state, including destructive mismatch.
  auto ticket=uiState.ticket();
  uiPlaying=ok;uiBlocking=false;playingGuard=ok?configuredGuard:std::function<bool()>{};
  playingInvalidation=ok?configuredInvalidation:std::function<void()>{};
  if(previous)previous();return ok&&uiState.owns(ticket);
 }
 void invalidate(){uiState.retirePlaying();auto old=playingInvalidation;playingInvalidation={};uiPlaying=uiBlocking=false;if(old)old();}
 void end(){++ends;uiState.end();invalidate();}
 void acquire(Owner&o,int level,int pc){o={level,pc,currentScene};roots+=2;if(failAcquire||(checkNativeOwner&&(!level||!pc||!live(o))))throw std::runtime_error("acquire level/progress/scene");}
 void release(Owner&o){if(o.level)roots-=2;o={};}
 bool live(const Owner&o){++liveReads;return o.level&&o.level==currentLevel&&o.scene==currentScene&&(!checkNativeOwner||(o.pc==levelProgress&&o.scene==activeScene));}
 bool inScene(const Owner&o,int scene){return o.scene==scene;}
 bool matches(const Owner&o,Entry entry,int object){
  ++matchReads;
  int offset=entry==Entry::Progress?0:entry==Entry::Judge?1:entry==Entry::Audio?2:3;
  return object==o.pc+offset;
 }
 bool eligible(const Owner&){++eligibilityReads;return songinterruption::eligiblePlayback(
  {ready,audioLoaded,state.playing,playFlag,levelOver,leaving,levelBreak,inChallenge,secret,ending});}
 double time(const Owner&){++timeReads;return state.now;}
 bool due(double value){++dueReads;return uiPlaying&&playingGuard&&playingGuard()&&uiState.due(value);}
 void capture(Owner&,Snapshot&s){++captures;calls.push_back("capture");if(failCapture)throw std::runtime_error("capture");s=state;}
 void protect(){++protects;calls.push_back("protect");}
 void hold(const Owner&,const Snapshot&s){
  calls.push_back("hold");state.now=s.now;state.audio=s.audio;state.wrapper=s.wrapper;
  state.canPause=false;state.canOver=false;state.stopJudge=true;state.playing=false;
  if(failHold){failHold=false;throw std::runtime_error("partial hold");}
 }
 void pause(const Owner&){++pauses;calls.push_back("Pause");sound=false;playFlag=false;state.wrapper=-999;if(failPause){failPause=false;throw std::runtime_error("partial pause");}}
 void repauseIfPlaying(const Owner&o){if(playFlag)pause(o);}
 void resume(const Owner&,const Snapshot&s){
  ++resumes;calls.push_back("Seek");calls.push_back("PlayScheduled");sound=true;playFlag=true;
  if(resumeFailures){--resumeFailures;throw std::runtime_error("partial resume");}
  calls.push_back("restore flags");state=s;
 }
 bool blocking(){if(uiBlocking&&(!playingGuard||!playingGuard()))invalidate();return uiBlocking;}
 bool trigger(std::function<bool()>freeze,std::function<void()>completed,std::function<void()>quit){
  ++triggers;if(denyTrigger)return false;
  auto ticket=uiState.requestTrigger();if(!ticket)return false;
  freezeCallback=freeze;quitCallback=quit;completedCallback=completed;
  if(!uiState.frozen(ticket,freeze())){invalidate();return false;}
  if(failPresentation){invalidate();return false;}
  uiBlocking=true;return true;
 }
 void complete(const Owner&){++completions;}
 void cancelOutcome(const Owner&){++outcomeCancels;}
 void quit(){++quits;}
 void event(const char*stage,const Owner&){events.emplace_back(stage);}
 void error(const char*stage,const char*message){errors.push_back(std::string(stage)+": "+message);}
};
struct Run {
 FakeHost h;songinterruption::Gameplay<FakeHost> g{h};
 void bind(){h.arm();assert(g.begin(1,11,std::string("installed-OS"),3));}
 bool frame(Entry e=Entry::Progress,int self=11){return g.tick(e,self);}
};

int main(){int groups=0;
 // Replay the exact supplied device fields. levelBegan=0 is deliberately not a
 // requirement; genuine loaded/playing flags are shared with production NativeHost.
 {Run r;r.bind();r.h.state.now=159.015259f;r.h.state.audio=159.067f;r.h.state.wrapper=159.067f;
  assert(r.h.ready&&r.h.audioLoaded&&r.h.playFlag&&r.h.state.playing);
  assert(r.frame());assert(r.h.pauses==1&&r.h.triggers==1);++groups;}
 // Manual pause before the threshold keeps the song clock and ownership. Long
 // elapsed wall time is irrelevant until playback reaches the authored time.
 {Run r;r.bind();r.h.state.now=158.9f;r.h.state.playing=false;r.h.playFlag=false;
  for(int i=0;i<1000;i++)assert(!r.frame());assert(r.h.triggers==0&&r.h.roots==2);
  r.h.state.playing=true;r.h.playFlag=true;assert(!r.frame());r.h.state.now=159;
  assert(r.frame());assert(r.h.pauses==1&&r.h.triggers==1);++groups;}
 // Pause/focus callbacks may land after the time crossing but before the hook.
 // Catch up once on resume; never require equality to exactly159 or a second crossing.
 {Run r;r.bind();r.h.state.now=159.2f;r.h.state.playing=false;r.h.playFlag=false;
  assert(!r.frame());assert(r.h.triggers==0);r.h.state.playing=true;assert(!r.frame());
  r.h.playFlag=true;assert(r.frame());for(int i=0;i<5;i++)assert(r.frame());assert(r.h.triggers==1);++groups;}
 // Inactive app rejects the UI before freeze. Keep the same bound owner until
 // activation, even when its native clock has advanced past the threshold.
 {Run r;r.bind();r.h.state.now=159.015259f;r.h.denyTrigger=true;
  for(int i=0;i<5;i++)assert(!r.frame());assert(r.h.pauses==0&&r.h.roots==2);
  r.h.denyTrigger=false;r.h.state.now=160;assert(r.frame());assert(r.h.pauses==1);++groups;}
 {using songinterruption::PlaybackState;using songinterruption::eligiblePlayback;
  PlaybackState s{true,true,true,true};assert(eligiblePlayback(s));
  for(int i=0;i<10;i++){auto t=s;bool *fields[]={&t.chartLoaded,&t.audioLoaded,&t.playing,&t.audioPlaying,&t.levelOver,&t.leaving,&t.broken,&t.inChallenge,&t.secretCourse,&t.ending};*fields[i]=i>=4;assert(!eligiblePlayback(t));}++groups;}

 {Run r;assert(!r.g.begin(1,11,std::string("ordinary"),3));assert(!r.frame());assert(r.h.roots==0);++groups;}
 {Run r;r.h.arm();assert(!r.g.begin(1,11,std::string("wrong-installed-chart"),3));assert(!r.h.pending());assert(!r.frame());++groups;}
 {Run r;r.h.arm();assert(!r.g.begin(1,11,std::string("installed-OS"),2));assert(!r.h.pending());++groups;}
 {Run r;r.h.arm();r.h.cancel();assert(!r.g.begin(1,11,std::string("installed-OS"),3));assert(!r.frame());++groups;}
 {Run r;r.bind();r.h.state.now=158.99f;assert(!r.frame());assert(r.h.pauses==0);r.h.state.now=NAN;assert(!r.frame());++groups;}
 {Run r;r.bind();r.h.state.now=159;assert(r.frame());assert(r.h.pauses==1&&r.h.protects==1);assert(!r.h.sound);assert(!r.h.state.canPause&&!r.h.state.canOver&&r.h.state.stopJudge&&!r.h.state.playing);
  assert(r.h.state.now==159&&r.h.state.audio==159.1f&&r.h.state.wrapper==159.2f);assert(r.h.calls[0]=="capture"&&r.h.calls[1]=="protect");
  for(int n=0;n<6;++n){assert(r.frame());assert(r.frame(Entry::Judge,12));assert(r.frame(Entry::Audio,13));assert(r.frame(Entry::Notes,14));}
  assert(r.h.pauses==1&&r.h.triggers==1);++groups;}
 {Run r;r.bind();assert(!r.frame(Entry::Progress,21));assert(!r.frame(Entry::Judge,22));assert(!r.frame(Entry::Audio,23));assert(!r.frame(Entry::Notes,24));assert(r.h.triggers==0);++groups;}
 {Run r;r.bind();r.h.ready=false;assert(!r.frame());r.h.ready=true;r.h.state.playing=false;assert(!r.frame());assert(r.h.pauses==0);++groups;}
 {Run r;r.bind();assert(!r.frame(Entry::Judge,12));assert(r.h.triggers==0);assert(r.frame(Entry::Progress,11));assert(r.frame(Entry::Judge,12));assert(r.h.triggers==1);++groups;}
 {Run r;r.bind();assert(!r.frame(Entry::Audio,13));assert(!r.frame(Entry::Notes,14));assert(r.h.triggers==0);assert(r.frame());assert(r.frame(Entry::Audio,13));assert(r.frame(Entry::Notes,14));assert(r.h.triggers==1);++groups;}
 {Run r;r.bind();assert(r.frame());r.h.state.canPause=true;r.g.fence();assert(!r.h.state.canPause);++groups;}
 {Run r;r.bind();r.h.denyTrigger=true;assert(!r.frame());assert(r.h.pauses==0&&r.h.roots==2);r.h.denyTrigger=false;assert(r.frame());assert(r.h.pauses==1);++groups;}
 {Run r;r.bind();r.h.failCapture=true;assert(!r.frame());assert(r.h.pauses==0&&r.h.resumes==0&&r.h.roots==0);assert(r.h.sound);++groups;}
 {Run r;r.bind();r.h.failHold=true;assert(!r.frame());assert(r.h.resumes==1&&r.h.sound&&r.h.state.playing);assert(r.h.roots==0);++groups;}
 {Run r;r.bind();r.h.failPause=true;assert(!r.frame());assert(r.h.resumes==1&&r.h.sound&&r.h.state.playing);assert(r.h.protects==1&&r.h.roots==0);++groups;}
 {Run r;r.bind();r.h.failPresentation=true;assert(!r.frame());assert(r.h.resumes==1&&r.h.sound&&r.h.state.playing&&r.h.state.canPause);assert(r.h.calls[r.h.calls.size()-3]=="Seek"&&r.h.calls[r.h.calls.size()-2]=="PlayScheduled");assert(r.h.roots==0);++groups;}
 {Run r;r.bind();r.h.failPresentation=true;r.h.resumeFailures=2;assert(r.frame());assert(!r.h.sound&&r.g.holding());assert(r.frame(Entry::Judge,12));assert(!r.h.sound&&r.g.holding());assert(!r.frame());assert(r.h.sound&&r.h.state.playing&&!r.g.holding()&&r.h.roots==0);++groups;}
 {Run r;r.bind();assert(r.frame());auto lateQuit=r.h.quitCallback,lateInvalidated=r.h.playingInvalidation;auto lateFreeze=r.h.freezeCallback;
  r.g.end();assert(r.h.roots==0&&!r.g.holding());lateQuit();lateInvalidated();assert(!lateFreeze());assert(r.h.quits==0&&r.h.resumes==0);++groups;}
 {Run r;r.bind();assert(r.frame());auto oldQuit=r.h.quitCallback,oldInvalidated=r.h.playingInvalidation;auto oldGuard=r.h.playingGuard;
  r.h.arm();r.g.awake();assert(r.h.pending());r.h.currentLevel=2;r.h.currentScene=8;r.h.state=FakeHost::Snapshot{};r.h.playFlag=true;r.h.sound=true;
  assert(r.g.begin(2,21,std::string("installed-OS"),3));oldQuit();oldInvalidated();assert(!oldGuard());assert(r.h.resumes==0&&r.h.roots==2);
  assert(r.frame(Entry::Progress,21));assert(r.h.quits==0&&r.h.pauses==2);++groups;}
 {Run r;r.bind();assert(r.frame());r.h.currentLevel=2;assert(!r.frame());assert(r.h.resumes==0&&r.h.quits==0&&r.h.roots==0);++groups;}
 {Run r;r.bind();assert(r.frame());r.g.unloaded(999);assert(r.g.holding());r.g.unloaded(7);assert(!r.g.holding()&&r.h.roots==0&&r.h.resumes==0);++groups;}
 {Run r;r.bind();assert(r.frame());auto quit=r.h.quitCallback;r.h.completedCallback();quit();quit();assert(r.h.quits==1);assert(r.frame());++groups;}
 {Run r;r.bind();assert(r.frame());auto invalidated=r.h.playingInvalidation;r.h.invalidate();invalidated();assert(r.h.resumes==1&&r.h.roots==0);++groups;}
 {Run r;r.h.failAcquire=true;r.h.arm();assert(!r.g.begin(1,11,std::string("installed-OS"),3));assert(r.h.roots==0&&!r.h.uiPlaying);++groups;}
 {Run r;r.bind();assert(r.frame());assert(r.h.pauses==1);
  r.h.playFlag=true;r.h.sound=true;r.h.state.playing=true;r.h.state.canPause=true;r.h.state.canOver=true;r.h.state.stopJudge=false;
  r.h.state.now=170;r.h.state.wrapper=170;
  assert(r.frame(Entry::Audio,13));assert(r.h.pauses==2&&!r.h.playFlag&&!r.h.sound);
  assert(!r.h.state.playing&&!r.h.state.canPause&&!r.h.state.canOver&&r.h.state.stopJudge);
  assert(r.h.state.now==159&&r.h.state.wrapper==159.2f);
  for(int n=0;n<10;++n)assert(r.frame(Entry::Audio,13));assert(r.h.pauses==2);++groups;}
 // Pre-threshold hot hooks: not even identity field reads or scene queries.
 {Run r;r.bind();r.h.state.now=158.99f;const auto before=r.h.probes();
  for(int n=0;n<1000;++n){assert(!r.frame(Entry::Judge,12));assert(!r.frame(Entry::Audio,13));assert(!r.frame(Entry::Notes,14));}
  assert(r.h.probes()==before&&r.h.triggers==0&&r.h.captures==0);
  // Progress remains the sole trigger discovery point even at the threshold.
  r.h.state.now=159;assert(!r.frame(Entry::Judge,12));assert(r.h.probes()==before);assert(r.frame());++groups;}
 // Emulate the existing pre/original/post Progress hook ordering, not a frame cache.
 {for(float crossing:{159.f,159.125f}){
   Run r;r.bind();r.h.state.now=158.99f;int nativeProgress=0,futureJudgments=0,futureAudio=0,futureNotes=0;
   assert(!r.frame(Entry::Progress,11)); // Before native: threshold not reached.
   ++nativeProgress;r.h.state.now=crossing; // Native clock's FIRST >=159 sample.
   assert(r.frame(Entry::Progress,11)); // After native: freeze synchronously.
   assert(nativeProgress==1&&r.h.pauses==1&&r.h.state.now==crossing);
   if(!r.frame(Entry::Judge,12))++futureJudgments;
   if(!r.frame(Entry::Audio,13))++futureAudio;
   if(!r.frame(Entry::Notes,14))++futureNotes;
   assert(futureJudgments==0&&futureAudio==0&&futureNotes==0);
   assert(r.h.triggers==1&&r.h.state.now==crossing);
  }++groups;}
 // Fast path must NOT weaken exact identity or scene validation once held.
 {Run r;r.bind();assert(r.frame());auto before=r.h.probes();
  assert(!r.frame(Entry::Judge,22));assert(!r.frame(Entry::Audio,23));assert(!r.frame(Entry::Notes,24));
  assert(r.h.matchReads==before[0]+3&&r.h.liveReads==before[1]&&r.g.holding());
  before=r.h.probes();assert(r.frame(Entry::Judge,12));assert(r.frame(Entry::Audio,13));assert(r.frame(Entry::Notes,14));
  assert(r.h.matchReads==before[0]+3&&r.h.liveReads>before[1]);
  r.h.currentScene=8;assert(!r.frame(Entry::Judge,12));assert(!r.g.holding()&&r.h.roots==0&&r.h.resumes==0);++groups;}
 // Legacy reproduction using BOTH production Gameplay and PMBegin's actual Owner.
 // Awake may observe the entering level while the outgoing OS is still active.
 {Run r;r.h.checkNativeOwner=true;r.h.activeScene=6;r.h.arm("installed-vortex-IN",2);r.g.awake();
  assert(!r.g.begin(1,11,std::string("installed-vortex-IN"),2));
  assert(r.h.beginCalls==1&&!r.h.pending()&&!r.h.uiState.payload()&&r.h.roots==0);
  r.h.activeScene=7; // Native Awake/scene activation completes; consumed launch cannot be retried.
  assert(!r.g.begin(1,11,std::string("installed-vortex-IN"),2));assert(!r.frame());++groups;}
 // Correct hook lifecycle: keep pending through Awake and its early null pc; exact Begin only at Start.
 {Run r;r.h.checkNativeOwner=true;r.h.activeScene=6;r.h.levelProgress=0;
  r.h.arm("installed-vortex-IN",2);r.g.awake();
  assert(r.h.pending()&&r.h.beginCalls==0&&r.h.roots==0);
  r.h.levelProgress=11;r.h.activeScene=7; // Existing Progress.Start, after native Awake.
  assert(r.g.begin(1,11,std::string("installed-vortex-IN"),2));
  assert(r.h.beginCalls==1&&!r.h.pending()&&r.h.playingGuard());
  r.h.state.now=158.99f;assert(!r.frame());r.h.state.now=159;assert(r.frame());
  assert(r.h.events==std::vector<std::string>({"bound","due","freeze"}));
  const auto ticket=r.h.uiState.ticket();
  assert(r.h.uiState.firstDisplay(ticket,10,true,true));
  assert(!r.h.uiState.claimAlert(ticket,11.999,true));assert(r.h.uiState.claimAlert(ticket,12,true));
  assert(r.h.quits==0); // Timer never quits: sole validated user action must claim it.
  r.h.completedCallback();assert(r.h.uiState.claimQuit(ticket));r.h.quitCallback();r.h.quitCallback();assert(r.h.quits==1);++groups;}
 // Moving Begin does not soften exact installed ID / transport IN slot checks.
 {for(int mismatch=0;mismatch<2;++mismatch){Run r;r.h.arm("installed-vortex-IN",2);r.g.awake();
   assert(!r.g.begin(1,11,std::string(mismatch?"installed-vortex-IN":"vortex-group"),mismatch?3:2));
   assert(!r.h.pending()&&r.h.roots==0&&!r.frame());
  }++groups;}
 // Awake with a fully available host still must preserve pending until the single Start Begin.
 {Run r;r.h.checkNativeOwner=true;r.h.arm();r.g.awake();assert(r.h.pending()&&r.h.beginCalls==0);
  assert(r.g.begin(1,11,std::string("installed-OS"),3));assert(r.h.beginCalls==1&&r.frame());++groups;}
 // Diagnostic events are once per binding, including rejected trigger retries and held ticks.
 {Run r;r.bind();r.h.denyTrigger=true;
  for(int n=0;n<1000;++n)assert(!r.frame());
  assert(r.h.events==std::vector<std::string>({"bound","due"})&&r.h.errors.size()==1);
  r.h.denyTrigger=false;assert(r.frame());
  for(int n=0;n<1000;++n){assert(r.frame());assert(r.frame(Entry::Audio,13));}
  assert(r.h.events==std::vector<std::string>({"bound","due","freeze"})&&r.h.errors.size()==1);++groups;}
 // Due is observable even when native readiness rejects freezing; readiness can recover later.
 {Run r;r.bind();r.h.ready=false;
  for(int n=0;n<1000;++n)assert(!r.frame());
  assert(r.h.events==std::vector<std::string>({"bound","due"})&&r.h.triggers==0);
  r.h.ready=true;assert(r.frame());assert(r.h.events==std::vector<std::string>({"bound","due","freeze"}));++groups;}
 // A trigger/freeze is not completion, and user exit cannot overtake the barrier.
 {Run r;r.bind();assert(r.frame());assert(r.h.completions==0);
  r.h.quitCallback();assert(r.h.quits==0);r.h.completedCallback();r.h.completedCallback();
  assert(r.h.completions==1);r.h.quitCallback();r.h.quitCallback();assert(r.h.quits==1);++groups;}
 // Stale or failed UI cannot deliver a terminal success into this or another run.
 {Run r;r.bind();assert(r.frame());auto complete=r.h.completedCallback;
  r.h.invalidate();complete();assert(r.h.completions==0&&r.h.outcomeCancels==1);
  r.h.arm();r.g.awake();assert(r.g.begin(1,11,std::string("installed-OS"),3));
  complete();assert(r.h.completions==0);++groups;}
 {Run r;r.bind();r.h.failPresentation=true;assert(!r.frame());r.h.completedCallback();
  assert(r.h.completions==0&&r.h.outcomeCancels==1);++groups;}
 {Run r;r.bind();assert(r.frame());auto complete=r.h.completedCallback;r.g.end();complete();
  assert(r.h.completions==0&&r.h.quits==0);++groups;}
 std::cout<<groups<<" native gameplay groups passed\n";
}

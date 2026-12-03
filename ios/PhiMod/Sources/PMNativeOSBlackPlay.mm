#import "PMNativeOSBlackPlay.hpp"
#import "PMNativeOSTransition.hpp"
#import "PMUnlockMedia.h"
#import "PMNativeOSLoadError.h"
#import "PMDiagnostics.h"
#import "PMMetalShaders.h"
#include "PMIL2CPP.hpp"
#include "PMContentRuntime.hpp"
#include "PMRuntimeFeatures.hpp"
#import <UIKit/UIKit.h>
#include <memory>
#include <vector>
namespace pmnativeblackplay {
using pmbridge::Runtime;using pmbridge::P;namespace cut=pmnativeostran;
namespace {
constexpr const char *engine="UnityEngine";
struct AnimatorState {int name,path,fullPath;float normalized,length,speed,multiplier;int tag,loop;};
static_assert(sizeof(AnimatorState)==36,"stock 4.0.4 animator state");
struct Run {
 Runtime &r;Gate gate;cut::Ticket ticket=0;Arm arm=nil;Finished done=nil;
 std::vector<uint32_t> roots;P info=nullptr,previousInfo=nullptr,previousBG=nullptr;
 P level=nullptr,progress=nullptr,judge=nullptr,notes=nullptr,audio=nullptr;
 P anim[2]{};float speed[2]{};bool events[2]{},judgeStopped=false;
 NSString *moviePath=nil;bool movieSkippable=false;
 bool previousBGActive=false,restoreStartState=false;
 bool acquired=false,initialized=false,sampled=false,requested=false,recovering=false,closed=false,warmed=false;
 int scene=0,readyFrame=-1;double last=0,age=0;dispatch_source_t clock=nil;
 Run(Runtime &runtime,bool covered,bool wait,NSString *path)
  :r(runtime),gate(covered,wait,path!=nil),moviePath([path copy]){}
 P keep(P object){if(object){uint32_t h=r.gchandle_new(object,false);if(!h)throw std::runtime_error("Black play: object retention failed");roots.push_back(h);}return object;}
 ~Run(){if(clock)dispatch_source_cancel(clock);for(auto h:roots)r.gchandle_free(h);}
};
std::shared_ptr<Run> current;
template<class F> bool attempt(F work){@try{try{work();return true;}catch(const std::exception&e){PMDiagnosticsWrite(e.what());}}@catch(NSException*e){PMDiagnosticsWrite(e.reason.UTF8String);}return false;}
void require(bool yes,const char*why){if(!yes)throw std::runtime_error(why);}
int activeScene(Runtime&r){return sceneHandle(r,r.stat(r.type("UnityEngine.SceneManagement","SceneManager"),"GetActiveScene"));}
int objectScene(Runtime&r,P object){return sceneHandle(r,r.call(r.call(object,"get_gameObject"),"get_scene"));}
int sceneIndex(Runtime&r,int handle){return r.unbox<int>(r.stat(r.type("UnityEngine.SceneManagement","Scene"),"GetBuildIndexInternal",{"System.Int32"},{&handle}));}
void flag(Runtime&r,P object,const char*method,bool value){r.call(object,method,{"System.Boolean"},{&value});}
bool load(Runtime&r,int index){
 struct Parameters{int single=0,physics=0;} parameters;bool synchronous=false;
 return r.stat(r.type("UnityEngine.SceneManagement","SceneManager"),"LoadSceneAsyncNameIndexInternal",
 {"System.String","System.Int32","UnityEngine.SceneManagement.LoadSceneParameters","System.Boolean"},
 {nullptr,&index,&parameters,&synchronous})!=nullptr;
}
bool owns(const std::shared_ptr<Run>&p){return current==p&&!p->closed;}
bool bound(const Run&p){return p.acquired&&p.r.alive(p.level)&&p.r.alive(p.progress)&&p.r.get<P>(p.level,"progressControl")==p.progress&&objectScene(p.r,p.level)==p.scene;}
void restoreAnim(Run&p){for(int i=0;i<2;++i)if(p.r.alive(p.anim[i])){p.r.call(p.anim[i],"set_speed",{"System.Single"},{&p.speed[i]});flag(p.r,p.anim[i],"set_fireEvents",p.events[i]);}}
void finish(const std::shared_ptr<Run>&p,bool routed){
 if(!owns(p))return;
 p->closed=true;PMMetalShadersSetPreloadHold(false);auto done=p->done;p->done=nil;
 if(p->clock){dispatch_source_cancel(p->clock);p->clock=nil;}
 bool stillBound=false;if(routed)attempt([&]{stillBound=bound(*p);});
 if(routed&&stillBound){
  bool released=attempt([&]{restoreAnim(*p);p->r.put(p->judge,"stopJudge",p->judgeStopped);
   // No original Progress.Update ran while held. Preserve its fresh offset and
   // scheduling fields; native Play(true) restarts the ordinary countdown once.
   p->r.put(p->progress,"isPlaying",false);p->r.put(p->progress,"leave",false);
   bool yes=true;p->r.call(p->progress,"Play",{"System.Boolean"},{&yes});});
  if(!released){routed=false;PMDiagnosticsWrite("Black play: gameplay release failed; returning to selector");
   attempt([&]{p->r.call(p->progress,"LevelBreak",{"System.String"},{p->r.string_new("SongSelector")});load(p->r,7);});
   PMOSShowLoadError(@"谱面启动未能完成，已返回选曲。请导出诊断日志。");
  }else attempt([&]{if(p->r.alive(p->previousBG)&&p->r.get<P>(p->r.mainGame(),"background")!=p->previousBG)
    p->r.stat(p->r.type(engine,"Object"),"Destroy",{"UnityEngine.Object"},{p->previousBG});});
 }else if(!p->requested&&p->restoreStartState){attempt([&]{auto g=p->r.mainGame();p->r.put(g,"levelStartInfo",p->previousInfo);p->r.put(g,"background",p->previousBG);if(p->r.alive(p->previousBG))flag(p->r,p->previousBG,"SetActive",p->previousBGActive);});}
 if(routed&&!stillBound)routed=false;
 current.reset();if(done)done(routed);
}
void fail(const std::shared_ptr<Run>&p,NSString*why){
 if(!owns(p)||p->recovering)return;p->recovering=true;p->age=0;
 PMDiagnosticsWrite(why.UTF8String);
 if(!p->requested){
  const bool playingMovie=p->gate.phase==Phase::PlayingMovie;
  p->gate.fail(); // Retire callbacks before cancelling the owned media/cut.
  if(playingMovie)PMCancelUnlockMedia();
  cut::cancel(p->ticket);finish(p,false);PMOSShowLoadError(why);return;
 }
 // Never reveal/advance a partially loaded chart on a timeout. Route back under
 // the same opaque cut. Score hooks never see a completed attempt.
 attempt([&]{if(bound(*p))p->r.call(p->progress,"LevelBreak",{"System.String"},{p->r.string_new("SongSelector")});});
 bool accepted=false;attempt([&]{accepted=load(p->r,7);});
 if(!accepted){cut::cancel(p->ticket);finish(p,false);}
 PMOSShowLoadError(why);
}
void request(const std::shared_ptr<Run>&p){
 if(!owns(p)||p->requested||!p->gate.load())return;
 if(!attempt([&]{
  require(p->arm(p->r,p->info),"Black play: launch identity changed");
  auto &r=p->r;auto g=r.mainGame();
  p->previousInfo=p->keep(r.get<P>(g,"levelStartInfo"));p->previousBG=p->keep(r.get<P>(g,"background"));
  if(r.alive(p->previousBG))p->previousBGActive=r.unbox<bool>(r.call(p->previousBG,"get_activeSelf"));
  p->restoreStartState=true;r.put(g,"levelStartInfo",p->info);
  // Native Level.Start owns background instantiation and its yielding blur load.
  p->r.put<P>(g,"background",nullptr);
  if(p->r.alive(p->previousBG))flag(p->r,p->previousBG,"SetActive",false);
  p->requested=true;
  if(!load(p->r,12)){p->requested=false;throw std::runtime_error("Black play: native Level scene load rejected");}
  PMDiagnosticsWrite("Black play: Level load requested under owned cut");
 }))fail(p,@"谱面黑屏加载未能启动，已取消此次开始。");
}
void onCovered(std::shared_ptr<Run> p){
 if(!owns(p)||!p->gate.cover())return;
 if(!p->moviePath){request(p);return;}
 if(!p->gate.startMovie())return;
 // The presenter's load marker also fires on decode failure. Only its final
 // completion distinguishes successful playback, so leave its loader nil.
 auto ended=^(BOOL completed){
  if(!owns(p)||!p->gate.endMovie(completed))return;
  if(!completed){fail(p,@"章节视频播放失败或已中断，已取消此次开始。");return;}
  p->age=0;
  request(p);
 };
 BOOL accepted=p->movieSkippable ? PMPresentSkippableCoveredMovie(p->moviePath,ended) :
     PMPresentTransitionMedia(p->moviePath,nil,0,-1,nil,nil,ended);
 if(!accepted)ended(NO);
}
bool sample(Run&p){
 for(P a:p.anim)if(!p.r.alive(a)||!p.r.unbox<bool>(p.r.call(a,"get_enabled"))||!p.r.unbox<bool>(p.r.call(a,"get_isInitialized")))return false;
 if(p.r.unbox<bool>(p.r.call(p.r.get<P>(p.level,"backgroundCamera"),"get_enabled")))return false;
 if(p.sampled)return true;
 const int hash[]={-154042469,314589538};int layer=0;float end=1,zero=0;
 for(int i=0;i<2;++i){
  p.r.call(p.anim[i],"Play",{"System.Int32","System.Int32","System.Single"},{(void*)&hash[i],&layer,&end});
  p.r.call(p.anim[i],"Update",{"System.Single"},{&zero});
  auto state=p.r.unbox<AnimatorState>(p.r.call(p.anim[i],"GetCurrentAnimatorStateInfo",{"System.Int32"},{&layer}));
  require(state.fullPath==hash[i]&&std::isfinite(state.normalized)&&state.normalized>=.999f,"Black play: stock animator final pose did not settle");
 }
 P intro=p.r.get<P>(p.level,"levelInformationIntro");if(p.r.alive(intro))flag(p.r,intro,"SetActive",false);
 p.sampled=true;return true;
}
Readiness readiness(Run&p){
 Readiness ready;ready.scene=bound(p)&&activeScene(p.r)==p.scene;if(!ready.scene)return ready;
 P info=p.r.get<P>(p.level,"levelInformation");ready.chart=p.initialized&&info&&p.r.get<bool>(info,"chartLoaded");
 if(!ready.chart)return ready;
 P audio=p.audio;P clip=audio?p.r.get<P>(audio,"clipFile"):nullptr;
 if(audio&&p.r.get<bool>(audio,"loadOver")&&p.r.alive(clip)){
  P source=p.r.get<P>(audio,"audioSource");int state=p.r.enumValue(p.r.call(clip,"get_loadState"),"UnityEngine.AudioDataLoadState");
  require(state!=3,"Black play: audio clip failed to load");
  ready.audio=state==2&&p.r.alive(source)&&p.r.call(source,"get_clip")==clip;
 }
 ready.visuals=sample(p);
 ready.features=pmfeatures::preloadOpening(p.r,p.level);
 if(ready.visuals&&!p.warmed){
  // Pre-create only the opening storyboard content. Judgment/NoteManager stays
  // gated; this is the existing display-only renderer, not a simulated play tick.
  float old=p.r.get<float>(p.progress,"nowTime");p.r.put(p.progress,"nowTime",0.f);
  try{pmcontent::visuals(p.r,p.progress);p.r.put(p.progress,"nowTime",old);}catch(...){p.r.put(p.progress,"nowTime",old);throw;}
  p.warmed=true;
 }
 return ready;
}
void tick(const std::shared_ptr<Run>&p){
 if(!owns(p))return;
 double now=NSProcessInfo.processInfo.systemUptime,dt=now-p->last;p->last=now;
 if(UIApplication.sharedApplication.applicationState!=UIApplicationStateActive)return;
 if(dt>=0&&dt<1)p->age+=dt;
 if(p->recovering){
  if(p->age>30){cut::cancel(p->ticket);finish(p,false);PMOSShowLoadError(@"返回选曲超时，已移除黑屏遮罩。请重新进入章节并导出诊断日志。");return;}
  if(!attempt([&]{if(sceneIndex(p->r,activeScene(p->r))==7){cut::cancel(p->ticket);finish(p,false);}}))return;
  return;
 }
 // The presenter owns foreground decode, stall and playback deadlines.
 if(p->gate.phase==Phase::PlayingMovie)return;
 if(p->age>120){fail(p,@"谱面预加载超时，未提前显示未准备完成的谱面。");return;}
 if(!p->requested||!p->gate.covered)return;
 if(!attempt([&]{
  auto ready=readiness(*p);
  if(ready.scene&&p->gate.waitReady&&!(ready.chart&&ready.audio&&ready.visuals&&ready.features))return;
  if(!ready.scene)return;
  int frame=p->r.unbox<int>(p->r.stat(p->r.type(engine,"Time"),"get_frameCount"));
  if(p->readyFrame<0){p->readyFrame=frame;return;}
  if(frame<=p->readyFrame)return;
  if(p->gate.ready(ready)){
   PMDiagnosticsWrite("Black play: chart/audio/opening visuals ready; beginning stock CutIn");
   require(cut::ready(p->ticket),"Black play: reveal handoff rejected");
  }
 }))fail(p,@"谱面预加载失败，已停止此次开始。请导出诊断日志。");
}
}
bool begin(Runtime&r,void*prefab,void*info,bool covered,bool wait,Arm arm,Finished done,NSString *coveredMoviePath,bool movieSkippable){
 if(!NSThread.isMainThread||current||cut::active()||!r.alive(prefab)||!info||!arm||!done)return false;
 if(coveredMoviePath&&!coveredMoviePath.isAbsolutePath)return false;
 auto p=std::make_shared<Run>(r,covered,wait,coveredMoviePath);p->arm=[arm copy];p->done=[done copy];p->movieSkippable=movieSkippable;
 if(!attempt([&]{p->info=p->keep(info);}))return false;
 current=p;PMMetalShadersSetPreloadHold(true);p->last=NSProcessInfo.processInfo.systemUptime;
 p->ticket=cut::begin(r,prefab,false,false,^(cut::Ticket){onCovered(p);},^(cut::Ticket,bool ok){if(!owns(p))return;if(ok&&p->gate.finish())finish(p,true);else if(!p->recovering)fail(p,@"黑屏过渡中断，已取消此次开始。");});
 if(!p->ticket){PMMetalShadersSetPreloadHold(false);current.reset();return false;}
 if(!p->gate.loadCovered)request(p);
 p->clock=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_main_queue());
 dispatch_source_set_timer(p->clock,DISPATCH_TIME_NOW,NSEC_PER_SEC/60,NSEC_PER_MSEC*2);
 std::weak_ptr<Run> weak=p;dispatch_source_set_event_handler(p->clock,^{if(auto owner=weak.lock())tick(owner);});dispatch_resume(p->clock);return true;
}
void levelAwake(Runtime&r,void*level){auto p=current;if(!p||p->requested==false||&p->r!=&r||p->acquired||p->recovering)return;
 const char *stage="launch identity";
 if(!attempt([&]{
  require(r.get<P>(r.mainGame(),"levelStartInfo")==p->info,"Black play: a different chart arrived");
  stage="Level scene binding";
  p->level=p->keep(level);p->scene=objectScene(r,level);require(sceneIndex(r,p->scene)==12,"Black play: not the native Level scene");
  stage="gameplay owners";
  p->progress=p->keep(r.get<P>(level,"progressControl"));p->judge=p->keep(r.get<P>(level,"judgeControl"));
  require(r.alive(p->progress)&&r.alive(p->judge),"Black play: missing gameplay owners");
  p->audio=p->keep(r.get<P>(p->progress,"audioSource"));
  p->notes=p->keep(r.get<P>(p->judge,"noteUpdateManager"));
  p->judgeStopped=r.get<bool>(p->judge,"stopJudge");
  for(int i=0;i<2;++i){
   stage=i?"UI animator freeze":"game canvas animator freeze";
   p->anim[i]=p->keep(r.get<P>(level,i?"uIAnimator":"gameCanvasAnimator"));
   p->speed[i]=r.unbox<float>(r.call(p->anim[i],"get_speed"));p->events[i]=r.unbox<bool>(r.call(p->anim[i],"get_fireEvents"));
   float zero=0;r.call(p->anim[i],"set_speed",{"System.Single"},{&zero});flag(r,p->anim[i],"set_fireEvents",false);
  }
  stage="progress and judgment freeze";
  r.put(p->progress,"isPlaying",false);r.put(p->judge,"stopJudge",true);p->acquired=true;
  PMDiagnosticsWrite("Black play: Level loading protection acquired");
 })){
  PMDiagnosticsWrite((std::string("Black play: protection failed at ")+stage).c_str());
  fail(p,@"无法建立谱面加载保护，已取消此次开始。");
 }
}
void levelInformationReady(Runtime&r,void*level){auto p=current;if(p && &p->r==&r&&p->level==level)p->initialized=true;}
void levelDestroyed(Runtime&r,void*level){auto p=current;if(p && &p->r==&r&&p->level==level&&!p->recovering)fail(p,@"谱面加载过程中场景已退出。");}
bool blockProgress(Runtime&r,void*progress){auto p=current;return p && &p->r==&r&&p->progress==progress&&p->gate.hold();}
bool blockJudge(Runtime&r,void*judge){auto p=current;return p && &p->r==&r&&p->judge==judge&&p->gate.hold();}
bool blockNotes(Runtime&r,void*notes){
 auto p=current;if(!p || &p->r!=&r || !p->gate.hold())return false;
 if(p->notes==notes && notes)return true;
 if(!p->notes && notes && p->progress){
  bool matches=false;attempt([&]{matches=r.get<P>(notes,"progressControl")==p->progress;if(matches)p->notes=p->keep(notes);});
  return matches;
 }
 return false;
}
void sceneLoaded(Runtime&r,int scene,int mode){
 auto p=current;if(!p||&p->r!=&r||mode!=0)return;
 if(!p->requested){
  if(p->moviePath)fail(p,@"章节视频启动流程被其他场景切换中断。");
  return;
 }
 int index=sceneIndex(r,scene);
 if(index!=12&&!(p->recovering&&index==7))fail(p,@"谱面加载被其他场景切换中断。");
}
bool active(){return bool(current);}
}

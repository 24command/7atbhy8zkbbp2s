#import "PMDifficultyMetadata.h"
#include "PMIL2CPP.hpp"
#include "PMCustomScoreRuntime.hpp"
#include "PMChartOffsetRuntime.hpp"
#include "PMPauseOffset.hpp"
#import "PMDoorRun.h"
#import "PMStoryCueRun.h"
#import "PMSongInterruption.h"
#import "PMContentStore.h"
#import "PMUnlockMedia.h"
#import "PMChapterOS.h"
#include "PMNativeOSCoordinator.hpp"
#include "PMNativeOSBlackPlay.hpp"
#include "../Core/PMBuildInfo.hpp"
#import "PMHookBackend.h"
#import "PMSettings.h"
#import "PMRuntime.h"
#import "PMDiagnostics.h"
#import <UIKit/UIKit.h>
#include "PMIL2CPP.hpp"
#include "PMSongInterruptionGlitch.inc"
#include "PMOptions.hpp"
#include "PMChallengeRun.hpp"
#include "PMSecretCourseRuntime.hpp"
#include "PMSceneUI.hpp"
#include "PMNativeOSScene.hpp"
#include "PMHPLife.hpp"
#include "PMChartModes.hpp"
#include "PMPractice.hpp"
#include "PMPracticePreview.hpp"
#include "PMContentRuntime.hpp"
#include "PMRuntimeFeatures.hpp"
#include "PMRPENBlocking.hpp"
#include "PMUnlockRuntime.hpp"
#include "../Core/PMFlowCore.hpp"
#include "../Core/PMHoldTail.hpp"
#include "../Core/PMHookProtocol.hpp"
#include "../Core/PMHookManifest.hpp"
#include <atomic>
#include <memory>
#include <set>
#include <sstream>
#include <cstdio>
#include <cstdarg>
#include <chrono>
#include "../Core/PMTimedLife.hpp"
#include <cmath>
#include <functional>
#include <cstdlib>
#include "PMExtraSongGameplay.inc"
namespace {
using pmbridge::P;
using pmbridge::Runtime;
namespace h=phimod::hooks;
__attribute__((used)) static const char PMGameplayProtocol[16]="PMGameplay-v2";
__attribute__((used)) static const char PMGameplayBuild[]="PMGameplay-contract-v2-91-ios404";
__attribute__((used)) static const char PMGameplayBuild405[]="PMGameplay-contract-v2-91-ios405";
struct V3{float x,y,z;};
struct V2{float x,y;};
struct Color{float r,g,b,a;};
std::unique_ptr<Runtime> rt;
P gateways[h::Count]{};
std::unique_ptr<phimod::Session> attempt;
std::atomic<bool> guard{false};
 bool ready=false,broken=false,inResult=false,resultPresented=false,levelOverStarted=false,loadingMaskCleared=false;
phimod::Options frozenOptions;
uint32_t progressRoot=0,scoreRoot=0;
  std::set<float> registered;
std::string lastError="Backend not installed";
bool judgeUpdateSeen=false;
uint64_t progressUpdateCalls=0,judgeUpdateCalls=0,levelCodesCalls=0,levelInfoCalls=0;
std::chrono::steady_clock::time_point lastProgressHeartbeat{},lastJudgeHeartbeat{};
bool diagHaveState=false,diagLastPlaying=false,diagLastLeave=false,diagLastLevelBreak=false,diagLastLevelOver=false,diagLastCanLevelOver=false;
float diagLastNow=0;
int diagLastFrame=-1;
unsigned installAttempts=0;
// All runtime reflection and gameplay callbacks are Unity main-thread only.
// Persistence callbacks only load the atomic guard and invoke their gateway.
Runtime &R(){if(!rt||![NSThread isMainThread])throw std::runtime_error("Unity main thread required");return *rt;}
template<class T>T orig(h::Index i){return reinterpret_cast<T>(gateways[i]);}
using VoidFn=void(*)(P,P);
using JudgeFn=bool(*)(P,P);
using PerfectFn=void(*)(P,float,float,V3,bool,P);
void diagf(const char *format,...){
 char buffer[768];va_list args;va_start(args,format);vsnprintf(buffer,sizeof(buffer),format,args);va_end(args);PMDiagnosticsWrite(buffer);
}
void reportRuntimeBuild(){
 Dl_info image{};dladdr(reinterpret_cast<const void*>(&reportRuntimeBuild),&image);
 diagf("PhiMod runtime build=%s settings=%s compiled=%s %s image=%s",phimod::buildRevision,phimod::settingsRevision,__DATE__,__TIME__,image.dli_fname?image.dli_fname:"unknown");
 unsigned copies=0;for(uint32_t i=0;i<_dyld_image_count();++i){const char*name=_dyld_get_image_name(i);const char*leaf=name?strrchr(name,'/'):nullptr;if(leaf&&!strcmp(leaf+1,"PhiMod")){++copies;diagf("PhiMod loaded image: %s",name);}}
 if(copies>1)diagf("WARNING: %u PhiMod images loaded; check duplicate framework packaging",copies);
}
// Capture the synchronous controller responsible for a native Miss; no rule changes.
P diagnosticJudgeControl=nullptr;unsigned missDiagnosticCount=0;
struct DiagnosticJudgeScope{P previous;explicit DiagnosticJudgeScope(P control):previous(diagnosticJudgeControl){diagnosticJudgeControl=control;}~DiagnosticJudgeScope(){diagnosticJudgeControl=previous;}};
void diagnoseNativeMiss(float code){
 if(missDiagnosticCount++>=32)return;
 try{auto&r=R();P control=diagnosticJudgeControl;
  if(!control){diagf("Native Miss code=%.3f source=outside-note-Judge",code);return;}
  P note=r.get<P>(control,"noteInfor"),progress=r.get<P>(control,"progressControl"),line=r.get<P>(control,"judgeLine");
  int type=r.get<int>(note,"type"),count=r.get<int>(line,"numOfFingers");float now=r.get<float>(progress,"nowTime"),start=r.get<float>(note,"realTime"),duration=r.get<float>(note,"holdTime"),x=r.get<float>(note,"positionX");
  float nearest=99999;P fingers=r.get<P>(line,"fingerPositionX");for(int i=0;fingers&&i<count&&uintptr_t(i)<r.array_length(fingers);++i){float position=r.unbox<float>(r.arrayAt(fingers,i));if(std::isfinite(position))nearest=std::min(nearest,std::fabs(position-x));}
  diagf("Native Miss code=%.3f type=%d line=%d time=%.6f now=%.6f deltaMs=%.2f duration=%.6f fingers=%d nearestX=%.5f lineAngle=%.3f",code,type,r.get<int>(note,"judgeLineIndex"),start,now,(now-start)*1000,duration,count,nearest,r.get<float>(line,"theta"));
  if(type==3)diagf("Hold Miss detail headJudged=%d missed=%d over=%d safeFrame=%d headOffsetMs=%.2f tailLeftMs=%.2f autoplay=%d noise=%d rate=%.3f",r.get<bool>(control,"judged"),r.get<bool>(control,"missed"),r.get<bool>(control,"judgeOver"),r.get<int>(control,"_safeFrame"),r.get<float>(control,"_judgeTime")*1000,(start+duration-now)*1000,attempt?attempt->options().autoplay:0,attempt?attempt->options().noise:0,attempt?attempt->options().playbackRate:1);
 }catch(const std::exception&e){diagf("Miss diagnostics failed: %s",e.what());}
}
uint32_t realtimeAccuracyRoot=0;P realtimeAccuracyOwner=nullptr,realtimeAccuracyText=nullptr;std::string realtimeAccuracyLast;
void clearRealtimeAccuracy(Runtime &r){
 if(realtimeAccuracyRoot){
  P go=r.gchandle_get_target(realtimeAccuracyRoot);
  if(r.alive(go)){
   // Destroy is deferred. Detach this child before a same-frame re-enable can clone it.
   P tr=r.call(go,"get_transform");bool world=false;
   r.call(tr,"SetParent",{"UnityEngine.Transform","System.Boolean"},{nullptr,&world});
   r.stat(r.type("UnityEngine","Object"),"Destroy",{"UnityEngine.Object"},{go});
  }
  r.gchandle_free(realtimeAccuracyRoot);
 }
 realtimeAccuracyRoot=0;realtimeAccuracyOwner=realtimeAccuracyText=nullptr;realtimeAccuracyLast.clear();
}
void updateRealtimeAccuracy(Runtime&r,P score,bool enabled){
 if(!enabled){if(realtimeAccuracyRoot)clearRealtimeAccuracy(r);return;}
 P official=r.get<P>(score,"score");if(!r.alive(official))return;
 if(realtimeAccuracyOwner!=score&&realtimeAccuracyRoot)clearRealtimeAccuracy(r);
 if(!realtimeAccuracyRoot){
  P source=r.call(official,"get_rectTransform"), sourceGo=r.call(official,"get_gameObject");bool world=false;
  P clone=r.stat(r.type("UnityEngine","Object"),"Instantiate",{"UnityEngine.Object","UnityEngine.Transform","System.Boolean"},{sourceGo,source,&world});
  if(!clone)throw std::runtime_error("Could not clone score label for live ACC");
  uint32_t root=r.gchandle_new(clone,false);
  try{
   r.call(clone,"set_name",{"System.String"},{r.string_new("PhiMod_LiveAccuracy")});
   P label=r.component(clone,r.type("UnityEngine.UI","Text"));if(!r.alive(label))throw std::runtime_error("Cloned score label has no Text component");
   P rect=r.call(label,"get_rectTransform");
   // Both stock score variants are MiddleRight in a 400x100 rect with a 50-unit font.
   // Stretch horizontally across that same rect. Its right edge follows native HUD motion.
   V2 left{0,.5f},right{1,.5f},topRight{1,1};V3 one{1,1,1},zero{};
   r.call(rect,"set_localScale",{"UnityEngine.Vector3"},{&one});
   r.call(rect,"set_localEulerAngles",{"UnityEngine.Vector3"},{&zero});
   r.call(rect,"set_anchorMin",{"UnityEngine.Vector2"},{&left});r.call(rect,"set_anchorMax",{"UnityEngine.Vector2"},{&right});
   r.call(rect,"set_pivot",{"UnityEngine.Vector2"},{&topRight});
   int scoreFont=r.unbox<int>(r.call(official,"get_fontSize")),font=std::max(10,(int)std::lround(scoreFont*.42));
   V2 size{0,font*1.6f};V3 position{0,-scoreFont*.5f-2.f,0};
   r.call(rect,"set_sizeDelta",{"UnityEngine.Vector2"},{&size});r.call(rect,"set_anchoredPosition3D",{"UnityEngine.Vector3"},{&position});
   bool no=false;int upperRight=2;
   r.call(label,"set_fontSize",{"System.Int32"},{&font});r.call(label,"set_resizeTextForBestFit",{"System.Boolean"},{&no});
   r.call(label,"set_raycastTarget",{"System.Boolean"},{&no});r.call(label,"set_alignment",{"UnityEngine.TextAnchor"},{&upperRight});
   realtimeAccuracyText=label;realtimeAccuracyOwner=score;realtimeAccuracyRoot=root;
   diagf("Live ACC display attached to native score HUD");
  }catch(...){r.stat(r.type("UnityEngine","Object"),"Destroy",{"UnityEngine.Object"},{clone});r.gchandle_free(root);throw;}
 }
 int p=r.get<int>(score,"perfect"),g=r.get<int>(score,"good"),b=r.get<int>(score,"bad"),m=r.get<int>(score,"miss"),judged=p+g+b+m;double accuracy=judged>0?100.0*(p+.65*g)/judged:100.0;char text[32];snprintf(text,sizeof(text),"%.2f%%",accuracy);bool visible=r.unbox<bool>(r.call(official,"get_isActiveAndEnabled"));r.call(realtimeAccuracyText,"set_enabled",{"System.Boolean"},{&visible});if(realtimeAccuracyLast!=text){r.text(realtimeAccuracyText,text);realtimeAccuracyLast=text;}
}
struct PlaybackJudgeScope{Runtime&r;explicit PlaybackJudgeScope(Runtime&value):r(value){pmpractice::judgeRateEnter(r);}~PlaybackJudgeScope(){pmpractice::judgeRateLeave();}};
#include "PMEarlyLate.inc"
void resetChartRegistration(){timingHints::shown.clear();registered.clear();missDiagnosticCount=0;}
void restartPracticeSession(){
 if(attempt&&attempt->phase()==phimod::Phase::Playing){attempt->restartSegment();resetChartRegistration();try{pmmodes::restartSegment(R());if(attempt->options().hpEnabled)pmhp::beginAttempt(attempt->hp());diagf("Practice segment session reset hp=%.2f",attempt->hp());}catch(const std::exception&e){diagf("Practice session reset failed: %s",e.what());}}
}
bool heartbeatDue(std::chrono::steady_clock::time_point &last,uint64_t count){
 auto now=std::chrono::steady_clock::now();
 if(count==1||last.time_since_epoch().count()==0||now-last>=std::chrono::milliseconds(count<8?750:4000)){last=now;return true;}
 return false;
}
void logProgressSnapshot(Runtime&r,P p,const char*source,uint64_t count){
 P info=r.get<P>(p,"levelInformation"),audio=r.get<P>(p,"audioSource"),judge=r.get<P>(p,"judgeControl");
 bool chartLoaded=info&&r.get<bool>(info,"chartLoaded"),levelBegan=info&&r.get<bool>(info,"levelBegan");
 P judgeLines=info?r.get<P>(info,"judgeLines"):nullptr,floors=info?r.get<P>(info,"floorPositions"):nullptr;
 int judgeLineCount=judgeLines?r.count(judgeLines):0;uintptr_t floorCount=floors?r.array_length(floors):0;
 bool playing=r.get<bool>(p,"isPlaying"),prepared=r.get<bool>(p,"_playPrepared"),volumeSet=r.get<bool>(p,"_volumeSet");
 float now=r.get<float>(p,"nowTime"),audioTime=r.get<float>(p,"audioTime"),length=r.get<float>(p,"_audioLength");
 bool stopJudge=judge&&r.get<bool>(judge,"stopJudge");float judgeNow=judge?r.get<float>(judge,"nowTime"):-999;
 float wrapperTime=audio?r.get<float>(audio,"time"):-1,internalTime=audio?r.get<float>(audio,"internalTime"):-1;
 bool loadOver=audio&&r.get<bool>(audio,"loadOver"),audioPlayFlag=audio&&r.get<bool>(audio,"playFlag");
 float pitch=-1,audioClipTime=-1;P unityAudio=audio?r.get<P>(audio,"audioSource"):nullptr;
 if(r.alive(unityAudio)){pitch=r.unbox<float>(r.call(unityAudio,"get_pitch"));audioClipTime=r.unbox<float>(r.call(unityAudio,"get_time"));}
 diagf("heartbeat %s n=%llu now=%.3f audioTime=%.3f len=%.3f playing=%d prepared=%d volume=%d load=%d wrapper=%.3f internal=%.3f audioPlay=%d pitch=%.2f clipTime=%.3f chart=%d began=%d floors=%d/%lu levelOver=%d canOver=%d leave=%d break=%d judgeStop=%d judgeNow=%.3f frame=%d",
       source,(unsigned long long)count,now,audioTime,length,playing,prepared,volumeSet,loadOver,wrapperTime,internalTime,audioPlayFlag,pitch,audioClipTime,chartLoaded,levelBegan,judgeLineCount,(unsigned long)floorCount,info?r.get<bool>(info,"levelOver"):false,info?r.get<bool>(info,"canLevelOver"):false,r.get<bool>(p,"leave"),r.get<bool>(p,"levelBreak"),stopJudge,judgeNow,r.get<int>(p,"_nowFrameIndex"));
 if(pmhp::active())diagf("HP loader %s",pmhp::loadingStatus(r).c_str());
}
#include "PMDoorGameplay.inc"
#include "PMSongInterruptionGameplay.inc"
#include "PMTimedLifeGameplay.inc"
bool bindDoor(Runtime &r,P level,phimod::Options &options,bool interruptionOnly=false){
 const bool hpEligible=!interruptionOnly&&doorPlayEligible(options);
 auto reject=[&](const char *reason){
  if(interruptionOnly)diagf("Song interruption bind failure: %s level=%p",reason,level);
  return false;
 };
 if((!hpEligible&&!PMDoorReplayPending()&&!PMSongInterruptionPending()) || pmchallenge::variable())return reject("no eligible launch or variable challenge");
 P pc=r.get<P>(level,"progressControl"), start=r.get<P>(r.mainGame(),"levelStartInfo");
 if(!pc || !start || r.get<bool>(pc,"_inChallengeMode"))return reject("progress/start missing or challenge mode");
 NSString *identifier=r.string(r.get<P>(start,"songsId"));
 NSString *label=[r.string(r.get<P>(start,"songsLevel")) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
 if(!identifier.length || !label.length)return reject("empty chart ID or difficulty");
 int slot=PMStockDifficulty(label);
 NSString *group=identifier;
 NSString *key=r.string(r.get<P>(start,"chartAddressableKey"));
 if(!key.length)return reject("empty chartAddressableKey");
 const bool installed=[key hasPrefix:@"PM/"];
 if(installed){
  // GetLevelStartInfo keeps the native transport level and substitutes the
  // installed ID and chart key. Multiple named charts can share the AT slot.
  NSString *prefix=[NSString stringWithFormat:@"PM/%@/chart@",identifier];
  if(![key hasPrefix:prefix])return reject("installed chart key/ID mismatch");
  NSDictionary *chart=nil;
  for(NSDictionary *row in [PMContentStore.shared snapshot][@"songs"]){
   if(![row[@"id"] isEqualToString:identifier])continue;
   if(chart)return reject("duplicate installed chart ID");
   chart=row;
  }
  if(!chart || ![chart[@"level"] length])return reject("installed chart/difficulty unavailable");
  int stock=PMStockDifficulty(chart[@"level"]);
  int transport=stock<0?3:stock;
  if(stock<0 && [label isEqualToString:PMDifficultyName(chart[@"level"])])slot=transport;
  if(slot!=transport)return reject("transport difficulty mismatch");
  if([chart[@"groupId"] length])group=chart[@"groupId"];
 }
 // A replay uses the same resolved native tuple but never acquires a door owner.
 if(!interruptionOnly&&applyChapterReplay(PMDoorConsumeReplay(group,slot,identifier),options)){
  PMCancelSongInterruptionLaunch();return true;
 }
 // Pending widens identity validation, NOT HP eligibility. Only the resolved
 // installed chart ID + transport slot may consume the OS-armed interruption.
 bool terminal=false;
 if(interruptionOnly&&PMSongInterruptionPending()){
  diagf("Song interruption binding chart=%s slot=%d key=%s pc=%p",identifier.UTF8String,slot,key.UTF8String,pc);
  if(installed&&slot>=0)terminal=songinterruption::gameplay.begin(level,pc,identifier,slot);
  else {reject("not an installed chart/slot");PMCancelSongInterruptionLaunch();}
 }
 if(interruptionOnly)return terminal; // Never consume/reapply HP or replay at Progress.Start.
 if(!hpEligible){PMDoorCancelPending();pmstory::cancelLaunch();return terminal;}
 double hp=0,delta[4]={};
 if(slot<0 || !PMDoorBeginExactTrack(group,slot,identifier,&hp,delta))return terminal;
 doorProgress=pc;
 if(PMDoorPlayingPreview())guard.store(true);
 if(PMDoorPlayingNoPause())pauseLockedDoor=pc;
 if(pmstory::beginExactTrack())endDoorPresentation=pmstory::endTrack;
 auto overrides=options;
 overrides.hpEnabled=true;
 overrides.hpMax=hp;
 std::copy_n(delta,4,overrides.hpDelta.begin());
 overrides.validate();
 options=overrides;
 return true;
}
void prepareDoor(Runtime &r,P level,phimod::Options &options){
 try{if(bindDoor(r,level,options))return;}
 catch(const std::exception &e){diagf("Door bind failed: %s",e.what());abandonBoundDoor();}
 // HP still prepares before native Awake. A terminal launch is consumed only
 // at Progress.Start, with active-scene validation; early missing fields are not a rejection.
 if(!PMSongInterruptionPending())songinterruption::gameplay.end();
 pmstory::cancelLaunch();
 PMDoorCancelPending();
}
void prepareSongInterruption(Runtime &r,P pc){
 if(!PMSongInterruptionPending())return;
 // Ignore a different Progress.Start; it cannot consume this scene's launch.
 if(!currentLevel || r.get<P>(currentLevel,"progressControl")!=pc)return;
 if(!broken&&!pmsecretcourse::active()&&bindDoor(r,currentLevel,frozenOptions,true))return;
 if(broken||pmsecretcourse::active())diagf("Song interruption bind failure: backend=%d secretCourse=%d",broken,pmsecretcourse::active());
 songinterruption::gameplay.end();
}
void fault(const std::exception &e){abandonBoundDoor();diagf("fault: %s",e.what());NSLog(@"[PhiMod] Gameplay failure: %s",e.what());lastError=e.what();broken=true;guard.store(true);if(attempt)attempt->failClosed();}
bool applying(){return ready&&!broken&&attempt&&attempt->shouldApplyGameplay();}
P progress(){return progressRoot?R().gchandle_get_target(progressRoot):nullptr;}
P score(){return scoreRoot?R().gchandle_get_target(scoreRoot):nullptr;}
void release(uint32_t &root){if(root){R().gchandle_free(root);root=0;}}
 bool registerOne(P note){
  if(!attempt||!note)return false;
  try{
   auto &r=R();float code=r.get<float>(note,"noteCode");
   if(registered.count(code))return true;
   attempt->registerNote({code,r.get<float>(note,"realTime"),r.get<float>(note,"holdTime"),r.get<int>(note,"type"),false});registered.insert(code);
   return true;
  }catch(const std::exception&e){
   lastError=std::string("Chart registration deferred: ")+e.what();
   return false;
  }catch(...){
   lastError="Chart registration deferred: unknown error";
   return false;
  }
 }
void begin(P p){
 auto &r=R();auto options=frozenOptions;
    release(progressRoot);release(scoreRoot);attempt.reset();resetChartRegistration();resultPresented=false;levelOverStarted=false;loadingMaskCleared=false;
 diagf("ProgressControl.Start begin assisted=%d judge=%d autoplay=%d hp=%d challenge=%d",options.assisted(),options.judge,options.autoplay,options.hpEnabled,options.challenge);
 if(!options.assisted()){pmchallenge::clearHP(r);lastError="Original gameplay: assistance off";diagf("ProgressControl.Start original gameplay");return;}
 progressRoot=r.gchandle_new(p,false);scoreRoot=r.gchandle_new(r.get<P>(p,"scoreControl"),false);
 attempt=std::make_unique<phimod::Session>();
 attempt->setCoverage({true,true,true,true,true,true,true});
 attempt->request(options);
 auto jc=r.klass("JudgeControl");r.runtime_class_init(jc);
 phimod::Windows baseline{r.staticValue<float>(jc,"PerfectTimeRange","System.Single"),r.staticValue<float>(jc,"GoodTimeRange","System.Single"),r.staticValue<float>(jc,"BadTimeRange","System.Single")};
  if(!attempt->begin(baseline))throw std::runtime_error("Incomplete hook coverage");
  if(doorProgress==p && PMDoorPlayingPreview()){attempt->excludeRecords();guard.store(true);}
  if(doorProgress==p){
   pmchallenge::clearHP(r);pmhp::beginAttempt(attempt->hp());
   if(NSDictionary *profile=PMDoorPlayingTimedProfile()){
    releaseDoorPhase=timedlife::release;
    std::array<float,4> rates;
    for(unsigned i=0;i<rates.size();++i)rates[i]=[profile[@"delta"][i] floatValue];
    timedlife::begin(currentLevel,p,[profile[@"at"] doubleValue],[profile[@"hp"] floatValue],rates);
   }
  }
  else if(options.hpEnabled){attempt->seedTrackHP(pmchallenge::beginTrack(r,p,options.hpMax));pmhp::beginAttempt(attempt->hp());}
  else pmchallenge::clearHP(r);
 if(options.requiresSaveProtection())guard.store(true);
 lastError="Gameplay hooks armed (device verification pending)";
 diagf("ProgressControl.Start armed baseline P=%.4f G=%.4f B=%.4f",baseline.perfect,baseline.good,baseline.bad);
}
// Keep navigation independent of the score guard and of retired Unity objects.
struct SelectorReturn {
 NSString *chapter=nil,*song=nil;
 int level=0;
 bool pending=false;
} selectorReturn;

void rememberSelector(Runtime&r,P selector){
 selectorReturn={};
 P chapter=r.get<P>(selector,"nowChapterInfo"),items=r.call(selector,"get_SongItems");
 int index=r.get<int>(selector,"nowSong");
 if(!chapter||!items||index<0||index>=r.count(items))return;
 P item=r.at(items,index),song=item?r.get<P>(item,"songInfo"):nullptr;
 if(!song)return;
 NSString *code=r.string(r.get<P>(chapter,"chapterCode")),*idString=r.string(r.get<P>(song,"songsId"));
 if(code.length&&idString.length)selectorReturn={ [code copy],[idString copy],r.get<int>(selector,"nowLevel"),false };
}

void restoreSelector(Runtime&r,P selector){
 if(!selectorReturn.pending)return;
 P chapter=r.get<P>(selector,"nowChapterInfo"),items=r.call(selector,"get_SongItems");
 if(!chapter||!items||!r.count(items))return;
 auto saved=selectorReturn;selectorReturn={};
 if(![saved.chapter isEqualToString:r.string(r.get<P>(chapter,"chapterCode"))])return;
 for(int i=0,n=r.count(items);i<n;++i){
  P item=r.at(items,i),song=item?r.get<P>(item,"songInfo"):nullptr;
  if(!song||![saved.song isEqualToString:r.string(r.get<P>(song,"songsId"))])continue;
  r.put(selector,"nowSong",i);r.put(selector,"targetSong",i);
  r.put(selector,"nowSongSelectorValue",float(i));r.put(selector,"lastFrameSongSelectorValue",float(i));
  r.put(selector,"listMoveSpeed",0.f);r.put(selector,"isJumping",false);
  if(saved.level>=0&&saved.level<=3)r.put(selector,"nowLevel",saved.level);
  r.call(selector,"SetPosition");r.call(selector,"SetText");
  break;
 }
}

void onAwake(P self,P mi){
 selectorReturn.pending=selectorReturn.song!=nil;
 pmchartoffset::clear();
 pmpauseoffset::clear(); // persist last sample without touching the retiring clock
 if(pmextrasong::track.phase!=pmextrasong::Phase::Armed)pmextrasong::reset(R());
 timedlife::release();
 if(timedlife::phase!=timedlife::Phase::idle)timedlife::discard(); // Replaced owner
 songinterruption::gameplay.awake(); // Preserve next pending; retire old native roots/tickets.
 pauseLockedDoor=nullptr;
 abandonBoundDoor();
 watchingDoorLaunch=false;
 currentLevel=self;
 try{pmchartoffset::begin(R(),[]()->P{return currentLevel;});}catch(const std::exception&e){diagf("Chart offset launch: %s",e.what());}
 lostDoorProgress=nullptr;
 timingHints::clear();
 timingHints::enabled=PMSettingBool("earlyLateHints");
 timingHints::showBad=timingHints::enabled && PMSettingBool("earlyLateBad");
 diagf("LevelControl.Awake enter");
 if(PMSongInterruptionPending())songinterruption::nativeHost.launch("Awake pending",self);
 try{pmcontent::levelBegin(R());}catch(const std::exception&e){diagf("Content begin: %s",e.what());}
 try{pmrpen::clear(R());pmfeatures::levelBegin(R(),self);}catch(const std::exception&e){diagf("Feature begin: %s",e.what());}
 try{pmunlock::clear(R());}catch(const std::exception&e){diagf("Unlock cleanup: %s",e.what());}
 progressUpdateCalls=judgeUpdateCalls=0;lastProgressHeartbeat=lastJudgeHeartbeat={};diagHaveState=false;
 // A latch survives OnDestroy, disabled switches and the entire result screen.
 // Alternate assisted result never launches the reward/save coroutine.
 if(!broken){
  try{guard.store(PMReadOptions([[PMSettings shared] snapshot]).requiresSaveProtection());}catch(const std::exception &e){fault(e);}
 }
  try{release(progressRoot);release(scoreRoot);attempt.reset();resetChartRegistration();judgeUpdateSeen=false;pmscene::settingsLeave(R(),"level-start");pmscene::clearRecovery(R());pmhp::clear(R());pmmodes::clear(R());pmpractice::clear(R());}catch(const std::exception&e){fault(e);}
   inResult=false;resultPresented=false;levelOverStarted=false;loadingMaskCleared=false;
 try{frozenOptions=PMReadOptions([[PMSettings shared] snapshot]);
  if(pmsecretcourse::active()){songinterruption::gameplay.end();frozenOptions=phimod::Options{};}
  else if(!broken && !pmchallenge::variable() && pmextrasong::bind(R(),self)){
   frozenOptions=phimod::Options{};
   if(pmextrasong::track.preview)guard.store(true); // survives scene cleanup through results
   pauseLockedDoor=pmextrasong::track.progress;
   PMDoorCancelPending();pmstory::cancelLaunch();songinterruption::gameplay.end();
  }else if(!broken)prepareDoor(R(),self,frozenOptions);
  diagf("LevelControl.Awake options assisted=%d hp=%d hpMax=%.1f hpD=[%.1f,%.1f,%.1f,%.1f]",frozenOptions.assisted(),frozenOptions.hpEnabled,frozenOptions.hpMax,frozenOptions.hpDelta[0],frozenOptions.hpDelta[1],frozenOptions.hpDelta[2],frozenOptions.hpDelta[3]);if(!broken){pmhp::prepare(R(),self,frozenOptions);diagf("HP prepare ok active=%d normalized=%.3f",pmhp::active(),pmhp::normalized());pmmodes::prepare(R(),self,frozenOptions);pmpractice::prepare(R(),frozenOptions);diagf("Chart modes and practice prepare ok");}}catch(const std::exception&e){diagf("LevelControl.Awake prepare failed: %s",e.what());fault(e);}
 if(broken){songinterruption::gameplay.end();pmstory::cancelLaunch();PMDoorCancelPending();}
 diagf("LevelControl.Awake calling original hpActive=%d",pmhp::active());
 orig<VoidFn>(h::levelAwake)(self,mi);
 pmnativeblackplay::levelAwake(R(),self);
 if(PMSongInterruptionPending())songinterruption::nativeHost.launch("Awake returned pending",self);
 try{pmcontent::difficultyIntro(R(),self);}catch(const std::exception&e){diagf("Difficulty intro: %s",e.what());}
 diagf("LevelControl.Awake returned");
}
void onDestroy(P self,P mi){
 if(self==currentLevel){pmchartoffset::clear();pmpauseoffset::clear();}
 pmnativeblackplay::levelDestroyed(R(),self);
 if(currentLevel && self!=currentLevel){orig<VoidFn>(h::levelDestroy)(self,mi);return;}
 if(self==currentLevel)pmextrasong::destroyed(R(),self);
 if(self==currentLevel)songinterruption::gameplay.end(); // Only this scene may retire UI/pending.
 // Release OS HUD handles before unrelated cleanup can fail. Never restore Text.
 pmcontent::endGameplayPresentation(R());
 currentLevel=nullptr;
 pauseLockedDoor=nullptr;
 lostDoorProgress=nullptr;
 abandonBoundDoor();
 diagf("LevelControl.OnDestroy enter");
 timingHints::clear();
 try{clearRealtimeAccuracy(R());}catch(const std::exception&e){diagf("Live ACC cleanup: %s",e.what());}
  if(attempt){attempt->result();if(attempt->excluded())guard.store(true);}
  resultPresented=false;levelOverStarted=false;loadingMaskCleared=false;judgeUpdateSeen=false;
  try{pmhp::clear(R());pmmodes::clear(R());pmpractice::clear(R());}catch(const std::exception&e){fault(e);}
  resetChartRegistration();
  try{pmrpen::clear(R());pmfeatures::levelEnd(R());pmunlock::clear(R());pmcontent::levelEnd(R());}catch(const std::exception&e){diagf("Content/feature cleanup: %s",e.what());}
  orig<VoidFn>(h::levelDestroy)(self,mi);
  diagf("LevelControl.OnDestroy returned");
}
void onProgressStart(P self,P mi){
 if(doorProgress && self!=doorProgress){orig<VoidFn>(h::progressStart)(self,mi);return;}
 diagf("ProgressControl.Start enter");
 try{pmpractice::begin(R(),self);diagf("Practice clock/pitch armed before ProgressControl.Start");}catch(const std::exception&e){diagf("Practice pre-start setup failed; original audio path retained: %s",e.what());try{pmpractice::clear(R());}catch(...){}}
 orig<VoidFn>(h::progressStart)(self,mi);
 // 4.0.4 Start (0x1593244) initializes volume/difficulty, not a gameplay tick.
 // Bind after native Start; Awake can precede the active-scene handoff.
 try{prepareSongInterruption(R(),self);}
 catch(const std::exception &e){diagf("Song interruption Start bind failure: %s",e.what());songinterruption::gameplay.end();}
 if(self==pauseLockedDoor){
  try{
   auto &r=R();
   StoryPauseScope lock(r,self,false,pmstory::blocksPause);
   P hud=r.get<P>(currentLevel,"levelUICont");
   P icon=hud?r.get<P>(hud,"pause"):nullptr;
   if(r.alive(icon)){bool visible=false;r.call(icon,"SetActive",{"System.Boolean"},{&visible});}
   diagf("Chapter challenge pause locked");
  }catch(const std::exception &e){diagf("Chapter challenge pause HUD: %s",e.what());}
 }
 if(pmsecretcourse::active())try{pmsecretcourse::level(R(),self);}catch(const std::exception&e){diagf("Secret course entry: %s",e.what());pmsecretcourse::menu(R());}
 diagf("ProgressControl.Start original returned");
 try{pmextrasong::attach(R(),self);begin(self);pmcontent::difficultyGameplayLabel(R(),self);}catch(const std::exception&e){fault(e);}
}
 void ensureFloorArray(Runtime&r,P info){
 if(!info)return;
 P lines=r.get<P>(info,"judgeLines"),floors=r.get<P>(info,"floorPositions");
 int count=lines?r.count(lines):0;
 if(count<0||count>2048)throw std::runtime_error("Judge line count outside floor buffer limit");
 uintptr_t oldCount=floors?r.array_length(floors):0;
 if(count==0||oldCount>=static_cast<uintptr_t>(count))return;
 P replacement=r.array_new(r.type("System","Single"),static_cast<uintptr_t>(count));
 if(!replacement)throw std::runtime_error("Could not allocate LevelInformation.floorPositions");
 uint32_t root=r.gchandle_new(replacement,false);
 try{for(uintptr_t i=0;i<oldCount;++i)r.arrayPutFloat(replacement,static_cast<int>(i),r.unbox<float>(r.arrayAt(floors,static_cast<int>(i))));r.put(info,"floorPositions",replacement);}
 catch(...){r.gchandle_free(root);throw;}r.gchandle_free(root);
 diagf("LevelInformation.floorPositions expanded %lu->%d",(unsigned long)oldCount,count);
}
void clearGameplayMask(Runtime&r,P progressControl){
  if(loadingMaskCleared||r.get<float>(progressControl,"nowTime")<0||!r.get<bool>(progressControl,"isPlaying"))return;
  P mask=r.get<P>(r.mainGame(),"sceneSwitchMask");
  if(!mask)return;
  r.call(mask,"set_texture",{"UnityEngine.Texture"},{nullptr});
  Color clear{0,0,0,0};
  r.call(mask,"set_color",{"UnityEngine.Color"},{&clear});
  loadingMaskCleared=true;
 }
void credit(P self,float code,float offset,V3 pos,bool hold,P mi){
 orig<PerfectFn>(h::perfect)(self,code,offset,pos,hold,mi);
}
void observe(P scoreOwner,float code,float offset,phimod::Rating rating){
 if(!applying() || (doorProgress && scoreOwner!=score()))return;
 float before=attempt->hp();if(attempt->options().hpEnabled&&rating!=phimod::Rating::Perfect)diagf("HP judgement enter code=%.3f rating=%d hp=%.2f",code,(int)rating,before);bool accepted=attempt->observe(code,offset,rating);
 if(doorProgress && attempt->trackLost())observeDoorLoss(progress(),*attempt,accepted,before);
 if(accepted&&attempt->options().hpEnabled&&before!=attempt->hp()){pmchallenge::observe(before,attempt->hp());diagf("HP state changed code=%.3f hp=%.2f -> %.2f; visual update deferred",code,before,attempt->hp());}
}
// The judgment that drains LIFE still runs its native callback. Later judgments,
// including other notes in the same frame, must not change the course result.
bool courseScoreFrozen(){
 return applying() && attempt->trackLost() && (pmchallenge::hpRoot || pmchallenge::variable());
}
void onPerfect(P self,float code,float offset,V3 pos,bool hold,P mi){
 if(courseScoreFrozen())return;

 if(applying()&&attempt->options().autoplay){
  try{auto &r=R();if(attempt->deferHold(code,offset,{pos.x,pos.y,pos.z},hold,r.get<float>(progress(),"nowTime")))return;
   if(!attempt->creditOnce(code))return;
  }catch(const std::exception&e){fault(e);return;}
 }
 observe(self,code,offset,phimod::Rating::Perfect);pmfeatures::observe(0);credit(self,code,offset,pos,hold,mi);
}
void onMiss(P self,float code,P mi){
 if(courseScoreFrozen())return;

 diagnoseNativeMiss(code);
 if(applying()&&attempt->options().autoplay){
  // Android only defers type-3 holds to their real tail. Ordinary Tap/Drag/
  // Flick misses are converted to an immediate Perfect and must not enter
  // the hold queue, otherwise the result coroutine sees unfinished notes.
  bool hold=attempt->noteType(code)==3;
  onPerfect(self,code,0,{0,0,0},hold,nullptr);return;
 }
 observe(self,code,0,phimod::Rating::Miss);pmfeatures::observe(3);if(pmhp::active())diagf("HP Miss original enter code=%.3f hp=%.2f",code,attempt?attempt->hp():-1);orig<void(*)(P,float,P)>(h::miss)(self,code,mi);if(pmhp::active())diagf("HP Miss original returned code=%.3f",code);
}
void onBad(P self,float code,float offset,P mi){
 if(courseScoreFrozen())return;
observe(self,code,offset,phimod::Rating::Bad);pmfeatures::observe(2);orig<void(*)(P,float,float,P)>(h::bad)(self,code,offset,mi);
 if(timingHints::showBad)timingHints::show(code,offset,nullptr);
}
void onGood(P self,float code,float offset,V3 pos,bool hold,P mi){
 if(courseScoreFrozen())return;
observe(self,code,offset,phimod::Rating::Good);pmfeatures::observe(1);orig<PerfectFn>(h::good)(self,code,offset,pos,hold,mi);timingHints::show(code,offset,&pos);}
void diagnosticTick(Runtime&r,P progressControl,const char *source){
 if(!progressControl)return;
 bool playing=r.get<bool>(progressControl,"isPlaying");
 float now=r.get<float>(progressControl,"nowTime");
 int frame=r.get<int>(progressControl,"_nowFrameIndex");
 bool leave=r.get<bool>(progressControl,"leave");
 bool breaking=r.get<bool>(progressControl,"levelBreak");
 bool over=false,canOver=false;
 P info=r.get<P>(progressControl,"levelInformation");
 if(info){over=r.get<bool>(info,"levelOver");canOver=r.get<bool>(info,"canLevelOver");}
 bool stateChanged=!diagHaveState||playing!=diagLastPlaying||leave!=diagLastLeave||breaking!=diagLastLevelBreak||over!=diagLastLevelOver||canOver!=diagLastCanLevelOver||frame<diagLastFrame;
 bool timeDue=!std::isfinite(diagLastNow)||!std::isfinite(now)||std::fabs(now-diagLastNow)>=1.f;
 if(stateChanged||timeDue){
  int phase=attempt?static_cast<int>(attempt->phase()):-1;
  float hp=attempt?attempt->hp():-1;
  diagf("tick source=%s frame=%d now=%.3f playing=%d leave=%d break=%d over=%d canOver=%d phase=%d hp=%.2f",source,frame,now,playing,leave,breaking,over,canOver,phase,hp);
  diagHaveState=true;diagLastPlaying=playing;diagLastLeave=leave;diagLastLevelBreak=breaking;diagLastLevelOver=over;diagLastCanLevelOver=canOver;diagLastNow=now;diagLastFrame=frame;
 }
}
void tickGameplay(Runtime&r,P progressControl,const char *source){
 if(!progressControl||(attempt&&attempt->trackLost()))return; // ProgressControl owns the death flash and exit.
 diagnosticTick(r,progressControl,source);
 float now=r.get<float>(progressControl,"nowTime");
 if(!attempt||!attempt->shouldApplyGameplay())return;
 try{
  clearGameplayMask(r,progressControl);bool playing=r.get<bool>(progressControl,"isPlaying");
  // Pending holds only credit at their real tail, not the engine's -220ms
  // completion point. Exactly one sample/HP award and one original Perfect.
  for(auto c:attempt->dueHolds(now,playing)){
   if(courseScoreFrozen())break;
   observe(score(),c.code,c.offset,phimod::Rating::Perfect);
   credit(score(),c.code,c.offset,{c.position[0],c.position[1],c.position[2]},c.hold,nullptr);
  }
  auto action=attempt->pendingAction(playing,r.get<bool>(progressControl,"leave"),r.get<bool>(progressControl,"levelBreak"));
  P info=r.get<P>(progressControl,"levelInformation");
  if(action==phimod::Action::Retry){
   if(progressControl==doorProgress)abandonBoundDoor();
   if(attempt->options().requiresSaveProtection())guard.store(true);r.call(progressControl,"LevelBreak",{"System.String"},{r.string_new("Level")});
   r.put(info,"levelOver",true);r.put(info,"canPause",false);r.call(r.get<P>(progressControl,"audioSource"),"Stop");attempt->acknowledgeAction(action);diagf("gameplay retry dispatched");
  }
  pmhp::frame(r,attempt->hp());
 }catch(const std::exception&e){lastError=std::string("Transition pending: ")+e.what();diagf("Transition pending: %s",e.what());NSLog(@"[PhiMod] %s",lastError.c_str());}
}
void updateStoryPresentation(P pc){
 if(!endDoorPresentation || pc!=doorProgress)return;
 try{
  auto &r=R();P info=r.get<P>(pc,"levelInformation");
  if(!info || r.get<bool>(pc,"levelBreak") || r.get<bool>(info,"levelOver")){
   clearDoorPresentation();return;
  }
  bool playing=r.get<bool>(info,"levelBegan") && r.get<bool>(pc,"isPlaying");
  pmstory::present(playing?r.get<float>(pc,"nowTime"):NAN);
 }catch(const std::exception &e){diagf("Story cue update: %s",e.what());clearDoorPresentation();}
}
// Level.Start marks the chart backdrop DontDestroyOnLoad. The stock LevelBreak
// coroutine retires GameInformation.background (4.0.4: 0x1594f68..0x1594fa0).
// A direct HP loss -> list has no such coroutine. Do this under the black frame,
// before SongSelector can adopt the old field; never destroy a shared blur texture.
void retireLostChartBackground(Runtime &r){
 P game=r.mainGame();P old=r.get<P>(game,"background");if(!old)return;
 if(r.alive(old))r.stat(r.type("UnityEngine","Object"),"Destroy",{"UnityEngine.Object"},{old});
 if(old==r.get<P>(game,"background"))r.put<P>(game,"background",nullptr);
}
bool allowPauseOffset(P pc){
 if(!pmchartoffset::bound(pc) || broken || inResult || levelOverStarted || pc==pauseLockedDoor || pc==pmsecretcourse::pauseOwner() ||
    songinterruption::gameplay.holding() || timedlife::phase==timedlife::Phase::holding || timedlife::phase==timedlife::Phase::recovering ||
    pmnativeblackplay::blockProgress(R(),pc) || (applying() && attempt->trackLost()))return false;
 return pc!=doorProgress || !pmstory::blocksPause(R().get<float>(pc,"nowTime"));
}
void onProgressUpdate(P self,P mi){
 pmpauseoffset::tick(self); // includes last sample/flush on resume, before the native clock advances
 if(pmnativeblackplay::blockProgress(R(),self))return;
 if(pmextrasong::block(R(),self))return;
 // Once started, keep the final black frame until Level teardown. Do not run
 // native Update/LevelBreak (which would play a second exit transition).
 if(applying() && attempt->trackLost() && self==progress()){
  if(levelOverStarted)return;
  auto &r=R();bool course=courseScoreFrozen();
  try{
   // A manual exit already in flight still owns ordinary play. Door loss was
   // published by observeDoorLoss; the selector consumes that same outcome.
   if(course || pmhp::failing() || attempt->pendingAction(true,r.get<bool>(self,"leave"),r.get<bool>(self,"levelBreak"))==phimod::Action::TrackLost){
    if(!pmhp::failureReady(r,self))return;
    guard.store(true);
    if(course){
     if(pmchallenge::variable())pmchallenge::restoreList(r,pmchallenge::cursor+1);
     pmhp::finishChallenge(r,self);pmchallenge::atResult=true;
    }else retireLostChartBackground(r);
    levelOverStarted=true;
    diagf(course?"HP course failure: loading ChallengeModeOver":"HP failure ready; returning to SongSelector");
    r.stat(r.type("UnityEngine.SceneManagement","SceneManager"),"LoadScene",{"System.String"},{r.string_new(course?"ChallengeModeOver":"SongSelector")});
    return;
   }
  }catch(const std::exception&e){levelOverStarted=false;if(course)pmchallenge::atResult=false;diagf("HP failure transition: %s",e.what());return;}
 }
 if(songinterruption::tick(songinterruption::Entry::Progress,self))return;
 if(timedlife::tick(songinterruption::Entry::Progress,self,mi))return;
 uint64_t count=++progressUpdateCalls;bool heartbeat=heartbeatDue(lastProgressHeartbeat,count);
 if(heartbeat)diagf("ProgressControl.Update enter n=%llu",(unsigned long long)count);
 try{if(pmpractice::beforeProgress(R(),self)){if(pmpractice::consumeRestart())restartPracticeSession();if(heartbeat)logProgressSnapshot(R(),self,"ProgressControl.Update paused",count);return;}}
 catch(const std::exception&e){diagf("Practice pre-update failed: %s",e.what());}
 {songinterruption::PauseFence terminalFence;
  StoryPauseScope pause(R(),self,false,pmstory::blocksPause,pmsecretcourse::pauseOwner());orig<VoidFn>(h::progressUpdate)(self,mi);}
 if(pmextrasong::block(R(),self))return;
 // Catch the first clock crossing produced by native Update, before mod work.
 if(songinterruption::tick(songinterruption::Entry::Progress,self))return;
 if(timedlife::tick(songinterruption::Entry::Progress,self,mi,true))return;
 if(pmsecretcourse::active())try{pmsecretcourse::progressFrame(R(),self);}catch(const std::exception&e){diagf("Secret course end flags: %s",e.what());}
 updateStoryPresentation(self);
 if(heartbeat)diagf("ProgressControl.Update original returned n=%llu",(unsigned long long)count);
 try{pmhp::loadVisuals(R(),self);}catch(const std::exception&e){diagf("HP visual poll failed: %s",e.what());}
 if(heartbeat)try{logProgressSnapshot(R(),self,"ProgressControl.Update",count);}catch(const std::exception&e){diagf("ProgressControl.Update snapshot failed: %s",e.what());}
 try{pmpractice::afterProgress(R(),self);if(pmpractice::consumeRestart())restartPracticeSession();}
 catch(const std::exception&e){diagf("Practice post-update failed: %s",e.what());}
 try{diagnosticTick(R(),self,"ProgressControl.Update");}catch(const std::exception&e){diagf("ProgressControl.Update diagnostic failed: %s",e.what());}
}
void onJudgeUpdate(P self,P mi){
 if(pmextrasong::block(R(),self))return;
 if(pmnativeblackplay::blockJudge(R(),self))return;
 if(songinterruption::tick(songinterruption::Entry::Judge,self))return;
 if(timedlife::tick(songinterruption::Entry::Judge,self,mi))return;
 timedlife::JudgeScope courseWindows(songinterruption::Entry::Judge,self);
 if(courseScoreFrozen())return;
 judgeUpdateSeen=true;
 if(pmpractice::entryLoading(R(),R().get<P>(self,"progressControl"))){if(++judgeUpdateCalls==1)diagf("Practice entry: native judging held until range reset");return;}
 uint64_t count=++judgeUpdateCalls;bool heartbeat=heartbeatDue(lastJudgeHeartbeat,count);
 if(heartbeat)diagf("JudgeControl.Update enter n=%llu",(unsigned long long)count);
 if(pmpractice::paused()){if(heartbeat)diagf("JudgeControl.Update skipped practice-paused n=%llu",(unsigned long long)count);return;}
 try{auto&r=R();P pc=r.get<P>(self,"progressControl");ensureFloorArray(r,pc?r.get<P>(pc,"levelInformation"):nullptr);}catch(const std::exception&e){diagf("Judge floor buffer preparation failed: %s",e.what());}
 {
  auto &r=R();PlaybackJudgeScope rate(r);
  songinterruption::PauseFence terminalFence;
  StoryPauseScope pause(r,self,true,pmstory::blocksPause,pmsecretcourse::pauseOwner());
  pmrpen::beginJudge();
  pmcontent::judgeWithHudPause(r,self,mi,orig<VoidFn>(h::judgeUpdate));
 }
 if(songinterruption::tick(songinterruption::Entry::Judge,self))return;
 if(heartbeat)diagf("JudgeControl.Update original returned n=%llu",(unsigned long long)count);
 try{auto &r=R();P progressControl=r.get<P>(self,"progressControl");if(heartbeat)logProgressSnapshot(r,progressControl,"JudgeControl.Update",count);tickGameplay(r,progressControl,"JudgeControl.Update");}
 catch(const std::exception&e){lastError=std::string("JudgeControl.Update: ")+e.what();diagf("JudgeControl.Update failed: %s",e.what());}
 try{auto&r=R();pmfeatures::tick(r,r.get<P>(self,"progressControl"));}catch(const std::exception&e){static std::string previous;if(previous!=e.what()){previous=e.what();diagf("Visual feature tick failed: %s",e.what());}}
 // Text-only OS policy runs after feature/shader-associated HUD writers.
 pmcontent::gameplayPresentationFrame(R());
}
void onAddressableAudioUpdate(P self,P mi){
 if(pmextrasong::block(R(),self))return;
 if(songinterruption::tick(songinterruption::Entry::Audio,self))return;
 if(timedlife::tick(songinterruption::Entry::Audio,self,mi))return;
 try{if(pmpractice::ownsAudio(R(),self))pmpractice::audioBefore(R(),self);}catch(const std::exception&e){diagf("Practice audio pre-update failed: %s",e.what());}
 orig<VoidFn>(h::audioUpdate)(self,mi);
 try{if(pmpractice::ownsAudio(R(),self))pmpractice::audioAfter(R(),self);}catch(const std::exception&e){diagf("Practice audio post-update failed: %s",e.what());}
}
bool noteJudge(P self,P mi,h::Index index,bool hold){
 DiagnosticJudgeScope diagnosticScope(self);
 if(!applying())return orig<JudgeFn>(index)(self,mi);
 auto &r=R();P clock=nullptr,note=nullptr;bool restoreClock=false,restoreX=false;float now=0,oldX=0;
 bool called=false,result=false;
 std::unique_ptr<pmmodes::HoldScope> holdScope;
 try{
  if(hold)holdScope=std::make_unique<pmmodes::HoldScope>(r,self);
  note=r.get<P>(self,"noteInfor");clock=r.get<P>(self,"progressControl");registerOne(note);
  if(attempt->options().autoplay){
   bool playing=r.get<bool>(clock,"isPlaying");now=r.get<float>(clock,"nowTime");float time=r.get<float>(note,"realTime");
   bool head=hold&&r.get<bool>(self,"judged");
   auto plan=phimod::autoPlan(true,false,playing,hold,head,now,time);
   if(plan.kind==phimod::AutoPlan::Kind::Wait){r.put(note,"isJudged",false);return false;}
   if(plan.kind==phimod::AutoPlan::Kind::Assisted){
    r.put(note,"isJudged",true);r.put(note,"isJudgedForFlick",true);r.put(self,"isJudged",true);
    if(hold){r.put(self,"missed",false);r.put(self,"isPerfect",true);r.put(self,"_safeFrame",plan.safeFrames);}
    if(plan.replaceClock){restoreClock=true;r.put(clock,"nowTime",plan.temporaryClock);}
   }
  }else if(attempt->options().fullscreen){
   P line=r.get<P>(self,"judgeLine");int n=r.get<int>(line,"numOfFingers");P fingers=r.get<P>(line,"fingerPositionX");
   if(n>0&&fingers&&r.array_length(fingers)>0){oldX=r.get<float>(note,"positionX");float x=r.unbox<float>(r.arrayAt(fingers,0));restoreX=true;r.put(note,"positionX",x);}
  }
  {PlaybackJudgeScope rate(r);called=true;result=orig<JudgeFn>(index)(self,mi);}
  if(result)pmmodes::completed(r,self);
 }catch(const std::exception&e){fault(e);}
 try{if(holdScope)holdScope->finish();}catch(const std::exception&e){fault(e);}
 holdScope.reset();
 // Restore temporary game clock and note position even if a managed operation
 // failed. No 'retry original' after an original call has already happened.
 try{if(restoreClock)r.put(clock,"nowTime",now);if(restoreX)r.put(note,"positionX",oldX);}catch(const std::exception&e){fault(e);}
 return called?result:orig<JudgeFn>(index)(self,mi);
}
bool onClick(P s,P m){return noteJudge(s,m,h::click,false);}
bool onDrag(P s,P m){return noteJudge(s,m,h::drag,false);}
bool onHold(P s,P m){
 auto&r=R();P note=nullptr;float duration=0;bool adjusted=false,safeAdjusted=false;int oldSafe=0;
 PlaybackJudgeScope tailRate(r);
 try{
  note=r.get<P>(s,"noteInfor");
  if(pmcontent::shortSourceHold(r,note)){
   duration=r.get<float>(note,"holdTime");
   // Preserve native head quality, but allow the source Hold's final
   // Perfect window. Native Judge checks release BEFORE tail completion.
   registerOne(note);
   P progress=r.get<P>(s,"progressControl");float now=r.get<float>(progress,"nowTime");
   float perfect=r.staticValue<float>(r.klass("JudgeControl"),"PerfectTimeRange","System.Single");
   auto plan=phimod::shortHoldTail(r.get<float>(note,"realTime"),duration,now,perfect,r.get<bool>(s,"judged"),r.get<bool>(s,"missed"),r.get<bool>(s,"judgeOver"));
   r.put(note,"holdTime",plan.adjustedDuration);adjusted=true;
   if(plan.protectRelease){oldSafe=r.get<int>(s,"_safeFrame");if(oldSafe<1){r.put(s,"_safeFrame",1);safeAdjusted=true;}}

  }
 }catch(const std::exception&e){diagf("Short Hold scope setup: %s",e.what());}
 bool watchHead=false;
 if(timingHints::enabled)try{watchHead=!r.get<bool>(s,"judged");}catch(const std::exception&){}
 bool result=false;
 try{result=noteJudge(s,m,h::hold,true);}catch(...){if(adjusted)r.put(note,"holdTime",duration);if(safeAdjusted&&r.get<int>(s,"_safeFrame")<=1)r.put(s,"_safeFrame",oldSafe);throw;}
 if(watchHead && note)try{
  if(r.get<bool>(s,"judged") && !r.get<bool>(s,"isPerfect") && !r.get<bool>(s,"missed")){
   float code=r.get<float>(note,"noteCode"), offset=-r.get<float>(s,"_judgeTime");
   V3 point=r.unbox<V3>(r.call(r.call(s,"get_transform"),"get_position"));
   timingHints::show(code,offset,&point);
  }
 }catch(const std::exception&e){diagf("Hold timing hint: %s",e.what());}
 if(adjusted)r.put(note,"holdTime",duration);
 if(safeAdjusted&&r.get<int>(s,"_safeFrame")<=1)r.put(s,"_safeFrame",oldSafe);
 return result;
}
bool onFlick(P s,P m){return noteJudge(s,m,h::flick,false);}
bool readAccuracy(P self,float &outScore,int &outTotal){
 try{
  auto &r=R();P info=r.get<P>(self,"levelInformation");if(!info)return false;
  int perfect=r.get<int>(self,"perfect"),good=r.get<int>(self,"good");
  int total=r.get<int>(info,"numOfNotes");
  // Accuracy only depends on Perfect/Good and the note total. Bad/Miss are
  // deliberately not read: during result handoff they can be transient or
  // represented differently for holds, while Android uses the same formula.
  if(perfect<0||good<0||total<=0)return false;
  if(static_cast<std::int64_t>(perfect)+good>total)return false;
  float value=phimod::accuracyScore(perfect,good,total);
  if(!std::isfinite(value))return false;
  outScore=value;outTotal=total;return true;
 }catch(...){return false;}
}
void onScoreUpdate(P self,P mi){
  orig<VoidFn>(h::scoreUpdate)(self,mi);
  if(!applying()){if(realtimeAccuracyRoot)try{clearRealtimeAccuracy(R());}catch(...){}return;}
  try{auto &r=R();auto o=attempt->options();
   if(o.noComboScore){float accuracy=0;int total=0;if(readAccuracy(self,accuracy,total)){float value=accuracy*10000.f;r.put(self,"scoreOfNote",1000000.f/total);r.put(self,"_score",value);r.put(self,"_percent",value/1000000.f);char digits[32];snprintf(digits,sizeof(digits),"%07d",int(std::round(value)));r.text(r.get<P>(self,"score"),digits);r.text(r.get<P>(self,"comboText"),"NO COMBO");}}
   updateRealtimeAccuracy(r,self,o.accuracyDisplay);
   if(o.hpEnabled){pmhp::frame(r,attempt->hp());pmhp::scoreFrame(r,self);r.text(r.get<P>(self,"comboText"),"LIFE");r.text(r.get<P>(self,"combo"),std::to_string(int(std::ceil(pmhp::hudLife(attempt->hp())))).c_str());}
   else if(o.autoplay)r.text(r.get<P>(self,"comboText"),"AUTOPLAY");
  }catch(const std::exception&e){lastError=std::string("Score update: ")+e.what();NSLog(@"[PhiMod] %s",lastError.c_str());}
}
P onResultInfo(P self,P mi){
 P result=orig<P(*)(P,P)>(h::resultInfo)(self,mi);
 pmextrasong::captureResult(R(),self,result);
 if(attempt&&attempt->options().noComboScore&&(applying()||inResult))try{float accuracy=0;int total=0;if(readAccuracy(self,accuracy,total)){float value=accuracy*10000.f;R().call(result,"set_Score",{"System.Single"},{&value});}}catch(const std::exception&e){lastError=std::string("No-combo result score: ")+e.what();}
 return result;
}
void onRecord(P self,P result,P mi){if(!pmsecretcourse::active()&&!guard.load())orig<void(*)(P,P,P)>(h::record)(self,result,mi);}
// These two stock calls enumerate save content and cloud summary respectively.
// Other callers (including selectors) must retain the expanded catalog.
template<h::Index I,uintptr_t ReturnRVA> __attribute__((noinline)) P onSaveCatalog(P self,P mi){
 const auto caller=reinterpret_cast<uintptr_t>(__builtin_return_address(0));
 if(caller==reinterpret_cast<uintptr_t>(rt->imageHeader)+ReturnRVA)self=pmcontent::officialSaveCatalog(*rt,self);
 return orig<P(*)(P,P)>(I)(self,mi);
}
bool customRecordID(P song){
 if(!song||rt->string_length(song)<4)return false;
 auto p=rt->string_chars(song);return p[0]=='p'&&p[1]=='m'&&p[2]=='_';
}
P onGetRecord(P self,P song,P level,P mi){
 auto native=orig<P(*)(P,P,P,P)>(h::getRecord);
 if(!customRecordID(song))return native(self,song,level,mi);
 @autoreleasepool {try{
  auto &r=R();NSString *sid=r.string(song),*slot=r.string(level);NSError *error=nil;
  NSDictionary *row=pmlocal::store().get(sid,slot,&error);
  if(!row){
   // Older releases stored these under native keys. Migrate existing bests
   // read-only on first access. Empty slots do not cause file writes.
   P old=native(self,song,level,mi);
   if(old&&!error){NSDictionary *v=pmlocal::values(r,old,sid,slot);
    if([v[@"s"] intValue]||[v[@"a"] floatValue]||[v[@"c"] intValue])pmlocal::store().merge(@[v],nullptr,&error);}
   if(error)diagf("Custom score read: %s",error.localizedDescription.UTF8String);
   return old;
  }
  // UpdateRecord mutates this object. Never return a shared instance that a
  // preview or protected attempt could modify without calling SetSongRecord.
  P rec=r.object_new(r.klass("LevelRecord"));r.call(rec,".ctor");
  r.put(rec,"s",[row[@"s"] intValue]);r.put(rec,"a",[row[@"a"] floatValue]);r.put(rec,"c",[row[@"c"] intValue]);return rec;
 }catch(const std::exception&e){diagf("Custom score lookup: %s",e.what());return native(self,song,level,mi);}}
}
void onSetRecord(P self,P song,P level,P record,P mi){
 if(pmsecretcourse::active()||guard.load())return;
 if(!customRecordID(song)){orig<void(*)(P,P,P,P,P)>(h::setRecord)(self,song,level,record,mi);return;}
 if(!record||!level)return;
 @autoreleasepool {try{
  auto &r=R();NSDictionary *v=pmlocal::values(r,record,r.string(song),r.string(level));
  NSUInteger changed=0;NSError *error=nil;
  if(!pmlocal::store().merge(@[v],&changed,&error)){diagf("Custom score save failed: %s",error.localizedDescription.UTF8String);return;}
  if(changed)[PMContentStore.shared scoresChanged];
 }catch(const std::exception&e){diagf("Custom score save: %s",e.what());}}
}
void onRanking(P self,P mi){if(pmsecretcourse::active()||guard.load())return;try{pmcontent::ranking(R(),self,mi,orig<VoidFn>(h::ranking));}catch(const std::exception&e){diagf("Content ranking isolation: %s",e.what());}}
void onDelete(P key,P mi){if(!pmsecretcourse::active()&&!guard.load())orig<VoidFn>(h::DeleteKey)(key,mi);}
template<h::Index I>void saveInt(P key,int value,P mi){if(!pmsecretcourse::active()&&!guard.load())orig<void(*)(P,int,P)>(I)(key,value,mi);}
template<h::Index I>void saveBool(P key,bool value,P mi){if(!pmsecretcourse::active()&&!guard.load())orig<void(*)(P,bool,P)>(I)(key,value,mi);}
template<h::Index I>void saveFloat(P key,float value,P mi){if(!pmsecretcourse::active()&&!guard.load())orig<void(*)(P,float,P)>(I)(key,value,mi);}
template<h::Index I>void saveString(P key,P value,P mi){if(!pmsecretcourse::active()&&!guard.load())orig<void(*)(P,P,P)>(I)(key,value,mi);}
void onSaveDate(P key,uint64_t value,P mi){if(!pmsecretcourse::active()&&!guard.load())orig<void(*)(P,uint64_t,P)>(h::SaveDate)(key,value,mi);}
static NSString *saveNotice(){
 const auto &o=frozenOptions;
 NSMutableArray *names=[NSMutableArray array];
 if(o.judge)[names addObject:@"自定义判定"];
 if(o.autoplay)[names addObject:@"AutoPlay"];
 if(o.clearNoise)[names addObject:@"Noise Clear"];
 if(o.fullscreen)[names addObject:@"Full Screen"];
 if(o.noComboScore)[names addObject:@"无连击分"];
 if(o.unified)[names addObject:@"Unified"];
 if(o.practiceMode)[names addObject:@"练习模式"];
 if(std::fabs(o.playbackRate-1.f)>.0001f)[names addObject:@"变速"];
 if(!names.count)[names addObject:broken?@"异常保护":@"本局"];
 [names addObject:@"不保存成绩"];
 return [names componentsJoinedByString:@" "];
}
void renderPracticeResult(P self){
 auto &r=R();P gi=r.mainGame(),info=r.get<P>(gi,"levelStartInfo"),result=r.get<P>(gi,"levelResultInfo");
 if(!info||!result)throw std::runtime_error("Result data missing after LevelOver");
 r.put(self,"_gameInformation",gi);r.put(self,"_levelStartInfo",info);r.put(self,"levelResultInfo",result);
 P mask=r.get<P>(gi,"sceneSwitchMask");r.call(mask,"set_texture",{"UnityEngine.Texture"},{nullptr});Color clear{0,0,0,0};r.call(mask,"set_color",{"UnityEngine.Color"},{&clear});
 std::string warnings;
 auto present=[&](const char*stage,auto fn){try{fn();}catch(const std::exception&e){warnings+=std::string(stage)+": "+e.what()+"; ";NSLog(@"[PhiMod] Result %s: %s",stage,e.what());}};
 // Optional audio/cover/name replacements must never prevent the canvas from
 // becoming visible. Each presentation helper has its own failure boundary.
 present("listener",[&]{float volume=1;r.stat(r.klass("GameInformation"),"set_ListenerVolume",{"System.Single"},{&volume});});
 P ctx=r.object_new(r.nested(r.klass("LevelOverControl"),"<>c__DisplayClass43_0"));uint32_t root=r.gchandle_new(ctx,false);
 try{
  r.call(ctx,".ctor");r.put(ctx,"<>4__this",self);P record=r.object_new(r.klass("LevelRecord"));uint32_t rr=r.gchandle_new(record,false);
  try{r.call(record,".ctor");r.put(ctx,"record",record);}catch(...){r.gchandle_free(rr);throw;}r.gchandle_free(rr);
  present("audio prepare",[&]{float zero=0;r.call(r.get<P>(self,"audioSource"),"set_Volume",{"System.Single"},{&zero});});
  present("audio key",[&]{r.call(ctx,"<Start>g__SetResultAudio|1");});
  present("result info",[&]{r.call(ctx,"<Start>g__SetResultInfo|2");});
  present("rating",[&]{int value=r.get<int>(result,"<IntScore>k__BackingField");bool fc=r.unbox<bool>(r.call(result,"get_FullCombo"));r.call(ctx,"<Start>g__SetRatingWithScore|3",{"System.Int32","System.Boolean"},{&value,&fc});});
  present("cover",[&]{r.call(r.get<P>(self,"cover"),"set_Code",{"System.String"},{r.get<P>(info,"illustrationKey")});});
  present("screen ratio",[&]{r.call(ctx,"<Start>g__SetScreenRatio|23");});
  // Critical: independently enable the game canvas even if audio or an
  // optional song-name helper failed. No null Start or silent black screen.
  r.call(ctx,"<Start>g__EnableResultCanvas|21");
  present("BGM",[&]{r.call(ctx,"<Start>g__PlayResultBGM|22");});
  present("practice label",[&]{
    bool lost=attempt&&attempt->options().hpEnabled&&attempt->hp()<=0;
    r.text(r.get<P>(self,"best"),lost?"PHIMOD PRACTICE / TRACK LOST - Not saved":warnings.empty()?"PHIMOD PRACTICE - Scores / RKS / unlocks not saved":"PHIMOD PRACTICE - presentation warning (see status)");
   });
 }catch(...){r.gchandle_free(root);throw;}r.gchandle_free(root);
 lastError=warnings.empty()?"Practice result displayed; saves remain blocked":warnings;
}
P onResultStart(P self,P mi){
  try{if(P next=pmextrasong::chapterTransition(R(),self))return next;}
  catch(const std::exception&e){diagf("EXTRA result route: %s",e.what());pmextrasong::reset(R());}
  clearDoorPresentation();
  try{pmunlock::resultStarted(R(),self);}catch(const std::exception&e){diagf("Unlock result owner: %s",e.what());}
  // Keep Unity's real <Start>d__43 coroutine. It owns result-canvas setup,
  // result audio and the save/unlock ordering; only the protected data path is
  // intercepted by the persistence hooks below.
  if(!guard.load())return orig<P(*)(P,P)>(h::resultStart)(self,mi);
  inResult=true;resultPresented=false;
  try{
   if(attempt){
    for(auto c:attempt->flushPendingHolds()){
     observe(score(),c.code,c.offset,phimod::Rating::Perfect);
     credit(score(),c.code,c.offset,{c.position[0],c.position[1],c.position[2]},c.hold,nullptr);
    }
    attempt->result();
   }
  }catch(const std::exception&e){
   lastError=std::string("Result preparation: ")+e.what();
   NSLog(@"[PhiMod] %s",lastError.c_str());
  }
  return orig<P(*)(P,P)>(h::resultStart)(self,mi);
 }
 bool onResultMove(P iterator,P mi){
  bool more=orig<JudgeFn>(h::resultMove)(iterator,mi);
  try{pmcontent::difficultyResultLabel(R(),iterator);}catch(const std::exception&e){diagf("Difficulty result display: %s",e.what());}
  if(!more)try{pmextrasong::finishedResult(R(),iterator);}catch(const std::exception&e){diagf("EXTRA chapter return: %s",e.what());pmextrasong::reset(R());}
  if(!guard.load())return more;
  if(!more){
   // The native coroutine has finished populating the best-score label.
   try{
    auto&r=R();P owner=r.get<P>(iterator,"<>4__this");
    if(r.alive(owner)){
     P best=r.get<P>(owner,"best");
     if(r.alive(best)){
      bool yes=true;
      r.call(r.call(best,"get_gameObject"),"SetActive",{"System.Boolean"},{&yes});
      r.text(best,saveNotice().UTF8String);
      r.call(best,"set_resizeTextForBestFit",{"System.Boolean"},{&yes});
     }
    }
   }catch(const std::exception&e){diagf("Result save notice: %s",e.what());}
   resultPresented=true;inResult=false;
   try{if(attempt&&attempt->phase()==phimod::Phase::Result)attempt->finishResult();}
   catch(const std::exception&e){lastError=std::string("Result completion: ")+e.what();}
  }
  return more;
 }
void onLifeStart(P self,P mi){
 diagf("SecretChallengeLifeBar.Start active=%d",pmhp::active());
 if(!pmhp::active()){orig<VoidFn>(h::lifeStart)(self,mi);return;}
 try{pmhp::barStart(R(),self);}catch(const std::exception&e){
  lastError=std::string("Native HP bar: ")+e.what();
  diagf("Native HP bar failed: %s",e.what());
  orig<VoidFn>(h::lifeStart)(self,mi);
 }
}
float onLifeNormalized(P self,P game,P mi){
 try{if(pmhp::ownsBar(R(),self))return pmhp::normalized();}
 catch(const std::exception&e){lastError=std::string("Native HP normalized: ")+e.what();diagf("Native HP normalized failed: %s",e.what());}
 return orig<float(*)(P,P,P)>(h::lifeNormalized)(self,game,mi);
}
void onLifeModStart(P self,P mi){
 diagf("SecretChallengeLifeMod.Start active=%d",pmhp::active());
 if(!pmhp::active()){orig<VoidFn>(h::lifeModStart)(self,mi);return;}
 try{pmhp::modStart(R(),self);}catch(const std::exception&e){
  lastError=std::string("Native HP mod: ")+e.what();
  diagf("Native HP mod failed: %s",e.what());
  orig<VoidFn>(h::lifeModStart)(self,mi);
 }
}
void onHPBackgroundStart(P self,P mi){diagf("HPDisplayControl.Start active=%d",pmhp::active());try{pmhp::backgroundBefore(R());}catch(const std::exception&e){lastError=e.what();diagf("HP background capture failed: %s",e.what());}orig<VoidFn>(h::hpBackgroundStart)(self,mi);try{if(pmhp::active())pmhp::frame(R(),attempt?attempt->hp():frozenOptions.hpMax);}catch(const std::exception&e){lastError=e.what();diagf("HP background update failed: %s",e.what());}}
void onLifeUpdate(P self,P mi){
 try{if(pmhp::ownsBar(R(),self)){pmhp::barUpdate(R(),self);return;}}
 catch(const std::exception&e){lastError=std::string("Native HP update: ")+e.what();diagf("Native HP update failed: %s",e.what());orig<VoidFn>(h::lifeUpdate)(self,mi);return;}
 orig<VoidFn>(h::lifeUpdate)(self,mi);
}
 P onProgressLevelOver(P self,P mi){
  pmpauseoffset::close(self);
  if(doorProgress && self!=doorProgress)return orig<P(*)(P,P)>(h::progressLevelOver)(self,mi);
  diagf("ProgressControl.LevelOver enter hpActive=%d",pmhp::active());
  if(doorProgress)settleDoorEnd(self,applying() && self==progress()?attempt.get():nullptr,levelOverStarted);
  try{pmpractice::clear(R());}catch(const std::exception&e){diagf("Practice result cleanup failed: %s",e.what());}
  if(pmhp::active())try{pmhp::finish(R());}catch(const std::exception&e){lastError=std::string("HP result cleanup: ")+e.what();diagf("HP result cleanup failed: %s",e.what());}
  return orig<P(*)(P,P)>(h::progressLevelOver)(self,mi);
 }
void onLevelCodes(P self,P mi){
 uint64_t count=++levelCodesCalls;diagf("LevelControl.SetCodeForNote enter n=%llu",(unsigned long long)count);
 // 4.0.4 Start.MoveNext 0x1585000 wrote chart.offset + game.offset + mainOffset;
 // 0x15850bc calls SetCodeForNote before Progress.Update latches that sum.
 if(!broken && self==currentLevel)try{pmchartoffset::bind(R(),self);pmpauseoffset::bind(R(),R().get<P>(self,"progressControl"),allowPauseOffset);}catch(const std::exception&e){diagf("Chart offset bind: %s",e.what());}
 if(!broken)try{pmcontent::beforeChart(R(),self);pmmodes::beforeCodes(R(),self);}catch(const std::exception&e){fault(e);}
 orig<VoidFn>(h::levelCodes)(self,mi);
 diagf("LevelControl.SetCodeForNote returned n=%llu",(unsigned long long)count);
}
void onLevelInformation(P self,P mi){
 uint64_t count=++levelInfoCalls;diagf("LevelControl.SetInformation enter n=%llu",(unsigned long long)count);
 if(!broken)try{pmcontent::beforeInformation(R(),self);}catch(const std::exception&e){fault(e);}
 orig<VoidFn>(h::levelInfo)(self,mi);
 try{pmhp::rememberChartCount(R(),self);}catch(const std::exception&e){diagf("Chart count cache: %s",e.what());}
 diagf("LevelControl.SetInformation original returned n=%llu",(unsigned long long)count);
 if(!broken){
  try{pmmodes::afterInformation(R(),self);}catch(const std::exception&e){fault(e);}
  try{pmcontent::afterChart(R(),self);}catch(const std::exception&e){diagf("Storyboard setup: %s",e.what());}
  try{
   if(frozenOptions.noise || frozenOptions.clearNoise) pmrpen::clear(R());
   else pmrpen::install(R(),self);
  }catch(const std::exception&e){diagf("RPEN blocking setup: %s",e.what());}
  try{pmfeatures::afterChart(R(),self);}catch(const std::exception&e){diagf("Feature setup: %s",e.what());}
  pmnativeblackplay::levelInformationReady(R(),self);
  try{pmcontent::difficultyIntro(R(),self);}catch(const std::exception&e){diagf("Difficulty intro: %s",e.what());}
 }
 diagf("LevelControl.SetInformation finished n=%llu",(unsigned long long)count);
}
void onAssetCtor(P self,P key,P mi){try{if(pmcontent::assetConstructor(R(),self,key))return;}catch(const std::exception&e){diagf("Content ctor: %s",e.what());}orig<void(*)(P,P,P)>(h::assetCtor)(self,key,mi);}
void onAssetRelease(P self,P mi){try{if(pmcontent::assetRelease(R(),self))return;}catch(const std::exception&e){diagf("Content release: %s",e.what());return;}orig<VoidFn>(h::assetRelease)(self,mi);}
void onAssetReleaseResource(P self,P mi){try{if(pmcontent::assetRelease(R(),self,true))return;}catch(const std::exception&e){diagf("Content ReleaseResource: %s",e.what());return;}orig<VoidFn>(h::assetReleaseResource)(self,mi);}
template<class F>bool contentBoundary(const char*stage,F&&work){
 @try{try{work();return true;}catch(const std::exception&e){lastError=std::string(stage)+": "+e.what();diagf("%s",lastError.c_str());}}
 @catch(NSException*e){lastError=std::string(stage)+": "+(e.reason.UTF8String?:e.name.UTF8String);diagf("%s (%s)",lastError.c_str(),e.name.UTF8String);}
 return false;
}
void onChapterStart(P self,P mi){
 selectorReturn={};
 const bool extraReturned=pmextrasong::track.phase==pmextrasong::Phase::Returning;
 if(pmextrasong::track.phase!=pmextrasong::Phase::Idle)pmextrasong::reset(R());
 bool chapterAutoRouted=false;
 bool *const routedResult=&chapterAutoRouted; // ResumeAfterBoot invokes navigate synchronously.
 if(pmsecretcourse::active())contentBoundary("Secret course return",[&]{pmsecretcourse::menu(R());});
 clearDoorPresentation();
 watchingDoorLaunch=false;
 pmstory::cancelLaunch();
 PMDoorCancelPending();
 try{pmchallenge::cancelVariable(R());}catch(const std::exception&e){diagf("Challenge reset: %s",e.what());}
 // A MOD data failure must not prevent Unity's original chapter UI from starting.
 bool prepared=contentBoundary("Content chapter prepare failed",[&]{pmscene::settingsLeave(R(),"chapter-start");pmcontent::chapterPrepare(R(),self);});
 orig<VoidFn>(h::chapterStart)(self,mi);
 if(prepared)contentBoundary("Content chapter layout failed",[&]{pmcontent::chapterReady(R(),self);});
 contentBoundary("Chapter unlock layout failed",[&]{pmunlock::chapterReady(R(),self);});
 if(prepared && !extraReturned)contentBoundary("Chapter OS boot checkpoint",[&]{
  PMChapterOSResumeAfterBoot(^BOOL(NSString *chapter){
   auto &r=R();P cards=r.get<P>(self,"_chapterInfos");
   for(uintptr_t i=0;cards&&i<r.array_length(cards);++i){
    P card=r.arrayAt(cards,(int)i);
    if(![r.string(r.get<P>(card,"chapterCode")) isEqual:chapter])continue;
    P button=r.get<P>(card,"play");return r.alive(button)&&r.unbox<bool>(r.call(button,"get_interactable"));
   }
   return NO;
  },^BOOL(NSString *chapter){*routedResult=[pmcontent::command(@"chapter",chapter,0)[@"ok"] boolValue];return *routedResult;});
 });
 pmnativecoordinator::chapterReady(R(),self,chapterAutoRouted);
 pmnativecoordinator::chapterMenu(R(),prepared && !chapterAutoRouted?self:nullptr);
}
P onSongInfo(P self,int slot,P mi){P value=orig<P(*)(P,int,P)>(h::songInfo)(self,slot,mi);try{pmcontent::levelInfo(R(),self,slot,value);pmunlock::songInfo(R(),self,slot,value);}catch(const std::exception&e){diagf("Content level info: %s",e.what());}return value;}
P onItemInfo(P self,int slot,P mi){P value=orig<P(*)(P,int,P)>(h::itemInfo)(self,slot,mi);try{pmcontent::levelInfo(R(),R().get<P>(self,"songInfo"),slot,value);pmunlock::itemInfo(R(),self,slot,value);}catch(const std::exception&e){diagf("Content item info: %s",e.what());}return value;}
void onCreateNote(P self,int index,bool above,P mi){
 if(!pmpractice::allowNoteCreation())return;
 if(!pmpracticepreview::creating()){
  auto&r=R();P notes=r.get<P>(self,above?"notesAbove":"notesBelow");
  if(index>=0&&index<r.count(notes)&&pmpracticepreview::settled(r.at(notes,index)))return;
 }
 if(pmcontent::hasNoteController(R(),self,index,above))return;
 orig<void(*)(P,int,bool,P)>(h::lineCreateNote)(self,index,above,mi);
}
void onNoteManager(P self,P mi){
 if(pmextrasong::block(R(),self))return;
 if(pmnativeblackplay::blockNotes(R(),self))return;
 if(songinterruption::tick(songinterruption::Entry::Notes,self))return;
 if(timedlife::tick(songinterruption::Entry::Notes,self,mi))return;
 timedlife::JudgeScope courseWindows(songinterruption::Entry::Notes,self);
 if(pmpractice::entryLoading(R(),self))return;
 if(pmpractice::paused()){try{auto&r=R();ensureFloorArray(r,r.get<P>(self,"levelInformation"));pmpractice::previewFrame(r,self);pmcontent::visuals(r,r.get<P>(self,"progressControl"));}catch(const std::exception&e){diagf("Practice preview failed: %s",e.what());}return;}
 if(applying())try{pmmodes::beginFrame(R(),self);}catch(const std::exception&e){fault(e);}
 bool profile=pmcontent::customLevel();auto nativeStart=std::chrono::steady_clock::now();
 orig<VoidFn>(h::noteManager)(self,mi);
 auto nativeEnd=std::chrono::steady_clock::now();
 pmfeatures::flushHitEffects(R());auto fxEnd=std::chrono::steady_clock::now();
   if(applying())try{pmmodes::frame(R(),self);}catch(const std::exception&e){fault(e);}
 auto modesEnd=std::chrono::steady_clock::now();
 // Native NoteUpdateManager.Update calls JudgeLineControl.UpdateInfo for all
 // lines. Apply custom visibility afterwards, never from a competing Update.
 try{pmcontent::recoverSourceNotes(R(),self);}catch(const std::exception&e){static std::string previous;if(previous!=e.what()){previous=e.what();diagf("Source note recovery failed: %s",e.what());}}
 auto recoveryEnd=std::chrono::steady_clock::now();
 try{auto&r=R();pmcontent::visuals(r,r.get<P>(self,"progressControl"));}catch(const std::exception&e){static std::string previous;if(previous!=e.what()){previous=e.what();diagf("Post-note-manager visuals failed: %s",e.what());}}
 if(profile){
  static P owner=nullptr;static unsigned frames=0;static double nativeMs=0,customMs=0,peakMs=0,fxMs=0,modesMs=0,recoveryMs=0,visualsMs=0;
  if(owner!=self){owner=self;frames=0;nativeMs=customMs=peakMs=fxMs=modesMs=recoveryMs=visualsMs=0;}
  static std::chrono::steady_clock::time_point cadenceStart;
  if(frames==0)cadenceStart=nativeStart;
  auto done=std::chrono::steady_clock::now();double a=std::chrono::duration<double,std::milli>(nativeEnd-nativeStart).count(),b=std::chrono::duration<double,std::milli>(done-nativeEnd).count();
  nativeMs+=a;customMs+=b;peakMs=std::max(peakMs,a+b);
  auto ms=[](auto start,auto end){return std::chrono::duration<double,std::milli>(end-start).count();};fxMs+=ms(nativeEnd,fxEnd);modesMs+=ms(fxEnd,modesEnd);recoveryMs+=ms(modesEnd,recoveryEnd);visualsMs+=ms(recoveryEnd,done);
  if(++frames==300){
   double elapsed=std::chrono::duration<double>(nativeStart-cadenceStart).count();
   NSDictionary*info=NSBundle.mainBundle.infoDictionary;
   diagf("RPE frame cadence: updates=%.1f/s displayMax=%ldHz lowPower=%d thermal=%ld phoneHighRefresh=%d legacyHighRefresh=%d; cadence is CPU updates, not GPU presentation",elapsed>0?299./elapsed:0.,(long)UIScreen.mainScreen.maximumFramesPerSecond,(int)NSProcessInfo.processInfo.lowPowerModeEnabled,(long)NSProcessInfo.processInfo.thermalState,[info[@"CADisableMinimumFrameDurationOnPhone"]boolValue],[info[@"CADisableMinimumFrameDuration"]boolValue]);
   diagf("RPE CPU profile (300 frames): native=%.2fms custom=%.2fms peak=%.2fms; excludes GPU",nativeMs/frames,customMs/frames,peakMs);diagf("RPE CPU split (300 frames): fx=%.2fms modes=%.2fms recovery=%.2fms visuals=%.2fms",fxMs/frames,modesMs/frames,recoveryMs/frames,visualsMs/frames);frames=0;nativeMs=customMs=peakMs=fxMs=modesMs=recoveryMs=visualsMs=0;}
 }
}
P onSkinInstantiate(P original,P mi){P clone=orig<P(*)(P,P)>(h::skinInstantiate)(original,mi);
 // Shared generic Instantiate is also used by title/chapters and can run on
 // worker threads. Custom hit effects belong only to a scoped note update.
 if(ready&&!broken&&[NSThread isMainThread]&&diagnosticJudgeControl)contentBoundary("Skin hit effect",[&]{pmfeatures::skinEffectCreated(R(),original,clone,diagnosticJudgeControl);});return clone;
}
template<h::Index I>void onSkinSound(P self,int index,P mi){if(ready&&!broken&&[NSThread isMainThread])try{if(pmfeatures::playSkinSound(R(),self,index))return;}catch(const std::exception&e){diagf("Skin hitsound: %s",e.what());}orig<void(*)(P,int,P)>(I)(self,index,mi);}
bool onBlocking(P self,V2 point,P*out,P mi){
 if(applying())try{bool handled=false;bool value=pmmodes::blocking(R(),{point.x,point.y},out,handled);if(handled)return value;}catch(const std::exception&e){fault(e);}
 if(ready && !broken && pmrpen::ownsCarrierTouches(R(),self))return pmrpen::blocking(R(),self,point.x,point.y,out);
 if(orig<bool(*)(P,V2,P*,P)>(h::blocking)(self,point,out,mi))return true;
 return ready && !broken && pmrpen::blocking(R(),self,point.x,point.y,out);
}
void onBlockLate(P self,P mi){orig<VoidFn>(h::blockLate)(self,mi);if(applying())try{pmmodes::late(R(),self);}catch(const std::exception&e){fault(e);}}
void onHoldMove(P self,P mi){
 DiagnosticJudgeScope effectScope(self);
 // Native NoteMove reads missed/timeOfJudge to fade and emit Hold effects.
 // Set them BEFORE the original, as in Android; sample the hole afterwards.
 if(applying())try{pmmodes::holdMove(R(),self);}catch(const std::exception&e){fault(e);}
 pmfeatures::beforeNoteMove(R(),self,true);
 try{pmcontent::prepareHoldHitFX(R(),self);}catch(const std::exception&e){diagf("Hold hit FX sorting failed: %s",e.what());}
 orig<VoidFn>(h::holdMove)(self,mi);
 try{pmcontent::noteMoved(R(),self,true);}catch(const std::exception&e){diagf("Hold visual failed: %s",e.what());}
 pmfeatures::noteMoved(R(),self,true);
 if(applying())try{pmmodes::moved(R(),self,true);}catch(const std::exception&e){fault(e);}
}
template<h::Index i>void onNoteMove(P self,P mi){pmfeatures::beforeNoteMove(R(),self,false);orig<VoidFn>(i)(self,mi);pmfeatures::noteMoved(R(),self,false);try{pmcontent::noteMoved(R(),self,false);pmcontent::finishNoteGeometry(R(),self,false);}catch(const std::exception&e){diagf("RPE note visual/skin failed: %s",e.what());}if(applying())try{pmmodes::moved(R(),self);}catch(const std::exception&e){fault(e);}}
void onNormalStart(P self,P mi){
 try{rememberSelector(R(),self);}catch(const std::exception&e){diagf("Remember selector: %s",e.what());}
 if(pmextrasong::track.phase!=pmextrasong::Phase::Idle)pmextrasong::reset(R());
 // OS scene::play owns a separate native transition, never this list entry.
 PMCancelSongInterruptionLaunch();
 pmstory::captureLaunch();
 watchingDoorLaunch=true;
 try{if(pmunlock::beforeStart(R(),self,^{pmnativecoordinator::normalStart(R(),self);try{pmcontent::selectorLoadingEnd(R(),true);}catch(const std::exception&e){diagf("Selector loading resume: %s",e.what());}orig<VoidFn>(h::normalStart)(self,mi);try{pmcontent::difficultyTransitionLabel(R(),self);}catch(const std::exception&e){diagf("Difficulty transition: %s",e.what());}}))return;}
 catch(const std::exception&e){diagf("Unlock start gate failed: %s",e.what());return;}
 pmnativecoordinator::normalStart(R(),self);
 try{pmcontent::selectorLoadingEnd(R(),true);}catch(const std::exception&e){diagf("Selector loading start: %s",e.what());}
 orig<VoidFn>(h::normalStart)(self,mi);try{pmcontent::difficultyTransitionLabel(R(),self);}catch(const std::exception&e){diagf("Difficulty transition: %s",e.what());}
}
using MainlineCheckFn=void(*)(P,P,int*,P*,bool*,P*,P);
void onMainlineCheckSongUnlock(P self,P songID,int*unlockType,P*chartUnlocked,bool*appeared,P*unlockInfo,P mi){
 orig<MainlineCheckFn>(h::mainlineCheckUnlock)(self,songID,unlockType,chartUnlocked,appeared,unlockInfo,mi);
 if(!PMSettingBool("mainlineUnlock"))return;
 try{
  auto&r=R();NSString*identifier=r.string(songID);
  if(!pmcontent::isMainlineSong(identifier))return;
  if(unlockType)*unlockType=-1;
  if(appeared)*appeared=true;
  if(chartUnlocked&&*chartUnlocked){
   P song=r.call(self,"GetSongInformation",{"System.String"},{songID});
   P difficulty=song?r.get<P>(song,"difficulty"):nullptr;
   uintptr_t count=r.array_length(*chartUnlocked);
   for(uintptr_t i=0;i<count;++i){
    bool unlocked=false;
    if(difficulty&&i<r.array_length(difficulty)){
     float rating=r.unbox<float>(r.arrayAt(difficulty,(int)i));
     unlocked=std::isfinite(rating)&&rating>0;
    }
    r.arrayPutBool(*chartUnlocked,(int)i,unlocked);
   }
  }
  if(unlockInfo)*unlockInfo=r.managedString(@"");
 }catch(const std::exception&e){diagf("Mainline CheckSongUnlock failed: %s",e.what());}
}
namespace os = pmnativeosscene;
template<h::Index slot, os::Route route>
void onOSController(P self, P mi) {
 if (!os::ownsController(R(), route, self)) orig<VoidFn>(slot)(self, mi);
}
// IL2CPP passes UnityEngine.SceneManagement.Scene by value (one int32 field).
struct SceneValue { int32_t handle; };
void onOSSceneLoaded(SceneValue scene, int32_t mode, P mi) {
 if(mode==0)pmnativecoordinator::chapterExitSingle(R(),scene.handle);
 if(mode==0)pmnativecoordinator::chapterSingle(R(),scene.handle);
 pmnativeblackplay::sceneLoaded(R(),scene.handle,mode);
 if (os::sceneLoaded(R(), scene.handle, mode)) return;
 orig<void(*)(SceneValue,int32_t,P)>(h::osSceneLoaded)(scene, mode, mi);
 if (mode==0 && !pmnativecoordinator::transitioning()) contentBoundary("Selector entry route",[&]{
     if(os::isSongSelector(R(),scene.handle))pmcontent::selectorSceneLoaded(R(),scene.handle);
 });
}
void onOSSceneUnloaded(SceneValue scene, P mi) {
 timedlife::unload(scene.handle);
 songinterruption::gameplay.unloaded(scene.handle);
 bool owned = os::sceneUnloaded(R(), scene.handle);
 pmnativecoordinator::sceneUnloaded(R(), scene.handle, owned);
 if (!owned)
  orig<void(*)(SceneValue,P)>(h::osSceneUnloaded)(scene, mi);
}
void onMainlinePhase1Start(P self,P mi){
 if(os::ownsController(R(),os::Route::C9,self))return;
 orig<VoidFn>(h::mainlinePhase1Start)(self,mi);
 if(!PMSettingBool("mainlineUnlock"))return;
 try{pmunlock::mainlinePhase1Start(R(),self);}catch(const std::exception&e){diagf("Mainline Chapter9 phase1 entry failed: %s",e.what());}
}
void onMainlinePhase1ToPhase2(P self,P mi){
 try{if(pmunlock::mainlinePhase1ToPhase2(R(),self))return;}catch(const std::exception&e){diagf("Mainline Chapter9 phase transition failed: %s",e.what());}
 orig<VoidFn>(h::mainlinePhase1ToPhase2)(self,mi);
}
void onMainlineApplyMapCover(P self,P mi){
 orig<VoidFn>(h::mainlineApplyMapCover)(self,mi);
 try{pmunlock::mainlineApplyMapCover(R(),self);}catch(const std::exception&e){diagf("Mainline Chapter9 map cover failed: %s",e.what());}
}

void onSelector(P self,P mi){
 // An OS handoff or a modal can consume Update without disabling the selector.
 struct SearchGuard { bool presented=false; ~SearchGuard(){if(!presented)pmscene::closeSongSearch();} } searchGuard;
 if(pmsecretcourse::active())contentBoundary("Secret course selector return",[&]{pmsecretcourse::menu(R());});
 clearDoorPresentation();
 if(cancelIdleDoorLaunch(self))pmstory::cancelLaunch();
 if(!pmnativecoordinator::transitioning() && (pmchallenge::atResult || pmchallenge::cursor>=0 || pmchallenge::hpRoot))pmchallenge::cancelVariable(R());
 if(pmnativecoordinator::stageSelector(R(),self,^{orig<VoidFn>(h::selector)(self,mi);}))return;
 if(pmnativecoordinator::transitioning())return;
 bool modal=false;if(!contentBoundary("Selector modal",[&]{modal=pmunlock::selectorModalUpdate(R(),self);})||modal){pmnativecoordinator::abortSelectorEntry(R());return;}
 contentBoundary("Selector row restore",[&]{pmcontent::restoreSelectorRowVisibility(R(),self);});
 bool difficultyTouch=false;contentBoundary("Difficulty touch",[&]{difficultyTouch=pmcontent::difficultyInput(R(),self);});
 bool access=false;if(!contentBoundary("Selector chapter access",[&]{access=pmunlock::selectorAccess(R(),self);})||!access){pmnativecoordinator::abortSelectorEntry(R());return;}
 contentBoundary("Selector content prepare",[&]{pmcontent::prepareSelectorItems(R(),self);pmcontent::selectorLoadingBegin(R(),self);});
 if(selectorReturn.pending){
  if(guard.load() && !pmsecretcourse::active())contentBoundary("Selector return",[&]{restoreSelector(R(),self);});
  else selectorReturn={};
 }
 if(!difficultyTouch)orig<VoidFn>(h::selector)(self,mi);
 contentBoundary("Difficulty transition display",[&]{pmcontent::difficultyTransitionLabel(R(),self);});
 contentBoundary("Selector shortcuts",[&]{pmscene::selectorFrame(R(),self);});
 contentBoundary("Selector content",[&]{pmcontent::selectorFrame(R(),self);});
 contentBoundary("Selector unlock",[&]{pmunlock::tick(R(),self);});
  contentBoundary("Selector difficulty UI",[&]{pmcontent::selectorDifficultyUI(R(),self);});
 contentBoundary("Selector loading",[&]{pmcontent::selectorLoadingFrame(R(),self);});
 contentBoundary("Chapter OS entry",[&]{pmnativecoordinator::selectorFrame(R(),self);});
 contentBoundary("Song search",[&]{pmscene::searchFrame(R(),self);searchGuard.presented=true;});
}
void onSelectorOff(P self,P mi){

 pmnativecoordinator::abortSelectorEntry(R());if(cancelIdleDoorLaunch(self,true))pmstory::cancelLaunch();try{pmcontent::difficultySelectorOff(R());pmcontent::selectorLoadingEnd(R(),false);pmscene::selectorOff(R());pmunlock::clear(R(),true);}catch(const std::exception&e){lastError=e.what();}orig<VoidFn>(h::selectorOff)(self,mi);}
void onSetting(P self,P mi){if(!pmscene::settingsPreviewSuspended(R(),self))orig<VoidFn>(h::setting)(self,mi);static std::string previous;try{pmunlock::clear(R());pmscene::settingsFrame(R(),self);previous.clear();}catch(const std::exception&e){lastError=e.what();if(previous!=lastError){previous=lastError;diagf("MOD settings update failed: %s",e.what());}}}
void onSettingTab(P self,int index,P mi){try{if(pmscene::settingsTabRequest(R(),self,index))return;}catch(const std::exception&e){lastError=e.what();diagf("MOD tab routing failed target=%d: %s",index,e.what());return;}orig<void(*)(P,int,P)>(h::settingTab)(self,index,mi);}
void onSettingBack(P self,P mi){try{pmscene::settingsLeave(R(),"back-button");}catch(const std::exception&e){lastError=e.what();}orig<VoidFn>(h::settingBack)(self,mi);}
#include "PMChallengeResults.hpp"
bool onChallengeAdvance(P self,P mi){
 if(pmchallenge::variable())try{
  auto&r=R();if(r.get<int>(self,"<>1__state")==0 && !pmchallenge::advance(r))return false;
 }catch(const std::exception&e){
  diagf("Free challenge transition: %s",e.what());auto&r=R();pmchallenge::cancelVariable(r);
  try{r.stat(r.type("UnityEngine.SceneManagement","SceneManager"),"LoadScene",{"System.String"},{r.string_new("SongSelector")});}catch(const std::exception&error){diagf("Challenge exit: %s",error.what());}return false;
 }
 contentBoundary("Challenge intro artwork",[&]{auto&r=R();if(r.get<int>(self,"<>1__state")==0)pmcontent::prepareChallengeArtwork(r);});
 bool yielded = orig<JudgeFn>(h::challengeAdvance)(self,mi);
 if (yielded) contentBoundary("Challenge intro labels", [&]{
  auto &r = R();
  if (r.get<int>(self,"<>1__state") == 1) pmcontent::challengeIntroLabels(r,self);
 });
 return yielded;
}
void onChallengeResultStart(P self,P mi){
 clearDoorPresentation();
 auto&r=R();if(pmsecretcourse::active())contentBoundary("Secret course result",[&]{pmsecretcourse::result(r);});
 if(pmchallengeresults::start(r,self))return;
 orig<VoidFn>(h::challengeResultStart)(self,mi);pmchallengeresults::afterStart(r,self);
}
bool dispatchModButton(P self){
 if(pmchallengeresults::press(R(),self))return true;
 try{if(pmunlock::selectorButtonBlocked(R(),self))return true;}catch(const std::exception&e){diagf("Selector modal button: %s",e.what());return true;}
 try{if(pmcontent::pressDifficultyButton(R(),self))return true;}catch(const std::exception&e){diagf("Difficulty page: %s",e.what());return true;}
 try{if(pmunlock::beforeResultContinue(R(),self))return true;}catch(const std::exception&e){diagf("Unlock result Continue: %s",e.what());}
 try{if(pmunlock::pressRequirement(R(),self))return true;}catch(const std::exception&e){diagf("Unlock details button: %s",e.what());return true;}
 try{if(pmunlock::blockChallengeButton(R(),self))return true;}catch(const std::exception&e){diagf("Challenge access guard: %s",e.what());return true;}
 if(!pmscene::ownsButton(self))return false;
 try{auto&r=R();if(!r.unbox<bool>(r.call(self,"IsActive"))||!r.unbox<bool>(r.call(self,"IsInteractable")))return true;pmscene::press(r,self);}
 catch(const std::exception&e){lastError=std::string("MOD button: ")+e.what();NSLog(@"[PhiMod] %s",lastError.c_str());}
 return true; // Only an owned clone is consumed. All game buttons pass through.
}
void onPress(P self,P mi){if(pmnativecoordinator::press(R(),self))return;if(pmpauseoffset::press(self))return;if(dispatchModButton(self))return;
 auto stock=^{orig<VoidFn>(h::button)(self,mi);};
 if(!pmnativecoordinator::chapterPlay(R(),self,stock))stock();}
void onPointerClick(P self,P event,P mi){
 if(pmnativecoordinator::pointerClick(R(),self,event))return;
 if(pmpauseoffset::press(self,event))return;
 if(pmchallengeresults::pointerClick(R(),self,event))return;
 try{if(pmunlock::selectorButtonBlocked(R(),self))return;}catch(const std::exception&e){diagf("Selector modal click: %s",e.what());return;}
 if(pmcontent::ownsDifficultyButton(self)){try{if(R().enumValue(R().call(event,"get_button"),"UnityEngine.EventSystems.PointerEventData.InputButton")==0)pmcontent::pressDifficultyButton(R(),self);}catch(const std::exception&e){diagf("Difficulty page click: %s",e.what());}return;}
 if(pmunlock::ownsRequirementButton(self)){try{if(R().enumValue(R().call(event,"get_button"),"UnityEngine.EventSystems.PointerEventData.InputButton")==0)pmunlock::pressRequirement(R(),self);}catch(const std::exception&e){diagf("Unlock details click: %s",e.what());}return;}
 try{if(pmunlock::blockChallengeButton(R(),self))return;}catch(const std::exception&e){diagf("Challenge click guard: %s",e.what());return;}
 if(pmscene::ownsButton(self)){
  try{P value=R().call(event,"get_button");int button=0;P raw=R().object_unbox(value);if(!raw)throw std::runtime_error("Invalid pointer button");memcpy(&button,raw,sizeof(button));if(button==0)dispatchModButton(self);}
  catch(const std::exception&e){lastError=e.what();}return;
 }
 // 4.0.4 inlines Press inside both outer handlers (direct UnityEvent.Invoke).
 // Never retain pooled pointer data across Lua/texture preparation. After a
 // checked left click the stock Press trampoline performs the same dispatch.
 // Resolve metadata before consuming the event. If unavailable, the original
 // outer handler below still has its live PointerEventData on this stack.
 static P pressMethod=nullptr;
 if(!pressMethod)contentBoundary("Chapter Play trampoline",[&]{pressMethod=R().resolve(R().type("UnityEngine.UI","Button"),"Press");});
 if(pressMethod && pmnativecoordinator::chapterPointer(R(),self,event,^{orig<VoidFn>(h::button)(self,pressMethod);}))return;
 orig<void(*)(P,P,P)>(h::buttonClick)(self,event,mi);
}
void onSubmit(P self,P event,P mi){
 if(pmnativecoordinator::press(R(),self))return;
 if(pmpauseoffset::press(self))return;
 if(dispatchModButton(self))return;
 // Retail OnSubmit does not read BaseEventData; preserve its pressed-state tail.
 if(pmnativecoordinator::chapterPlay(R(),self,^{orig<void(*)(P,P,P)>(h::buttonSubmit)(self,nullptr,mi);}))return;
 orig<void(*)(P,P,P)>(h::buttonSubmit)(self,event,mi);
}
void onCheck(P self,int finger,P mi,h::Index i){
 // Fullscreen positional scope for initial Tap/Flick candidate collection.
 auto fn=orig<void(*)(P,int,P)>(i);if(!applying()||!attempt->options().fullscreen){PlaybackJudgeScope rate(R());fn(self,finger,mi);return;}
 auto &r=R();std::vector<std::pair<P,float>> restore;bool called=false;
 try{
  P lines=r.get<P>(self,"judgeLineControls");P notes=r.get<P>(self,"chartNoteSortByTime");float now=r.get<float>(self,"nowTime");
  int total=r.count(notes),low=0,high=total;
  while(low<high){int mid=low+(high-low)/2;if(r.get<float>(r.at(notes,mid),"realTime")<now-.5f)low=mid+1;else high=mid;}
  for(int n=low;n<total;++n){P note=r.at(notes,n);if(r.get<float>(note,"realTime")>now+.5f)break;
   int li=r.get<int>(note,"judgeLineIndex")/2;if(li<0||li>=r.count(lines))continue;
   P line=r.at(lines,li);P xs=r.get<P>(line,"fingerPositionX");
   if(finger<0||!xs||uintptr_t(finger)>=r.array_length(xs))continue;
   float localX=r.unbox<float>(r.arrayAt(xs,finger));
   float old=r.get<float>(note,"positionX");restore.push_back({note,old});r.put(note,"positionX",localX);
  }
  {PlaybackJudgeScope rate(r);called=true;fn(self,finger,mi);}
 }catch(const std::exception&e){fault(e);}
 try{for(auto p:restore)r.put(p.first,"positionX",p.second);}catch(const std::exception&e){fault(e);}
 if(!called){PlaybackJudgeScope rate(r);fn(self,finger,mi);}
}
void onCheckNote(P s,int f,P m){onCheck(s,f,m,h::checkNote);}
void onCheckFlick(P s,int f,P m){onCheck(s,f,m,h::checkFlick);}
}
bool pmsecretcourse::backendReady(){return ready&&!broken;}
@implementation PMHookBackend
+ (NSDictionary *)install {
 if(ready)return [self status];
 ++installAttempts;
 if(installAttempts==1)reportRuntimeBuild();
 if(installAttempts<=3||installAttempts%10==0)diagf("PMHookBackend.install attempt=%u",installAttempts);
 @try{try{
  auto candidate=std::make_unique<Runtime>();candidate->open();candidate->mainGame();auto &r=*candidate;
  const section_64 *code=nullptr,*data=nullptr;auto cursor=reinterpret_cast<const uint8_t*>(r.imageHeader+1);auto end=cursor+r.imageHeader->sizeofcmds;
  for(uint32_t i=0;i<r.imageHeader->ncmds;++i){if(cursor+8>end)throw std::runtime_error("Invalid hook load commands");auto cmd=reinterpret_cast<const load_command*>(cursor);
   if(cmd->cmdsize<8||cmd->cmdsize>size_t(end-cursor))throw std::runtime_error("Invalid hook command size");
   if(cmd->cmd==LC_SEGMENT_64){auto seg=reinterpret_cast<const segment_command_64*>(cmd);if(cmd->cmdsize<sizeof(*seg)||seg->nsects>(cmd->cmdsize-sizeof(*seg))/sizeof(section_64))throw std::runtime_error("Invalid hook section count");auto secs=reinterpret_cast<const section_64*>(seg+1);
    for(uint32_t k=0;k<seg->nsects;++k){auto sec=secs+k;bool c=!strncmp(seg->segname,"__TEXT",16)&&!strncmp(sec->sectname,"__pmghook",16);bool d=!strncmp(seg->segname,"__DATA",16)&&!strncmp(sec->sectname,"__pmgame",16);
     if(c||d){if((c&&seg->initprot!=5)||(d&&seg->initprot!=3))throw std::runtime_error("Expected RX hook/RW state");if(sec->addr<seg->vmaddr||sec->size>seg->vmsize||sec->addr-seg->vmaddr>seg->vmsize-sec->size)throw std::runtime_error("Hook section outside segment");if(c)code=sec;else data=sec;}
    }}cursor+=cmd->cmdsize;
  }
  if(!code||!data)throw std::runtime_error("UnityFramework has no PhiMod gameplay patches. Repackage from the original iOS 4.0.4 or 4.0.5 IPA with current tools; replacing PhiMod alone cannot install hooks.");
  if(code->size!=32+(sizeof(h::Entry)+48)*h::Count||data->size!=sizeof(h::Slot)*h::Count){
   uint64_t installed=code->size>=32?(code->size-32)/(sizeof(h::Entry)+48):0;
   throw std::runtime_error("UnityFramework/PhiMod hook mismatch: IPA has "+std::to_string(installed)+", framework requires "+std::to_string(h::Count)+". Repackage from original iOS 4.0.4 or 4.0.5 with current tools; do not replace only PhiMod.");
  }
  auto base=reinterpret_cast<const uint8_t*>(r.imageHeader);auto desc=base+code->addr;uint32_t ver,count;uint64_t state;
  memcpy(&ver,desc+16,4);memcpy(&count,desc+20,4);memcpy(&state,desc+24,8);
  if(memcmp(desc,PMGameplayProtocol,16)||ver!=h::version||count!=h::Count||state!=data->addr)throw std::runtime_error("Gameplay protocol mismatch");
  auto entries=reinterpret_cast<const h::Entry*>(desc+32);
  for(uint32_t i=0;i<h::Count;++i){
   auto e=entries[i];uint64_t gate=code->addr+32+sizeof(h::Entry)*h::Count+48*i;
   if(e.site!=h::expected[i].site||e.original!=h::expected[i].original||e.gateway!=gate+40||gate+48>code->addr+code->size)throw std::runtime_error("Gateway manifest mismatch");
   uint32_t siteWord,first,back;memcpy(&siteWord,base+e.site,4);memcpy(&first,base+e.gateway,4);memcpy(&back,base+e.gateway+4,4);
   auto branch=[](uint64_t a,uint64_t b){return 0x14000000u|(uint32_t((int64_t(b)-int64_t(a))/4)&0x03ffffffu);};
   if(siteWord!=branch(e.site,gate)||first!=e.original||back!=branch(e.gateway+4,e.site+4))throw std::runtime_error("Gateway instructions mismatch");
   uint64_t pc=gate,slot=state+i*8;int64_t delta=(int64_t(slot&~4095ULL)-int64_t((pc+4)&~4095ULL))/4096;
   uint32_t adrp=0x90000010u|((uint32_t(delta)&3)<<29)|(((uint32_t(delta)>>2)&0x7ffff)<<5);
   uint32_t words[12]={0xa9bf47f0,adrp,uint32_t(0x91000210u|((slot&4095)<<10)),0xf9400210,0xb40000b0,0xaa1003f1,0xf94003f0,0x910043ff,0xd61f0220,0xa8c147f0,e.original,branch(pc+44,e.site+4)};
   if(memcmp(base+gate,words,sizeof(words)))throw std::runtime_error("Entry gate instruction mismatch");
   gateways[i]=const_cast<uint8_t*>(base)+e.gateway;
  }
  // Scalar fields are size/type checked before publishing any callback.
  r.field(r.klass("JudgeControl"),"progressControl","ProgressControl",false);
  r.field(r.klass("JudgeControl"),"stopJudge","System.Boolean",false);
  r.field(r.klass("ProgressControl"),"_isFirstTimeLaunch","System.Boolean",false);
  r.field(r.klass("ProgressControl"),"_isFirstTimeLaunchInGuide","System.Boolean",false);
  r.field(r.klass("ProgressControl"),"isPlaying","System.Boolean",false);
  r.field(r.klass("ProgressControl"),"_playPrepared","System.Boolean",false);
  r.field(r.klass("ProgressControl"),"_volumeSet","System.Boolean",false);
  r.field(r.klass("ProgressControl"),"nowTime","System.Single",false);
  r.field(r.klass("ProgressControl"),"_audioLength","System.Single",false);
  r.field(r.klass("ProgressControl"),"_offset","System.Single",false);
  r.field(r.klass("ProgressControl"),"_startTime","System.Single",false);
  r.field(r.klass("ProgressControl"),"_overTime","System.Single",false);
  r.field(r.klass("ProgressControl"),"leave","System.Boolean",false);
  r.field(r.klass("ProgressControl"),"levelBreak","System.Boolean",false);
  r.field(r.klass("ProgressControl"),"_inChallengeMode","System.Boolean",false);
  r.field(r.klass("ProgressControl"),"_nowFrameIndex","System.Int32",false);
  r.field(r.klass("ProgressControl"),"_timeSum","System.Single",false);
  r.field(r.klass("ProgressControl"),"audioTime","System.Single",false);
  r.field(r.klass("ProgressControl"),"lowPassFilterLerpDuration","System.Single",false);
  r.field(r.klass("ProgressControl"),"lowPassCutoffFrequency","System.Single",false);
  r.field(r.klass("ProgressControl"),"difficultyIndex","System.Int32",false);
  r.field(r.klass("ProgressControl"),"_leaveTime","System.Single",false);
  r.field(r.klass("LevelInformation"),"chartLoaded","System.Boolean",false);
  r.field(r.klass("LevelInformation"),"levelBegan","System.Boolean",false);
  r.field(r.klass("LevelInformation"),"judgeLines","System.Collections.Generic.List<UnityEngine.GameObject>",false);
  r.field(r.klass("LevelInformation"),"floorPositions","System.Single[]",false);
  r.field(r.klass("AddressableAudioSource"),"audioSource","UnityEngine.AudioSource",false);
  r.field(r.klass("AddressableAudioSource"),"startTime","System.Single",false);
  r.field(r.klass("AddressableAudioSource"),"time","System.Single",false);
  r.field(r.klass("AddressableAudioSource"),"internalTime","System.Single",false);
  r.field(r.klass("AddressableAudioSource"),"playFlag","System.Boolean",false);
  r.field(r.klass("AddressableAudioSource"),"loadOver","System.Boolean",false);
  r.field(r.klass("JudgeControl"),"nowTime","System.Single",false);
   r.resolve(r.klass("GameInformation"),"GetSongInformation",{"System.String"});
   r.field(r.klass("SongsItem"),"difficulty","System.Single[]",false);
   pmunlock::validate(r);
   r.field(r.klass("GameInformation"),"levelResultInfo","LevelResultInfo",false);
   r.field(r.klass("GameInformation"),"noteCodes","System.Collections.Generic.List<System.Single>",false);
   r.field(r.klass("GameInformation"),"nowChallengeIndex","System.Int32",false);
   r.field(r.klass("GameInformation"),"challengeSongItems","System.Collections.Generic.List<Phigros2.SongSelector.Scripts.ChallengeSongItem>",false);
   r.field(r.type("Phigros2.SongSelector.Scripts","ChallengeSongItem"),"result","LevelResultInfo",false);
   r.field(r.type("Phigros2.SongSelector.Scripts","ChallengeSongItem"),"noteCodes","System.Collections.Generic.List<System.Single>",false);
  r.field(r.klass("ScoreControl"),"_score","System.Single",false);
  r.field(r.klass("ScoreControl"),"_percent","System.Single",false);
  r.field(r.klass("ScoreControl"),"scoreOfNote","System.Single",false);
  r.field(r.klass("ScoreControl"),"_combo","System.Int32",false);
  r.field(r.klass("ScoreControl"),"isAllPerfect","System.Boolean",false);
  r.field(r.klass("ScoreControl"),"isFullCombo","System.Boolean",false);
  r.field(r.klass("ScoreControl"),"maxcombo","System.Int32",false);
  r.field(r.klass("ScoreControl"),"perfect","System.Int32",false);
  r.field(r.klass("ScoreControl"),"good","System.Int32",false);
  r.field(r.klass("ScoreControl"),"bad","System.Int32",false);
  r.field(r.klass("ScoreControl"),"miss","System.Int32",false);
  r.field(r.klass("ScoreControl"),"early","System.Int32",false);
  r.field(r.klass("ScoreControl"),"late","System.Int32",false);
  r.field(r.klass("ScoreControl"),"noteScale","System.Single",false);
  r.field(r.klass("ScoreControl"),"scoreFrozen","System.Boolean",false);
  r.field(r.klass("ScoreControl"),"comboBlocked","System.Boolean",false);
  r.field(r.klass("ClickControl"),"isVisible","System.Boolean",false);
  r.field(r.klass("ClickControl"),"isJudged","System.Boolean",false);
  r.field(r.klass("DragControl"),"isVisible","System.Boolean",false);
  r.field(r.klass("DragControl"),"isJudged","System.Boolean",false);
  r.field(r.klass("HoldControl"),"isVisible","System.Boolean",false);
  r.field(r.klass("HoldControl"),"scale","System.Single",false);
  r.field(r.klass("HoldControl"),"timeOfJudge","System.Single",false);
  r.field(r.klass("HoldControl"),"isJudged","System.Boolean",false);
  r.field(r.klass("HoldControl"),"missed","System.Boolean",false);
  r.field(r.klass("HoldControl"),"judged","System.Boolean",false);
  r.field(r.klass("HoldControl"),"judgeOver","System.Boolean",false);
  r.field(r.klass("HoldControl"),"isPerfect","System.Boolean",false);
  r.field(r.klass("HoldControl"),"_holdHeadIsDestroyed","System.Boolean",false);
  r.field(r.klass("HoldControl"),"_safeFrame","System.Int32",false);
  r.field(r.klass("HoldControl"),"_judgeTime","System.Single",false);
  r.field(r.klass("FlickControl"),"isVisible","System.Boolean",false);
  r.field(r.klass("FlickControl"),"isJudged","System.Boolean",false);
  r.field(r.klass("ChartNote"),"type","System.Int32",false);
  r.field(r.klass("ChartNote"),"time","System.Int32",false);
  r.field(r.klass("ChartNote"),"positionX","System.Single",false);
  r.field(r.klass("ChartNote"),"holdTime","System.Single",false);
  r.field(r.klass("ChartNote"),"speed","System.Single",false);
  r.field(r.klass("ChartNote"),"floorPosition","System.Single",false);
  r.field(r.klass("ChartNote"),"isJudged","System.Boolean",false);
  r.field(r.klass("ChartNote"),"isJudgedForFlick","System.Boolean",false);
  r.field(r.klass("ChartNote"),"realTime","System.Single",false);
  r.field(r.klass("ChartNote"),"judgeLineIndex","System.Int32",false);
  r.field(r.klass("ChartNote"),"noteIndex","System.Int32",false);
  r.field(r.klass("ChartNote"),"noteCode","System.Single",false);
  r.field(r.klass("LevelInformation"),"offset","System.Single",false);
  r.field(r.klass("LevelInformation"),"noteScale","System.Single",false);
  r.field(r.klass("LevelInformation"),"scale","System.Single",false);
  r.field(r.klass("LevelInformation"),"numOfNotes","System.Int32",false);
  r.field(r.klass("LevelInformation"),"stopBeforeBegan","System.Boolean",false);
  r.field(r.klass("LevelInformation"),"ApFcIsOn","System.Boolean",false);
  r.field(r.klass("LevelInformation"),"chartLoaded","System.Boolean",false);
  r.field(r.klass("LevelInformation"),"levelBegan","System.Boolean",false);
  r.field(r.klass("LevelInformation"),"levelOver","System.Boolean",false);
  r.field(r.klass("LevelInformation"),"canLevelOver","System.Boolean",false);
  r.field(r.klass("LevelInformation"),"canPause","System.Boolean",false);
  r.field(r.klass("LevelInformation"),"hitFxIsOn","System.Boolean",false);
  r.field(r.klass("LevelInformation"),"musicVol","System.Single",false);
  r.field(r.klass("LevelInformation"),"judgeLineColorSetOver","System.Boolean",false);
  r.field(r.klass("JudgeLineControl"),"index","System.Int32",false);
  r.field(r.klass("JudgeLineControl"),"theta","System.Single",false);
  r.field(r.klass("JudgeLineControl"),"isShowingPic","System.Boolean",false);
  r.field(r.klass("JudgeLineControl"),"numOfFingers","System.Int32",false);
  r.field(r.klass("JudgeLineControl"),"nowSpeedIndex","System.Int32",false);
  r.field(r.klass("JudgeLineControl"),"nowDisappearIndex","System.Int32",false);
  r.field(r.klass("JudgeLineControl"),"nowMoveIndex","System.Int32",false);
  r.field(r.klass("JudgeLineControl"),"nowRotateIndex","System.Int32",false);
  r.field(r.klass("JudgeLineControl"),"nowProductIndexAbove","System.Int32",false);
  r.field(r.klass("JudgeLineControl"),"nowProductIndexBelow","System.Int32",false);
  r.field(r.klass("JudgeLineControl"),"lastProductIndexAbove","System.Int32",false);
  r.field(r.klass("JudgeLineControl"),"lastProductIndexBelow","System.Int32",false);
  r.field(r.klass("JudgeLineControl"),"nowTime","System.Single",false);
  r.field(r.klass("JudgeLineControl"),"noteScale","System.Single",false);
  r.field(r.klass("JudgeLineControl"),"chordSupport","System.Boolean",false);
  r.field(r.klass("JudgeLineControl"),"moveScale","System.Single",false);
  // Resolve critical result contracts BEFORE publishing any callback pointer.
  pmpractice::validate(r);
  r.resolve(r.klass("AddressableAudioSource"),"Update");
  P ctx=r.nested(r.klass("LevelOverControl"),"<>c__DisplayClass43_0");
  for(auto name:{"<Start>g__SetResultAudio|1","<Start>g__SetResultInfo|2","<Start>g__SetScreenRatio|23","<Start>g__EnableResultCanvas|21","<Start>g__PlayResultBGM|22"})r.resolve(ctx,name);
  r.resolve(ctx,"<Start>g__SetRatingWithScore|3",{"System.Int32","System.Boolean"});
  P resultIterator=r.nested(r.klass("LevelOverControl"),"<Start>d__43");
  r.field(resultIterator,"<>1__state","System.Int32",false);
  r.field(resultIterator,"<>2__current","System.Object",false);
  r.field(resultIterator,"<>4__this","LevelOverControl",false);
  r.resolve(r.klass("AddressableAudioSource"),"set_Volume",{"System.Single"});
  pmhp::validate(r);pmmodes::validate(r);pmcontent::validate(r);
  rt=std::move(candidate);pmcontent::attach(*rt);pmfeatures::attach(*rt);pmunlock::attach(*rt);
  P callbacks[h::Count]={reinterpret_cast<P>(onAwake),reinterpret_cast<P>(onDestroy),reinterpret_cast<P>(onProgressStart),reinterpret_cast<P>(onProgressUpdate),reinterpret_cast<P>(onMiss),reinterpret_cast<P>(onBad),reinterpret_cast<P>(onGood),reinterpret_cast<P>(onPerfect),reinterpret_cast<P>(onScoreUpdate),reinterpret_cast<P>(onResultInfo),reinterpret_cast<P>(onClick),reinterpret_cast<P>(onDrag),reinterpret_cast<P>(onHold),reinterpret_cast<P>(onFlick),reinterpret_cast<P>(onRecord),reinterpret_cast<P>(onSetRecord),reinterpret_cast<P>(onRanking),reinterpret_cast<P>(onResultStart),reinterpret_cast<P>(onResultMove),reinterpret_cast<P>(onSelector),reinterpret_cast<P>(onSelectorOff),reinterpret_cast<P>(onSetting),reinterpret_cast<P>(onSettingTab),reinterpret_cast<P>(onSettingBack),reinterpret_cast<P>(onPress),reinterpret_cast<P>(onCheckNote),reinterpret_cast<P>(onCheckFlick),reinterpret_cast<P>(onDelete),reinterpret_cast<P>(saveBool<h::SaveBool>),reinterpret_cast<P>(saveInt<h::SaveInt>),reinterpret_cast<P>(saveFloat<h::SaveFloat>),reinterpret_cast<P>(onSaveDate),reinterpret_cast<P>(saveString<h::SaveString>),reinterpret_cast<P>(saveBool<h::LegacySaveBool>),reinterpret_cast<P>(saveInt<h::LegacySaveInt>),reinterpret_cast<P>(saveFloat<h::LegacySaveFloat>),reinterpret_cast<P>(saveString<h::LegacySaveString>),reinterpret_cast<P>(onPointerClick),reinterpret_cast<P>(onSubmit),reinterpret_cast<P>(onLifeStart),reinterpret_cast<P>(onLifeNormalized),reinterpret_cast<P>(onLifeModStart),reinterpret_cast<P>(onHPBackgroundStart),reinterpret_cast<P>(onProgressLevelOver),reinterpret_cast<P>(onLifeUpdate),reinterpret_cast<P>(onLevelCodes),reinterpret_cast<P>(onLevelInformation),reinterpret_cast<P>(onNoteManager),reinterpret_cast<P>(onBlocking),reinterpret_cast<P>(onBlockLate),reinterpret_cast<P>(onHoldMove),reinterpret_cast<P>(onNoteMove<h::clickMove>),reinterpret_cast<P>(onNoteMove<h::dragMove>),reinterpret_cast<P>(onNoteMove<h::flickMove>),reinterpret_cast<P>(onJudgeUpdate),reinterpret_cast<P>(onAddressableAudioUpdate),reinterpret_cast<P>(onCreateNote),reinterpret_cast<P>(onAssetCtor),reinterpret_cast<P>(onAssetRelease),reinterpret_cast<P>(onSongInfo),reinterpret_cast<P>(onItemInfo),reinterpret_cast<P>(onAssetReleaseResource),reinterpret_cast<P>(onChapterStart),reinterpret_cast<P>(onNormalStart),reinterpret_cast<P>(onMainlineCheckSongUnlock),reinterpret_cast<P>(onMainlinePhase1Start),reinterpret_cast<P>(onMainlinePhase1ToPhase2),reinterpret_cast<P>(onMainlineApplyMapCover),reinterpret_cast<P>(onSkinInstantiate),reinterpret_cast<P>(onSkinSound<h::skinSoundHit>),reinterpret_cast<P>(onSkinSound<h::skinSoundNA>),reinterpret_cast<P>(onSkinSound<h::skinSoundUnity>),reinterpret_cast<P>(onChallengeAdvance),reinterpret_cast<P>(onChallengeResultStart),
    reinterpret_cast<P>(onOSController<h::osSaturnOSStart, os::Route::SaturnOS>),
    reinterpret_cast<P>(onOSController<h::osC8Start, os::Route::C8>),
    reinterpret_cast<P>(onOSController<h::osC8Update, os::Route::C8>),
    reinterpret_cast<P>(onOSController<h::osC8OnDisable, os::Route::C8>),
    reinterpret_cast<P>(onOSController<h::osC9Awake, os::Route::C9>),
    reinterpret_cast<P>(onOSController<h::osC9OnEnable, os::Route::C9>),
    reinterpret_cast<P>(onOSController<h::osC9OnDisable, os::Route::C9>),
    reinterpret_cast<P>(onOSController<h::osC9OnDestroy, os::Route::C9>),
    reinterpret_cast<P>(onOSController<h::osC9Update, os::Route::C9>),
    reinterpret_cast<P>(onOSController<h::osC9Phase2Awake, os::Route::C9Phase2>),
    reinterpret_cast<P>(onOSController<h::osC9Phase2Start, os::Route::C9Phase2>),
    reinterpret_cast<P>(onOSController<h::osC9Phase2OnDestroy, os::Route::C9Phase2>),
    reinterpret_cast<P>(onOSSceneLoaded),
    reinterpret_cast<P>(onOSSceneUnloaded),
    reinterpret_cast<P>(onGetRecord),
    reinterpret_cast<P>(onSaveCatalog<h::saveSongs,0x1571978>),
    reinterpret_cast<P>(onSaveCatalog<h::summarySongs,0x1564d58>)};
  auto slots=reinterpret_cast<h::Slot*>(const_cast<uint8_t*>(base)+state);
  for(uint32_t i=0;i<h::Count;++i)__atomic_store_n(&slots[i].callback,reinterpret_cast<uint64_t>(callbacks[i]),__ATOMIC_RELEASE);
  os::hooksInstalled();
  ready=true;lastError="91 offline entry hooks v2 installed; verify on device";diagf("PMHookBackend.install success hooks=%u judgeUpdate=1 audioUpdate=1",h::Count);return [self status];
 }catch(const std::exception&e){lastError=e.what();if(installAttempts<=3||installAttempts%10==0)diagf("PMHookBackend.install failed: %s",e.what());return [self status];}
 }@catch(NSException*e){lastError=std::string("Initialization exception: ")+(e.reason.UTF8String?:e.name.UTF8String);if(installAttempts<=3||installAttempts%10==0)diagf("PMHookBackend.install failed: %s",lastError.c_str());return [self status];}
}
+ (BOOL)protectJudgeChange {
 if(!ready||broken)return NO;
 guard.store(true); // Also covers toggles between LevelControl.Awake/Start.
 return YES;
}
+ (NSDictionary *)practiceCommand:(NSInteger)action {
 if(pmextrasong::ownsAttempt.load())return @{@"ok":@NO,@"message":@"EXTRA story track owns this attempt"};
 if(timedlife::phase==timedlife::Phase::holding || timedlife::phase==timedlife::Phase::recovering)return @{ @"ok":@NO,@"message":@"HP phase owns this attempt" };
 if(songinterruption::gameplay.holding())return @{ @"ok":@NO,@"message":@"Song interruption owns this attempt" };
 if(pmsecretcourse::active())return @{@"ok":@NO,@"message":@"Native LIFE course owns this attempt"};
 if(!ready||broken||!rt)return @{ @"ok":@NO,@"message":@"Gameplay backend unavailable" };
 try{auto&r=R();auto options=PMReadOptions([[PMSettings shared] snapshot]);float position=[[[PMSettings shared] value:@"practicePosition"] floatValue];
  bool ok=action==6?pmpractice::updateRange(r,options):pmpractice::command(r,(int)action,options.playbackRate,position);
  if(ok && action!=8 && !(action==4 && options.playbackRate==1.f))abandonBoundDoor();
  if(ok&&action==4&&attempt&&attempt->phase()==phimod::Phase::Playing){auto changed=attempt->options();changed.playbackRate=options.playbackRate;attempt->request(changed);if(!attempt->sync())throw std::runtime_error("Could not apply live practice rate");frozenOptions.playbackRate=options.playbackRate;if(changed.requiresSaveProtection())guard.store(true);}
  if(ok&&pmpractice::consumeRestart())restartPracticeSession();
  std::string message=ok?pmpractice::status(r):"Practice command unavailable: enable range practice before entering a song, wait for chart loading, and check the range";
  return @{ @"ok":@(ok),@"message":[NSString stringWithUTF8String:message.c_str()] ?: @"Practice command failed" };
 }catch(const std::exception&e){diagf("Practice command failed: %s",e.what());return @{ @"ok":@NO,@"message":[NSString stringWithUTF8String:e.what()] ?: @"Practice command failed" };}
}
+ (NSDictionary *)practiceStatus {
 if(!ready||broken||!rt)return @{ @"ok":@NO,@"message":@"Gameplay backend unavailable" };
 try{auto&r=R();auto s=pmpractice::state(r);return @{ @"ok":@YES,@"message":[NSString stringWithUTF8String:pmpractice::status(r).c_str()] ?: @"Practice status unavailable",@"state":@{ @"active":@(s.active),@"segment":@(s.segment),@"paused":@(s.paused),@"countdown":@(s.countdown),@"ended":@(s.ended),@"loop":@(s.loop),@"countIn":@(s.countIn),@"ready":@(s.ready),@"playing":@(s.playing),@"start":@(s.start),@"end":@(s.end),@"duration":@(s.duration),@"cursor":@(s.cursor),@"rate":@(s.rate),@"effectiveRate":@(s.effectiveRate) } };}
 catch(const std::exception&e){return @{ @"ok":@NO,@"message":[NSString stringWithUTF8String:e.what()] ?: @"Practice status failed" };}
}
+ (NSDictionary*)contentSnapshot {return pmcontent::officialSnapshot();}
+ (NSDictionary*)contentCommand:(NSString*)action identifier:(NSString*)identifier slot:(NSInteger)slot {
 if(!ready){[self install];}
 if(!ready||broken||!rt){
  NSString*reason=[NSString stringWithUTF8String:lastError.c_str()]?:@"Unknown backend initialization error";
  NSString*message=[NSString stringWithFormat:@"PhiMod backend unavailable.\n\n%@\n\nSee PhiMod diagnostics for PMHookBackend.install failed. If the hook counts differ, rebuild the IPA with the current packaging tools, including UnityFramework.",reason];
  diagf("Content command rejected (%s): %s",action.UTF8String,lastError.c_str());
  return @{@"ok":@NO,@"message":message,@"backendReady":@(ready),@"expectedHookCount":@(h::Count)};
 }
 return pmcontent::command(action,identifier,(int)slot);
}
+ (void)contentPulse {pmcontent::pulse();}
+ (NSDictionary *)status {
 NSString*practice=@"unavailable";if(ready&&rt&&[NSThread isMainThread])try{practice=[NSString stringWithUTF8String:pmpractice::status(R()).c_str()] ?: @"unavailable";}catch(...){}
 return @{ @"ok":@(ready&&!broken),@"ready":@(ready),@"failedClosed":@(broken),@"saveGuard":@(guard.load()),@"hookCount":@(ready?h::Count:0),@"judgeUpdateHook":@(judgeUpdateSeen),@"judgeUpdateCalls":@(judgeUpdateCalls),@"progressUpdateCalls":@(progressUpdateCalls),@"practice":practice,@"autoplay":@(applying()&&attempt->options().autoplay),@"hp":@(attempt?attempt->hp():0),@"noiseReady":@(ready&&!broken),@"unifiedReady":@(ready&&!broken),@"diagnosticPath":PMDiagnosticsPath(),@"diagnosticTail":PMDiagnosticsTail(80),@"message":[NSString stringWithUTF8String:lastError.c_str()] ?: @"Backend error" };
}
@end

#include "PMNativeOSCoordinator.hpp"
#include "PMContentRuntime.hpp"
#include "PMSceneUI.hpp"
#include <deque>
#include "PMNativeOSChapterExit.hpp"
#import "PMOSAuthorProgress.h"
#import <QuartzCore/QuartzCore.h>
#include "PMIL2CPP.hpp"
#include "PMNativeOSScene.hpp"
#include "PMNativeOSStartSound.hpp"
#include "PMNativeOSBlackPlay.hpp"
#include "PMNativeOSNavigation.hpp"
#import "PMChapterFacePreference.h"
#include "PMNativeOSEnterScene.hpp"
#include "PMNativeOSTransition.hpp"
#import "PMNativeOSEntryTimeline.h"
#include "PMNativeOSMap.hpp"
#include "PMNativeOSDetail.hpp"
#include "PMNativeOSChrome.hpp"
#include "PMNativeOSRows.hpp"
#include "PMExtraSong.hpp"
#include "PMNativeOSSwitch.hpp"
#import "PMNativeOSProgram.h"
#import "PMNativeOSAudio.h"
#import "PMNativeOSLoadError.h"
#import "PMNativeOSActions.hpp"
#import "PMChapterOS.h"
#import "PMOSCheckpoint.h"
#import "PMContentStore.h"
#import "PMDoorRun.h"
#import "PMChapterSecretCourse.h"
#import "PMStoryCueRun.h"
#import "PMSongInterruption.h"
#import "PMDiagnostics.h"
#import "PMUnlockMedia.h"
#include "PMUnlockRuntime.hpp"
namespace pmnativecoordinator {
using pmbridge::Runtime; using pmbridge::P;
namespace scene=pmnativeosscene; namespace chrome=pmnativechrome; namespace map=pmnativeosmap; namespace rows=pmnativeosrows; namespace panel=pmnativedetail; namespace toggle=pmnativeswitch; namespace transition=pmnativeostran;
namespace {
enum class Mode { idle, loading, list, listPending, listCut, entering, map, mapCut, detail, returning };
Mode mode=Mode::idle;
Runtime *game=nullptr; P selector=nullptr; uint64_t generation=0,visit=0,mapID=0,detailID=0;
PMNativeOSProgram *program; NSString *chapter; NSDictionary *detail,*selected;
NSArray<NSDictionary *> *choices; NSInteger lifeTier=0; NSUInteger revision=0;
uint64_t requestedEntry=0;
int handoffScene=0; // Only the selector scene that received this return may consume it.
pmnativeosnavigation::Visit navigation;
bool gated=false,busy=false; chrome::View chromeView;
PMNativeOSActions *actions;
BOOL (^mountMap)(void);
BOOL (^applyCheckpoint)(NSDictionary *);
dispatch_source_t clockSource;
transition::Ticket cutTicket=0;
bool listStaging=false, targetPrepared=false, cutToList=false;
int stableListFrames=0;
void (^resumeAuthoredLoad)(BOOL)=nil;
void (^mapRevealed)(void)=nil;
pmnativeenterscene::Clock enterSceneClock;
void cancelRouteCut();
void targetReady(Runtime&);
void pollPreparedMap(Runtime*,uint64_t,uint64_t,transition::Ticket);
void beginChapterCut(Runtime&);
void stopClock(){if(clockSource){dispatch_source_cancel(clockSource);clockSource=nil;}}
struct ScheduledUnlock { int index; double remaining; };
std::deque<ScheduledUnlock> unlockQueue;
double previousUnlockTick=0;
uint64_t audioMap=0, acceptedAudioTap=0;
int audioScreen=-1;double audioPageTime=0;
bool audioHostSuspended=true, audioStarting=false, audioRevealed=false;
void resetMapAudio(){
 [program.audio resetPlayback];[program.audio setSuspended:YES];
 audioMap=0;audioScreen=-1;audioPageTime=0;audioHostSuspended=true;audioStarting=false;audioRevealed=false;
}
void syncMapAudio(Runtime &r){
 PMNativeOSAudio *audio=program.audio;if(!audio)return;
 int screen=-1;double time=0;bool running=false;
 const bool valid=mapID && map::playbackState(r,mapID,screen,time,running);
 const bool detailFace=mode==Mode::detail;
 const bool foreground=UIApplication.sharedApplication.applicationState==UIApplicationStateActive;
 // Retire the old page before any resume, including a switch made while held.
 if(audioScreen>=0 && (!valid || audioMap!=mapID || audioScreen!=screen || time<audioPageTime)){
  [audio resetPlayback];audioScreen=-1;
 }
 const bool active=valid && audioRevealed && !cutTicket && foreground && !audioStarting && !PMUnlockMediaBusy() &&
                   ((mode==Mode::map && running) || detailFace);
 if(!active){
  if(!audioHostSuspended){[audio setSuspended:YES];audioHostSuspended=true;}
  return;
 }
 [audio setPageClockHeld:detailFace];
 if(audioScreen!=screen)[audio activateScreen:screen time:time];
 // Install the destination before unpausing the adapter.
 if(audioHostSuspended){[audio setSuspended:NO];audioHostSuspended=false;}
 [audio tickAt:time active:YES];audioMap=mapID;
 audioScreen=screen;audioPageTime=time;
}
void mapTapAccepted(uint64_t owner,int index){
 if(owner!=mapID || mode!=Mode::map || busy || !program.audio || index<0 ||
    index>=program.page->nodes)return;
 syncMapAudio(*game);
 if(audioHostSuspended)return;
 const PMOSNode &node=program.page->elements[index];
 [program.audio tap:++acceptedAudioTap node:@(node.id) time:audioPageTime];
}
void clearScene(Runtime &r,uint64_t closingVisit=visit){resetMapAudio();enterSceneClock.reset();mapRevealed=nil;unlockQueue.clear();previousUnlockTick=0;stopClock(); [actions invalidate]; actions=nil; mountMap=nil; applyCheckpoint=nil; if(detailID)panel::close(r,detailID);detailID=0;if(mapID)map::close(r,mapID);mapID=0;if(closingVisit)chrome::close(r,closingVisit);chromeView={};rows::release();detail=nil;selected=nil;choices=nil;busy=false;}
NSDictionary *entry(NSDictionary *card){NSString *sid=card[@"sid"]?:card[@"installedID"];if(!sid)return nil;NSMutableDictionary *e=[@{@"songID":sid} mutableCopy];if(card[@"difficulty"])e[@"difficulty"]=card[@"difficulty"];return [e copy];}
NSDictionary *songPresentation(NSDictionary *choice,NSDictionary *card){
 if([card[@"normalDetail"] boolValue])return nil;
 NSString *sid=choice[@"songID"]?:card[@"sid"]?:card[@"installedID"];
 return (sid.length?program.visibleBySong[sid][@"presentation"]:nil)?:card[@"presentation"];
}
NSArray *options(NSDictionary *card){
 NSArray *replays=card[@"replaySongs"];NSDictionary *e=entry(card);
 NSArray *all=card[@"choices"] ?: (replays.count?replays:e?@[e]:@[]);
 // Derive permission from this Lua challenge, not from a reused song/card entry.
 const bool challengeAccess=([card[@"challengeID"] length]&&![card[@"lockedChallenge"] boolValue]) || [card[@"sceneTrack"] boolValue];
 NSMutableArray *scoped=[NSMutableArray arrayWithCapacity:all.count];
 for(NSDictionary *choice in all){NSMutableDictionary *copy=[choice mutableCopy];
  copy[@"challengeAccess"]=@(challengeAccess);[scoped addObject:[copy copy]];}
 all=[scoped copy];
 if([card[@"normalDetail"] boolValue] || [card[@"sceneTrack"] boolValue])return all;
 NSDictionary *display=card[@"presentation"]?:songPresentation(e,card);
 if(!display[@"showAT"] || [display[@"showAT"] boolValue])return all;
 NSMutableArray *visible=[NSMutableArray array];
 for(NSDictionary *choice in all){NSString *name=choice[@"difficulty"]?:program.visibleBySong[choice[@"songID"]][@"difficulty"];
  if(!name.length || [name caseInsensitiveCompare:@"AT"]!=NSOrderedSame)[visible addObject:choice];}
 return [visible copy];
}
void discardHandoff(){handoffScene=0;}
int sceneHandle(Runtime &r,P sceneValue){
 struct SceneValue { int32_t handle; };
 if(!sceneValue || r.object_get_class(sceneValue)!=r.type("UnityEngine.SceneManagement","Scene"))
     throw std::runtime_error("Unexpected selector scene");
 return r.unbox<SceneValue>(sceneValue).handle;
}
#include "PMNativeOSSelectorEntry.inc"
void returned(Runtime &r,uint64_t token,bool ok){
 if(&r!=game || mode!=Mode::returning || token!=visit || !token)return;
 visit=0;
 mode=Mode::idle; // Retail/challenge selectors may never call ready().
 program=nil;
 if(ok){
     try { handoffScene=sceneHandle(r,r.stat(r.type("UnityEngine.SceneManagement","SceneManager"),"GetActiveScene")); }
     catch(const std::exception &e){PMDiagnosticsWrite(e.what());}
 }
 if(!handoffScene){discardHandoff();if(listStaging)cancelRouteCut();}
}
bool leave(Runtime &r,bool back){
 if(mode!=Mode::detail&&mode!=Mode::map&&mode!=Mode::mapCut&&mode!=Mode::entering)return false;
 if(!(back ? scene::leaveToChapter(r,returned) : scene::leaveToSongSelector(r,returned)))return false;
 mode=Mode::returning;clearScene(r);return true;
}
bool presentMap(Runtime &r){
 mode=Mode::map;
 const bool entry=program && program.page->enterScene.declared && !program.entrySceneSeen && !enterSceneClock.finished;
 busy=entry;
 const bool shown=chrome::present(r,visit,chrome::Face::Map,!entry,0,!gated)&&map::present(r,mapID,true,!enterSceneClock.committing,!entry);
 if(shown && entry){int page=-1;double time=0;bool running=false;if(map::playbackState(r,mapID,page,time,running)&&running)enterSceneClock.shown(time);}
 if(shown){navigation.presentedOS(chapter.UTF8String?:"");syncMapAudio(r);}
 return shown;
}
void closePanel(Runtime &r){if(detailID)panel::close(r,detailID);detailID=0;detail=nil;choices=nil;selected=nil;if(!presentMap(r))leave(r,false);}
bool rowFor(NSDictionary *e,rows::Row &out){return e&&rows::lookup(e[@"songID"],e[@"difficulty"],out,[e[@"challengeAccess"] boolValue]);}
unsigned allowedSlots(NSArray *available){unsigned mask=0;for(NSDictionary *e in available){rows::Row row;if(rowFor(e,row)&&row.slot>=0&&row.slot<4)mask|=1u<<row.slot;}return mask;}
// Availability wins over a cosmetic lock, including for slots shared by multiple rows.
unsigned detailLocks(NSDictionary *card,NSArray *available){
 unsigned requested=[card[@"lockedSlotMask"] unsignedIntValue];
 return requested ? requested & ~allowedSlots(available) : 0;
}
// A stock-detail choice does not consume the authored presentation or its error.
NSString *detailError(NSDictionary *choice,NSDictionary *card){
 return [card[@"normalDetail"] boolValue] ? nil : program.visibleBySong[choice[@"songID"]][@"presentationError"];
}
void openPanel(Runtime &r,NSDictionary *card){
 if(!card||mode!=Mode::map)return;
 NSArray *available=options(card);NSDictionary *first=nil;rows::Row row;
 for(NSDictionary *entry in available){if(rowFor(entry,row)){first=entry;break;}}
 if(!first){PMDiagnosticsWrite("Chapter OS: selected song has no available difficulty");return;}
 NSString *displayError=detailError(first,card);if(displayError.length){PMOSShowLoadError(displayError);return;}
 // The detail copy belongs to this selection. Its creation must not block entry to the map.
 if(!chrome::resetDetail(r,visit)){presentMap(r);return;}
 map::present(r,mapID,false,false,false);chrome::present(r,visit,chrome::Face::Detail,false);
 panel::Speech speech{card[@"speechHeading"],card[@"caption"],[card[@"seconds"] doubleValue],card[@"waveform"]};
 detailID=panel::open(r,program.nativeChapter==8?panel::Style::c8:panel::Style::c9,chromeView.detailRoot,row.row,row.slot,speech,false,row.cover,songPresentation(first,card),detailLocks(card,available));
 if(!detailID){if(!presentMap(r))leave(r,false);return;}
 detail=card;selected=first;choices=available;mode=Mode::detail;syncMapAudio(r);
 if(!chrome::present(r,visit,chrome::Face::Detail,true,allowedSlots(choices)))closePanel(r);
}
bool playSelection(Runtime &r,NSDictionary *card,NSDictionary *choice);
void showDetail(Runtime &r, NSDictionary *card) {
    if (!card || mode != Mode::map || [card[@"lockedChallenge"] boolValue]) return;
    if (!card[@"challengeID"] || ([card[@"replaySongs"] count] && ![card[@"introOnReplay"] boolValue])) { openPanel(r,card); return; }
    uint64_t token = visit;
    auto afterIntro = ^(BOOL completed) {
        if (visit != token || mode != Mode::map) return;
        if (!presentMap(*game) || !completed) return;
        NSDictionary *e = options(card).firstObject;
        // Keep the complete challenge descriptor until the exact chart starts.
        if (![card[@"showDetail"] boolValue] && e && playSelection(*game,card,e)) return;
        openPanel(*game,card);
    };
    if (![card[@"intro"] count]) { afterIntro(YES); return; }
    busy=true;
    map::present(r,mapID,true,false,false);
    chrome::present(r,visit,chrome::Face::Map,false);
    syncMapAudio(r);
    if (![actions playIntro:card completion:afterIntro]) {
        PMDiagnosticsWrite("Native chapter intro unavailable");
        presentMap(r);
    }
}
void scheduleUnlock(int index){
 const auto *page=program.page;
 if(!page || index<0 || index>=page->unlockAnimationCount)return;
 const auto &spec=page->unlockAnimations[index];
 if(spec.once && spec.seen)return;
 for(const auto &queued:unlockQueue)if(queued.index==index)return;
 unlockQueue.push_back({index,spec.after});
}
// A rejected follow-up must release the frozen entrance without consuming its edition.
// begin() may reject immediately, or accept and report failure several frames later.
void recoverEntryFollowup(Runtime &r,uint64_t token,uint64_t epoch,uint64_t owner){
 if(visit!=token || generation!=epoch || mapID!=owner || mode!=Mode::map || !enterSceneClock.committing)return;
 enterSceneClock.complete();
 if(!map::displayPage(r,owner,program.page->enterScene.toScreen) || !presentMap(r))leave(r,false);
}
void tickEntryScene(Runtime &r){
 if(mode!=Mode::map || !program || !program.page->enterScene.declared || program.entrySceneSeen || enterSceneClock.finished)return;
 if(UIApplication.sharedApplication.applicationState!=UIApplicationStateActive)return;
 const auto spec=program.page->enterScene;
 // Resource-only work while the entrance owns input. Never select the target
 // or run its Lua lifecycle early; displayPage below is the sole activation.
 if(enterSceneClock.running && !enterSceneClock.committing)map::preloadPage(r,mapID,spec.toScreen);
 int page=-1;double pageTime=0;bool running=false;
 if(!map::playbackState(r,mapID,page,pageTime,running) || !running || !enterSceneClock.claim(pageTime,spec.duration))return;
 map::present(r,mapID,true,false,false);
 const uint64_t token=visit,epoch=generation,owner=mapID;
 if(program.entryFollowup){
  // A completed return scene can hand off to one exact chapter song. Keep the
  // map input fenced until its launch arm has accepted the native StartInfo.
  NSDictionary *track=program.entryFollowup;
  busy=false; // Allow this one Start; the claimed clock keeps map input fenced.
  NSDictionary *choice=options(track).firstObject;
  if(!track[@"launchError"] && choice && playSelection(r,track,choice))return;
  PMOSShowLoadError(track[@"launchError"] ?: @"额外曲目启动失败。重新进入章节可重试。");
  recoverEntryFollowup(r,token,epoch,owner);
  return;
 }
 [program markEntrySceneSeen:^(BOOL saved){
  if(visit!=token || generation!=epoch || mapID!=owner || mode!=Mode::map)return;
  if(!saved)PMDiagnosticsWrite("Chapter OS entry scene completion could not be saved; retry next visit");
 }];
 // The completed animation owns this handoff. Its tiny persistent write remains
 // asynchronous; storage latency must not freeze the final frame/input here.
 enterSceneClock.complete();
 if(!map::displayPage(r,mapID,spec.toScreen) || !presentMap(r))leave(r,false);
}
void tickUnlocks(Runtime &r){
 double now=CACurrentMediaTime(),elapsed=previousUnlockTick?now-previousUnlockTick:0;
 previousUnlockTick=now;
 if(mode!=Mode::map || busy || unlockQueue.empty() || UIApplication.sharedApplication.applicationState!=UIApplicationStateActive)return;
 auto &head=unlockQueue.front();
 // Count time only while the map can accept input. Ignore suspended/background gaps.
 if(elapsed>=0 && elapsed<1)head.remaining-=elapsed;
 if(head.remaining>0)return;
 int index=head.index;unlockQueue.pop_front();
 uint64_t token=visit,epoch=generation;
 busy=true;
 map::present(r,mapID,true,false,false);chrome::present(r,visit,chrome::Face::Map,false);
 syncMapAudio(r);
 BOOL accepted=[actions playUnlockAtIndex:index completion:^(BOOL ok){
   if(token!=visit || epoch!=generation || mode!=Mode::map)return;
   if(!ok)PMDiagnosticsWrite("Chapter OS: unlock animation interrupted or unavailable");
   presentMap(*game);
 }];
 if(!accepted)presentMap(r);
}
void activate(uint64_t mapVisit, int index) {
    if (mode != Mode::map || busy || mapID != mapVisit) return;
    if (actions.cardOnly) {
        [actions activateCardNode:index open:^(NSDictionary *card){ showDetail(*game,card); }
                          rebuild:^{ if (!mountMap || !mountMap()) leave(*game,false); }];
        return;
    }
    busy=true;
    uint64_t epoch=generation;
    [program clickNode:index completion:^(BOOL ok,const PMOSAction *a){
        if (epoch!=generation || mapID!=mapVisit || mode!=Mode::map) return;
        busy=false;
        if (!ok) { PMDiagnosticsWrite(a->error); return; }
        gated=a->listSwitchHidden; lifeTier=a->selectedLifeTier;
        Runtime &r=*game;
        chrome::present(r,visit,chrome::Face::Map,true,0,!gated);
        if(a->unlockAnimation){scheduleUnlock(a->unlockAnimation-1);return;}
        if (a->checkpoint || a->revealTitle[0]) {
            busy=true;
            map::present(r,mapID,true,false,false);
            chrome::present(r,visit,chrome::Face::Map,false);
            syncMapAudio(r);
            BOOL shown;
            if (a->checkpoint) {
                shown=[actions checkpoint:a resume:^(NSDictionary *record){
                    if (!applyCheckpoint || !applyCheckpoint(record)) presentMap(*game);
                } leave:^{ if (!leave(*game,gated)) presentMap(*game); }];
            } else {
                NSDictionary *card = a->song>0 && NSUInteger(a->song)<=program.order.count ? program.visibleBySong[program.order[a->song-1]] : nil;
                shown=[actions reveal:a fromNode:index completion:^(PMNativeRevealChoice choice){
                    if (!presentMap(*game) || !card || choice==PMNativeRevealContinue) return;
                    NSDictionary *e=entry(card);
                    if (choice==PMNativeRevealStart && e && playSelection(*game,card,e)) return;
                    showDetail(*game,card);
                }];
            }
            if (!shown) { PMDiagnosticsWrite("Native chapter action could not be presented"); presentMap(r); }
            return;
        }
        if (a->challenge>0 && NSUInteger(a->challenge)<=program.challengeRows.count) { showDetail(r,program.challengeRows[a->challenge-1]); return; }
        if (a->song>0 && NSUInteger(a->song)<=program.order.count) { showDetail(r,program.visibleBySong[program.order[a->song-1]]); return; }
        if (a->dest>=0) { if(map::displayPage(r,mapID,a->dest))syncMapAudio(r); }
        else if (a->element>=0) map::setElement(r,mapID,a->element,a->visible);
    }];
}
scene::Route chapterRoute() {
    if (program.nativeChapter == 8) return scene::Route::C8;
    return program.page->nativePhase == 2 ? scene::Route::C9Phase2 : scene::Route::C9;
}
void arrived(Runtime &r,uint64_t token,scene::Route route,P root){
 if(mode!=Mode::entering||token!=visit)return;
 if(!root||route!=chapterRoute()||!chrome::open(r,visit,route,root,chromeView)){
  cancelRouteCut();
  PMDiagnosticsWrite(root?"Chapter OS: native chapter controls unavailable":"Chapter OS: loaded scene host unavailable");
  if(!leave(r,false)){
   clearScene(r);visit=0;
   mode=selector && r.alive(selector) ? Mode::list : Mode::idle;
   abortSelectorEntry(r);
  }
  return;
 }
 uint64_t epoch=generation;
 actions=[[PMNativeOSActions alloc] initWithProgram:program current:^BOOL{
     return visit==token && generation==epoch && mode==Mode::map;
 }];
 mountMap=^BOOL{
     if (visit!=token || generation!=epoch) return NO;
     if (mapID) map::close(*game,mapID);
     NSString *reason=nil;
     mapID=map::open(*game,chromeView.parent,*actions.page,actions.nodes,chromeView.font,^(uint64_t m,int i){activate(m,i);},&reason);
     if (!mapID) { PMDiagnosticsWrite(reason.UTF8String?:"Native chapter map unavailable"); return NO; }
     map::setTapObserver(*game,mapID,^(uint64_t m,int i){mapTapAccepted(m,i);});
     const auto &intro=actions.page->enterScene;
     if(intro.declared && !map::displayPage(*game,mapID,(enterSceneClock.finished || program.entrySceneSeen)?intro.toScreen:intro.initialScreen))return NO;
     if(cutTicket){
         if(!chrome::present(*game,visit,chrome::Face::Map,false,0,!gated) ||
            !map::prepare(*game,mapID,cutTicket))return NO;
     } else if(!presentMap(*game))return NO;
     return YES;
 };
 auto startMap = ^{
 if(visit!=token || generation!=epoch)return;
 Runtime &r=*game;
 if (!mountMap()) { cancelRouteCut();leave(r,false); return; }
 auto revealed = ^{
 if(visit!=token || generation!=epoch)return;
 if(!presentMap(*game)){leave(*game,false);return;}
 // The stock transition may leave a captured frame on the persistent RawImage.
 // Release it only after this visit owns a rendered map and its input controls.
 try{
  P mask=r.get<P>(r.mainGame(),"sceneSwitchMask");
  if(r.alive(mask) && r.call(mask,"get_texture")){
   float transparent[4]={};
   r.call(mask,"set_texture",{"UnityEngine.Texture"},{nullptr});
   r.call(mask,"set_color",{"UnityEngine.Color"},{transparent});
  }
 }catch(const std::exception &e){PMDiagnosticsWrite(e.what());}
 if(navigation.expectsPreviewReturn(chapter.UTF8String?:"")){
  [program acknowledgePreviewOutcome];navigation.previewReturnShown(chapter.UTF8String?:"");
 }
 PMDiagnosticsWrite("Chapter OS: map ready");
 applyCheckpoint=^BOOL(NSDictionary *record){
     if (visit!=token || generation!=epoch || mode!=Mode::map || ![record[@"chapter"] isEqual:chapter] ||
         ![record[@"scriptHash"] isEqual:program.scriptHash]) return NO;
     id page=record[@"page"];
     if (page) {
         NSUInteger index=[page isKindOfClass:NSNumber.class] ? [page unsignedIntegerValue] : [program.screens indexOfObject:page];
         return index<program.screens.count && map::displayPage(*game,mapID,(int)index) && presentMap(*game);
     }
     NSString *sid=record[@"songID"];
     NSDictionary *card=sid ? program.visibleBySong[sid] : nil;
     if (!card) return NO;
     NSMutableDictionary *e=[@{@"songID":sid} mutableCopy];
     if (record[@"difficulty"]) e[@"difficulty"]=record[@"difficulty"];
     return playSelection(*game,card,e);
 };
 audioRevealed=true; // Cover released; checkpoint may redirect before the first audible page.
 NSDictionary *record=PMChapterOSTakeCheckpoint(chapter);
 if (record) {
     BOOL applied=applyCheckpoint(record);
     PMOSClearCheckpoint(record[@"token"]);
     if (!applied) PMDiagnosticsWrite("Native chapter checkpoint destination changed or unavailable");
     if (mode!=Mode::map) return;
 }
 syncMapAudio(*game);
 for(int i=0;i<program.page->unlockAnimationCount;++i)
     if(program.page->unlockAnimations[i].when==PMOSUnlockEnter)scheduleUnlock(i);
 previousUnlockTick=CACurrentMediaTime();
 clockSource=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_main_queue());
 dispatch_source_set_timer(clockSource,DISPATCH_TIME_NOW,NSEC_PER_SEC/30,NSEC_PER_MSEC*3);
 dispatch_source_set_event_handler(clockSource,^{if(visit!=token)return;tickEntryScene(*game);tickUnlocks(*game);if(mode==Mode::map)map::tick(*game,mapID);if(mode==Mode::detail&&detailID&&!panel::tick(*game,detailID))closePanel(*game);syncMapAudio(*game);});dispatch_resume(clockSource);
 };
 if(cutTicket){mapRevealed=[revealed copy];pollPreparedMap(game,token,epoch,cutTicket);}
 else {
     // Recovery after an accepted load outlives its cancelled cover.
     mode=Mode::map;busy=true;
     if(program.page->entryMovieKey[0] && !program.page->entryMovieSeen &&
        [actions playEntryMovie:^(BOOL completed){revealed();}])return;
     revealed();
 }
 };
 startMap();
}
// Both manual entry and the deferred automatic entry respect SongSelector.Update's gates.
bool selectorReady(Runtime &r,P owner){
 P loading=r.klass("Loading");
 return r.staticValue<bool>(loading,"loadOver","System.Boolean") &&
        !r.staticValue<bool>(loading,"lockTouch","System.Boolean") &&
        !r.get<bool>(owner,"exit") && !r.get<bool>(owner,"isMoving");
}
void beginManualCut(Runtime &r,Mode cut);
void enter(Runtime &r){
 if(mode==Mode::listPending){beginManualCut(r,Mode::listCut);return;}
 if((mode!=Mode::list && mode!=Mode::listCut)||!selector)return;
 if(revision!=PMContentStore.shared.revision){PMDiagnosticsWrite("Chapter OS: chapter library changed before entry");return;}
 PMDiagnosticsWrite([NSString stringWithFormat:@"Chapter OS: entering %@ with chapter %d phase %d layout",chapter,(int)program.nativeChapter,program.page->nativePhase].UTF8String);
 NSMutableOrderedSet *targets=[NSMutableOrderedSet orderedSet];
 if (program.nodes.count) {
     // A Lua callback may return a song that has no static map node.
     for (NSString *sid in program.order) {
         NSDictionary *card = program.visibleBySong[sid];
         if (card) [targets addObjectsFromArray:options(card)];
     }
     for (NSUInteger i=0; i<program.challengeRows.count; ++i)
         if (program.page->challenges[i].state!=PMOSChallengeLocked)
             [targets addObjectsFromArray:options(program.challengeRows[i])];
 } else {
     for (NSDictionary *card in program.cards) if (![card[@"lockedChallenge"] boolValue])
         [targets addObjectsFromArray:options(card[@"challengeDetail"]?:card)];
 }
 // Secret courses capture every leg before the selector is unloaded, including the hidden fourth leg.
 for (NSDictionary *card in program.challengeRows)
     if (card[@"secretCourse"]) [targets addObjectsFromArray:card[@"secretCourse"]];
 for(NSDictionary *descriptor in program.challengeRows){
     if(descriptor[@"playAs"] && ![descriptor[@"lockedChallenge"] boolValue])[targets addObject:descriptor[@"playAs"]];
 }
 if(program.entryFollowup && !program.entryFollowup[@"launchError"])[targets addObjectsFromArray:options(program.entryFollowup)];
 NSArray *entries=targets.array;
 if(!rows::prepare(r,selector,chapter,entries)){
   PMDiagnosticsWrite("Chapter OS: selector changed before songs could be captured");return;
 }
 mode=Mode::entering;visit=scene::enter(r,chapterRoute(),arrived);
 if(!visit){mode=Mode::list;rows::release();PMDiagnosticsWrite("Native chapter scene unavailable; check packaged scene resources");}
}
#include "PMNativeOSManualTransition.inc"

bool armGameplay(NSDictionary *card,const rows::Start &song){
 if(PMDoorActive() || PMUnlockMediaBusy())return false;
 if([card[@"replaySongs"] count])return PMDoorArmReplay(song.group,song.slot,song.chartID);
 if(!card[@"challengeID"]){PMDoorCancelPending();pmstory::cancelLaunch();return true;}
 if(!PMDoorArm(chapter,card[@"challengeID"],song.group,song.slot,song.chartID,[card[@"hp"] doubleValue],card[@"delta"]))return false;
 if(([card[@"ignoreSongEffects"] boolValue] && !PMDoorIgnoreSongEffectsForPendingRun()) ||
    (card[@"countAttempts"] && !PMDoorSetPendingCountAttempt(YES)) ||
    (card[@"timedHP"] && !PMDoorSetPendingTimedProfile(song.group,song.slot,song.chartID,card[@"timedHP"])) ||
    !PMDoorSetPendingPreview([card[@"preview"] boolValue]) || !PMDoorSetPendingNoPause([card[@"noPause"] boolValue]) || !PMStorySequenceArm(chapter,card[@"nextSongs"])){
  PMDoorCancelPending();return false;
 }
 PMStoryCueArm(card[@"cues"]);pmstory::captureLaunch();return true;
}

bool playSelection(Runtime &r,NSDictionary *card,NSDictionary *choice){
 if(!card || !choice || !program.visibleBySong[choice[@"songID"]] || busy || (mode!=Mode::map && mode!=Mode::detail) ||
    revision!=PMContentStore.shared.revision || !scene::activeRoot(r) || PMUnlockMediaBusy())return false;
 NSString *displayError=detailError(choice,card);if(displayError.length){PMOSShowLoadError(displayError);return false;}
 NSDictionary *launchStyle=songPresentation(choice,card)[@"transition"];
 NSString *coveredMovie=card[@"coveredMovie"];
 const bool black=coveredMovie.length || [card[@"sceneTrack"] boolValue] || [card[@"countAttempts"] boolValue] || [launchStyle[@"style"] isEqual:@"black"];
 if(card[@"playAs"])choice=card[@"playAs"];
 if(!program.visibleBySong[choice[@"songID"]])return false;
 // Interruption is gameplay metadata: validate the playable chart, not the detail choice.
 const bool ignoreSongEffects=[card[@"ignoreSongEffects"] boolValue];
 NSString *interruptionError=ignoreSongEffects ? nil : program.visibleBySong[choice[@"songID"]][@"interruptionError"];
 if(interruptionError.length){PMOSShowLoadError(interruptionError);return false;}
 if(card[@"secretCourse"]){
  NSInteger tier=[card[@"lifeTier"] integerValue];busy=true;
  bool started=false;
  cutChecked([&]{started=PMChapterStartSecretCourseWithPauseLock(chapter,card[@"challengeID"],card[@"secretCourse"],tier<0?lifeTier:tier,[card[@"noPause"] boolValue]);});
  if(!started)busy=false;else {audioStarting=true;syncMapAudio(r);}
  return started;
 }
 NSString *sid=choice[@"songID"], *diff=choice[@"difficulty"], *launchChapter=[chapter copy];
 const bool challengeAccess=[choice[@"challengeAccess"] boolValue];
 auto song=rows::resolveStart(r,sid,diff,challengeAccess);
 if(!song.info){PMDiagnosticsWrite("Chapter OS: selected chart is unavailable at Start");return false;}
 const uint64_t token=visit,epoch=generation;
 const Mode source=mode;const uint64_t owner=mapID;Runtime *rt=&r;
 busy=true;
 audioStarting=true;syncMapAudio(r);
 // Accepted Start owns the cue once, before intro; missing audio is nonfatal.
 (void)scene::playStartSound(r);
 BOOL (^sameFace)(void)=^BOOL{return visit==token && generation==epoch && mode==source;};
 auto valid=^BOOL{return sameFace() && revision==PMContentStore.shared.revision && scene::activeRoot(*rt);};
 __block bool started=false,armed=false,settled=false;
 __block uint64_t extraTicket=0;
 PMNativeOSProgram *launchProgram=program;
 auto resume=^(BOOL completed){
  if(!sameFace())return;
  auto finished=^(bool routed){
   if(settled)return;
   settled=true;
   if(!routed && extraTicket)pmextrasong::cancel(*rt,extraTicket);
   if(routed && extraTicket)[launchProgram markEntrySceneSeen:^(BOOL saved){
    if(!saved)PMDiagnosticsWrite("Chapter OS: could not save follow-up scene completion");
   }];
   if(routed && armed && [card[@"countAttempts"] boolValue] && ![card[@"preview"] boolValue] && !PMDoorCommitStartedAttempt())
    PMDiagnosticsWrite("Chapter OS: released counted challenge has no playing attempt");
   if(routed && [card[@"preview"] boolValue])navigation.expectPreviewReturn(launchChapter.UTF8String?:"");
   if(!routed && armed){PMDoorCancelPending();pmstory::cancelLaunch();PMCancelSongInterruptionLaunch();armed=false;}
   if(!routed && sameFace()){
    busy=false;audioStarting=false;
    if([card[@"sceneTrack"] boolValue])recoverEntryFollowup(*rt,token,epoch,owner);
    else syncMapAudio(*rt);
   }
  };
  cutChecked(^{
   if(!completed || !valid())return;
   auto arm=^bool(Runtime &gameRuntime,P info){
    if(!valid())return false;
    auto exact=rows::resolveStart(gameRuntime,sid,diff,challengeAccess);
    if(!exact.info || exact.info!=info)return false;
    if([card[@"sceneTrack"] boolValue]){
     extraTicket=pmextrasong::arm(gameRuntime,exact,[PMContentStore.shared asset:launchChapter],
        [card[@"bannerPath"] lastPathComponent],[card[@"preview"] boolValue],
        [card[@"bannerAt"] doubleValue],[card[@"bannerDuration"] doubleValue]);
     return extraTicket!=0;
    }
    armed=armGameplay(card,exact);
    if(armed && !PMArmSongInterruption(ignoreSongEffects ? nil : program.visibleBySong[exact.chartID][@"interruption"],exact.chartID,exact.slot)){
     PMDoorCancelPending();pmstory::cancelLaunch();PMCancelSongInterruptionLaunch();armed=false;
    }
    return armed;
   };
   if(black){P sourceController=cutSource(*rt,Mode::mapCut);
    started=pmnativeblackplay::begin(*rt,rt->get<P>(sourceController,"cutOut"),song.info,
       coveredMovie.length || ![launchStyle[@"load"] isEqual:@"before"],
       coveredMovie.length || [card[@"sceneTrack"] boolValue] || [card[@"countAttempts"] boolValue] || [launchStyle[@"waitReady"] boolValue],arm,finished,coveredMovie,[card[@"coveredMovieSkippable"] boolValue]);
   }else started=scene::play(*rt,token,song.info,arm,finished);
  });
  if(!started)finished(false);
 };
 if(black){resume(YES);return started;}
 // A preview may use the native start animation, but must never consume the
 // real song's one-time unlock intro/seen record before gameplay guards bind.
 if([card[@"preview"] boolValue]){resume(YES);return started;}
 bool intro=false;
 if(!cutChecked([&]{intro=pmunlock::chapterStartIntro(r,song.chartID,valid,resume);})){busy=false;audioStarting=false;syncMapAudio(r);return false;}
 if(intro)return true;
 resume(YES);
 return started;
}
bool wantsOSHome(PMNativeOSProgram *p,NSString *key){
 return navigation.wantsOS(key.UTF8String?:"",p.listFirst,p.listSwitchHidden,PMChapterOSHasRoutedCheckpoint(key),
     pmchapterface::read(NSUserDefaults.standardUserDefaults,key));
}
#include "PMNativeOSChapterEntry.inc"
#include "PMNativeOSChapterExit.inc"
void selectorPreloaded(uint64_t ticket,PMNativeOSProgram *p,NSError *err){
 if(ticket!=bridge.ticket || !bridge.loading)return;
 bridge.loading=false;
 if(bridge.revision!=PMContentStore.shared.revision)p=nil;
 if(err)PMDiagnosticsWrite(err.localizedDescription.UTF8String);
 if(!p || !wantsOSHome(p,bridge.chapter))releaseEntryCover(*bridge.runtime);
 PMNativeOSLoadCompletion waiter=bridge.waiter;
 bridge.waiter=nil;
 if(waiter)waiter(p,err);
 else bridge.program=p;
}
}
void chapterMenu(Runtime &r,P owner){if(menuMediaPlan && !cutTicket)stopMenuMedia();cutChecked([&]{bindMenu(r,owner);});
 if(chapterExit.gate.phase==ExitPhase::Waiting){
     if(menu.owner && menu.handle==chapterExit.gate.handle)awaitExitMenu(&r,chapterExit.serial);
     else endChapterExit(r,false,"Chapter exit: menu unavailable or automatically routed");
 }
}
void chapterExitSingle(Runtime &r,int handle){observeChapterExitSingle(r,handle);}
bool chapterPlay(Runtime &r,P button,void (^stock)(void)){
 if(exitBlocksMenuInput(r))return true;
 bool consumed=false;cutChecked([&]{consumed=prepareMenuPress(r,button,stock);});return consumed;
}
bool chapterPointer(Runtime &r,P button,P event,void (^stock)(void)){
 if(exitBlocksMenuInput(r))return true;
 if(!menu.owner || !event)return false;
 bool consumed=false;cutChecked([&]{
     if(r.enumValue(r.call(event,"get_button"),"UnityEngine.EventSystems.PointerEventData.InputButton")==0)
         consumed=prepareMenuPress(r,button,stock);
 });return consumed;
}
void chapterSingle(Runtime &r,int handle){
 // Consume only the very next Single notification(s), not the next matching
 // SongSelector. An intervening game/result/other menu invalidates provenance.
 if(menu.owner)closeMenu(r);
 if(trip.next==MenuHop::None){if(menuMediaPlan && !cutTicket)stopMenuMedia();return;}
 if(!cutChecked([&]{
     if(trip.next==MenuHop::Loading && stockScene(r,handle,5,@"Assets/Phigros2/Loading/Loading.unity"))trip.next=MenuHop::Selector;
     else if(trip.next==MenuHop::Selector && scene::isSongSelector(r,handle)){trip.next=MenuHop::Arrived;trip.destination=handle;}
     else trip={};
 }))trip={};
 if(trip.next==MenuHop::None && menuMediaPlan && !cutTicket)stopMenuMedia();
}
void chapterReady(Runtime &r,P owner,bool automaticallyRouted){
 if(automaticallyRouted || !owner)return;
 // ChapterSelector may itself be a hidden story/checkpoint waypoint. Only its
 // completed Start with no accepted auto-route ends the chapter visit.
 cutChecked([&]{
     int handle=sceneHandle(r,r.call(r.call(owner,"get_gameObject"),"get_scene"));
     int active=sceneHandle(r,r.stat(r.type("UnityEngine.SceneManagement","SceneManager"),"GetActiveScene"));
     if(!handle || handle!=active)return;
     P type=r.type("UnityEngine.SceneManagement","Scene");
     int index=r.unbox<int>(r.stat(type,"GetBuildIndexInternal",{"System.Int32"},{&handle}));
     if(index!=6)return;
     pmcontent::setGameplayPresentations(nil);
     NSString *path=r.string(r.stat(type,"GetPathInternal",{"System.Int32"},{&handle}));
     navigation.chapterReady(index,path.UTF8String?:"",true,automaticallyRouted);
     if(!strcmp(path.UTF8String?:"","Assets/Phigros2/ChapterSelector/ChapterSelector.unity"))PMDoorDiscardPreviewOutcome();
 });
}
void selectorLoaded(Runtime &r,int handle,NSString *key){
 transition::rememberReveal(r);
 if(!handle || bridge.handle==handle || handle==handoffScene || transitioning() || mode==Mode::map || mode==Mode::detail)return;
 if(!navigation.expectsPreviewReturn(key.UTF8String?:""))PMDoorDiscardPreviewOutcome();
 resetEntryBridge(r);
 bridge.runtime=&r;
 bridge.handle=handle;
 bridge.chapter=[key copy];
 bridge.revision=PMContentStore.shared.revision;
 bridge.loading=true;
 const auto ticket=bridge.ticket;
 // The home policy can read saved Lua progress. Cover the candidate selector
 // until the worker determines its home, even if Start has not supplied rows.
 PMNativeOSProgram *menuPlan=takeMenuPlan(r,handle,key,bridge.menuAuthored);
 if(!menuPlan || wantsOSHome(menuPlan,key))cutChecked([&]{coverSelector(r,handle);});
 if(menuPlan)selectorPreloaded(ticket,menuPlan,nil);
 else [PMNativeOSProgram loadChapter:key completion:^(PMNativeOSProgram *p,NSError *err){
     selectorPreloaded(ticket,p,err);
 }];
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,8*NSEC_PER_SEC),dispatch_get_main_queue(),^{
     if(bridge.ticket==ticket && bridge.cover && mode!=Mode::entering && !cutTicket){
         PMDiagnosticsWrite("Chapter OS: selector readiness timed out");
         releaseEntryCover(*bridge.runtime); // Stop obscuring input while stock readiness is pending.
     }
 });
}
void ordinaryChapter(NSString *key){navigation.chapter(key.UTF8String?:"");}
void abortSelectorEntry(Runtime &r){
 if(mode==Mode::entering || cutTicket)return;
 if(bridge.menuAuthored){bridge.menuAuthored=false;stopMenuMedia();}
 if(!bridge.cover)return;
 requestedEntry=0;
 releaseEntryCover(r);
}
void ready(Runtime &r,P owner,NSString *key){
 if(transitioning() || mode==Mode::map || mode==Mode::detail)return;
 const bool retryOS=mode==Mode::list && !program && selector==owner && [chapter isEqual:key];
 // Scene staging is optional. A failed preflight or Unity scene lookup must
 // still allow the live selector to load the declaration and bind its switch.
 int ownerScene=0;
 if(handoffScene || bridge.handle)
     cutChecked([&]{ownerScene=sceneHandle(r,r.call(r.call(owner,"get_gameObject"),"get_scene"));});
 const bool returning=handoffScene && handoffScene==ownerScene && [chapter isEqual:key] &&
                      revision==PMContentStore.shared.revision;
 discardHandoff();
 const bool matches=bridge.handle && bridge.handle==ownerScene && [bridge.chapter isEqual:key] &&
                    bridge.revision==PMContentStore.shared.revision;
 if(bridge.handle && !matches)resetEntryBridge(r);
 if(returning)releaseEntryCover(r);
 if(!navigation.expectsPreviewReturn(key.UTF8String?:""))PMDoorDiscardPreviewOutcome();
 pmcontent::setGameplayPresentations(nil);
 selector=owner;game=&r;chapter=[key copy];
 navigation.chapter(key.UTF8String?:"");
 const auto epoch=++generation,ticket=bridge.ticket;
 const auto libraryRevision=PMContentStore.shared.revision;
 mode=Mode::loading;
 auto current=^bool{return epoch==generation && ticket==bridge.ticket && selector==owner && mode==Mode::loading;};
 PMNativeOSLoadCompletion loaded=^(PMNativeOSProgram *p,NSError *err){
  if(!current())return;
  if(libraryRevision!=PMContentStore.shared.revision){
   mode=Mode::idle;program=nil;requestedEntry=0;releaseEntryCover(*game);return;
  }
  if(!p){
   // Keep a retryable OS switch on this confirmed script-bearing chapter.
   // Never enter a scene with a null declaration or reuse an old chapter plan.
   mode=Mode::list;program=nil;requestedEntry=0;gated=false;busy=false;
   releaseEntryCover(*game);
   if(toggle::bind(*game,owner,key.UTF8String))toggle::show(*game,toggle::Face::List,true);
   NSString *reason=err.localizedDescription ?: @"章节脚本加载失败";
   PMDiagnosticsWrite(reason.UTF8String);
   PMOSShowLoadError([reason stringByAppendingString:@"\n修正文件后可点击 OS 按钮重新加载。"]);
   return;
  }
  pmcontent::setGameplayPresentations(p.bySong);
  program=p;revision=libraryRevision;lifeTier=p.selectedLifeTier;gated=p.listSwitchHidden;mode=Mode::list;
  if(toggle::bind(*game,owner,key.UTF8String))toggle::show(*game,gated?toggle::Face::Hidden:toggle::Face::List,!gated);
  if(retryOS)mode=Mode::listPending; // Explicit retry of the OS switch, not an automatic chapter entrance.
  if(retryOS || (!returning && wantsOSHome(p,key)))requestedEntry=epoch;
 };
 // Join the preflight if it is still running. A missing result gets one
 // live load, while a successful declaration is consumed exactly once.
 PMNativeOSLoadCompletion usePreload=^(PMNativeOSProgram *p,NSError *){
  if(!current())return;
  if(p || libraryRevision!=PMContentStore.shared.revision)loaded(p,nil);
  else [PMNativeOSProgram loadChapter:key completion:loaded];
 };
 if(bridge.loading){bridge.waiter=usePreload;return;}
 PMNativeOSProgram *staged=bridge.program;
 bridge.program=nil;
 usePreload(staged,nil);
}
void normalStart(Runtime &r,P owner){
 // Also sampled each settled frame. Sampling again on both accepted gate paths
 // covers a tap in the first visible Update, before selectorLoadingEnd detaches.
 // Story nextSongs bypass ready(); their hidden selector never owns Mode::list.
 if(&r!=game || selector!=owner || mode!=Mode::list || (requestedEntry && requestedEntry==generation))return;
 if(bridge.cover || cutTicket)return;
 cutChecked([&]{navigation.presentedList(chapter.UTF8String?:"",true,true,selectorReady(r,owner));});
}
void selectorFrame(Runtime &r,P owner){
 normalStart(r,owner);
 if(!requestedEntry || requestedEntry!=generation || (mode!=Mode::list && mode!=Mode::listPending) || selector!=owner)return;
 // 4.0.4 SongSelector.Update uses these same two Loading flags before input.
 // Leave the stock transition in charge until it finishes unlocking the selector.
 if(!cutChecked([&]{
     if(!selectorReady(r,owner))return;
     requestedEntry=0;
     if(mode==Mode::listPending)enter(r);
     else beginChapterCut(r);
 }) || !requestedEntry)abortSelectorEntry(r);
}
bool ownsMenuSelector(Runtime &r,P owner){
 if(!menuMediaPlan || !authoredPlaying || !resumeAuthoredLoad || bridge.runtime!=&r ||
    bridge.revision!=PMContentStore.shared.revision || ![menuMediaPlan.chapter isEqual:bridge.chapter])return false;
 bool same=false;cutChecked([&]{same=bridge.handle && bridge.handle==activeCutScene(r) &&
     bridge.handle==sceneHandle(r,r.call(r.call(owner,"get_gameObject"),"get_scene"));});return same;
}
bool stageSelector(Runtime&r,P owner,void (^nativeUpdate)(void)){
 const bool returningList=listStaging && cutTicket && &r==game;
 const bool candidate=(bridge.cover || ownsMenuSelector(r,owner)) && bridge.runtime==&r && !cutTicket;
 if(!returningList && !candidate)return false;
 if(candidate && PMUnlockMediaBusy() && !ownsMenuSelector(r,owner))return false; // Existing unlock modal keeps its original priority.
 if(returningList && mode==Mode::returning)return true; // Wait for the exact AsyncOperation/scene handoff.
 if(!cutChecked([&]{
     int handle=sceneHandle(r,r.call(r.call(owner,"get_gameObject"),"get_scene"));
     if(!scene::isSongSelector(r,handle) || handle!=activeCutScene(r))throw std::runtime_error("Chapter OS: unexpected return selector");
     if(returningList && revision!=PMContentStore.shared.revision)throw std::runtime_error("Chapter OS: library changed during return");
     if(candidate && pmunlock::selectorModalUpdate(r,owner)){abortSelectorEntry(r);return;}
     if(!pmunlock::selectorAccess(r,owner)){
         if(cutTicket)cancelRouteCut();else abortSelectorEntry(r);
         return;
     }
     pmcontent::restoreSelectorRowVisibility(r,owner);
     pmcontent::prepareSelectorItems(r,owner);
     pmcontent::selectorLoadingBegin(r,owner);
     // Verified 4.0.4: disableSongSelector skips Update's input branch, NOT its
     // SetPosition tail. That tail publishes Loading.loadOver after cover readiness.
     // Suppressing the entire original Update would deadlock this handoff.
     {
         struct Restore {Runtime&r;P owner;bool previous;~Restore(){cutChecked([&]{if(r.alive(owner))r.put(owner,"disableSongSelector",previous);});}};
         Restore restore{r,owner,r.get<bool>(owner,"disableSongSelector")};
         r.put(owner,"disableSongSelector",true);
         if(nativeUpdate)nativeUpdate();
     }
     pmcontent::difficultyTransitionLabel(r,owner);
     pmscene::selectorFrame(r,owner);
     pmcontent::selectorFrame(r,owner);
     pmcontent::selectorLoadingFrame(r,owner);
     pmcontent::selectorDifficultyUI(r,owner);
     if(returningList){
         // A failed Lua reload must not hold an otherwise ready ordinary list.
         if(!targetPrepared && (mode==Mode::list || mode==Mode::idle) && selector==owner && selectorReady(r,owner) && pmcontent::selectorVisualReady(r,owner)){
             if(++stableListFrames>=2)targetReady(r);
         }else if(!targetPrepared)stableListFrames=0;
     }else selectorFrame(r,owner);
 })){
     if(cutTicket)cancelRouteCut();else abortSelectorEntry(r);
 }
 return true; // This Update already ran, even if the cover completed/cancelled.

}
void detach(Runtime &r){
 if(&r!=game)return;
 selector=nullptr;
 if(mode==Mode::listCut)mode=Mode::idle; // No async scene request yet.
 toggle::release(r);
 // Selector teardown is expected during a Single load. Keep the scene's
 // generation and any scene-scoped return until the corresponding unload.
 if(transitioning() || mode==Mode::map || mode==Mode::detail)return;
 ++generation;
 program=nil;
 mode=Mode::idle;
}
bool transitionCoverActive(){return cutTicket!=0 || bridge.cover!=0;}
bool transitioning(){return mode==Mode::listCut || mode==Mode::mapCut || mode==Mode::entering || mode==Mode::returning;}
void sceneUnloaded(Runtime &r,int handle,bool owned){
 if(handle && handle==bridge.handle)resetEntryBridge(r);
 if(&r!=game)return;
 if(!owned){
     if(handle && handle==handoffScene)discardHandoff();
     return;
 }
 // leave() already closed this graph. Keep its token until returned() can
 // compare and consume it, including when a different Single load wins.
 if(!visit || mode==Mode::returning)return;
 cancelRouteCut();
 // Consume the visit before cleanup can trigger any more Unity callbacks.
 const uint64_t closingVisit=visit;
 visit=0;
 ++generation;
 mode=Mode::idle;
 selector=nullptr;chapter=nil;
 discardHandoff();
 clearScene(r,closingVisit); // Stop scheduled audio while the program still owns it.
 program=nil;
 toggle::release(r);
}
namespace {
bool claims(Runtime &r,P button){
 if(cutTicket && &r==game)return true;
 if(bridge.cover && bridge.runtime==&r)return true;
 if(&r!=game || mode==Mode::idle || mode==Mode::loading)return false;
 return mode!=Mode::list || toggle::owns(r,button);
}
void dispatchOwned(Runtime &r,P b){
 if(chapterExit.gate.phase!=ExitPhase::Idle || bridge.cover || cutTicket)return;
 if(mode==Mode::list){
  if(toggle::press(r,b)==toggle::Press::OpenOS){
   if(!program){P owner=selector;NSString *key=[chapter copy];ready(r,owner,key);return;}
   PMDiagnosticsWrite("Chapter OS: list switch pressed");mode=Mode::listPending;requestedEntry=generation;
  }
  return;
 }
 if(mode==Mode::listPending || transitioning())return;
 if(busy){
  // Loading the two cover textures and the C9 capture can span frames. Back
  // cancels a pending native entrance; duplicate Start and slot taps stay consumed.
  if((mode==Mode::detail || mode==Mode::map) && chrome::press(r,b).intent==chrome::Intent::Back &&
     scene::cancelPreparingPlay(r,visit)){
   if(mode==Mode::map && beginChapterExit(r))return;
   if(mode==Mode::detail)closePanel(r);else if(mode==Mode::map)leave(r,true);
  }
  return;
 }
 if(mode==Mode::map && map::press(r,b))return;
 auto action=chrome::press(r,b);switch(action.intent){
 case chrome::Intent::Back:if(mode==Mode::detail)closePanel(r);else if(mode==Mode::map && !beginChapterExit(r))leave(r,true);break;
 case chrome::Intent::List:if(mode==Mode::map && !gated)beginManualCut(r,Mode::mapCut);break;
 case chrome::Intent::Start:if(detail&&selected)playSelection(r,detail,selected);break;
 case chrome::Intent::Slot:for(NSDictionary *e in choices){rows::Row row;if(rowFor(e,row)&&row.slot==action.slot){
  NSString *displayError=detailError(e,detail);if(displayError.length){PMOSShowLoadError(displayError);break;}
  if(panel::update(r,detailID,row.row,row.slot,row.cover,songPresentation(e,detail),detailLocks(detail,choices))){selected=e;chrome::present(r,visit,chrome::Face::Detail,true,allowedSlots(choices));}
  else closePanel(r);
  break;
 }}break;
 default:break;
 }
}
template<class F> void guardInput(F work){
 @try {
     try { work(); }
     catch(const std::exception &e){PMDiagnosticsWrite(e.what());}
 } @catch(NSException *e){PMDiagnosticsWrite(e.reason.UTF8String);}
}
bool dispatch(Runtime &r,P button,P event,bool pointer){
 if(!claims(r,button))return false;
 // Claim before invoking managed code. Even if the action leaves the scene,
 // the outer hook must consume this event and skip the nested Button.Press.
 guardInput([&]{
     if(!pointer || (event && r.enumValue(r.call(event,"get_button"),
         "UnityEngine.EventSystems.PointerEventData.InputButton")==0))
         dispatchOwned(r,button);
 });
 return true;
}
}
bool press(Runtime &r,P button){return menuBlocksInput(r) || dispatch(r,button,nullptr,false);}
bool pointerClick(Runtime &r,P button,P event){return menuBlocksInput(r) || dispatch(r,button,event,true);}
}

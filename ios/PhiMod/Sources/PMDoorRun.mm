#import "PMDoorRun.h"
#import "PMStorySequence.hpp"
#ifdef PMDOOR_RUN_HOST_TEST
extern NSString *PMDoorRunTestRoot(void);
#else
#import "PMContentStore.h"
#import "PMSettings.h"
#include "PMOptions.hpp"
#endif
#import "PMDiagnostics.h"
#import "PMOSAuthorProgress.h"
#include "../Core/PMChapterVM.h"
#include <climits>
#include <mutex>
#include <atomic>
#include <cstdint>
#include "../Core/PMChapterLife.inc"

namespace {
NSString *progressRoot() {
#ifdef PMDOOR_RUN_HOST_TEST
 return PMDoorRunTestRoot();
#else
 return PMContentStore.shared.root;
#endif
}
// Game and selector calls are on Unity's main thread. Disk writes use a serial worker.
NSDictionary *pending, *playing, *replay, *previewOutcome;
std::mutex previewMutex;
uint64_t previewToken=0;
void publishPreviewOutcome(NSDictionary *run,BOOL clear){
 std::lock_guard<std::mutex> lock(previewMutex);
 if(++previewToken==0)++previewToken;
 previewOutcome=@{@"chapter":[run[@"chapter"] copy],@"door":[run[@"door"] copy],@"clear":@(clear),@"token":@(previewToken)};
}
dispatch_queue_t writes(){
 static dispatch_queue_t queue; static dispatch_once_t once;
 dispatch_once(&once, ^{queue=dispatch_queue_create("PhiMod.DoorProgress", DISPATCH_QUEUE_SERIAL);});return queue;
}
int incrementCounter(NSNumber *previous) {
 int value = previous.intValue;
 return value >= INT_MAX ? INT_MAX : MAX(value, 0) + 1;
}
std::atomic<uint64_t> doorSubmissions{0};
void enqueueProgress(NSString *chapter, NSDictionary *(^update)(NSDictionary *)) {
 ++doorSubmissions;
 dispatch_async(writes(), ^{ @autoreleasepool {
  PMOSAuthorProgress *store = [[PMOSAuthorProgress alloc] initWithRoot:progressRoot() chapter:chapter];
  if (![store updateValues:update]) PMDiagnosticsWrite("Chapter OS door progress could not be saved");
 }});
}
}
namespace pmstorysequence {
Handoff<NSDictionary *> handoff;
BOOL attachToPending(NSString *chapter, NSArray<NSDictionary *> *songs, BOOL countedStart) {
 if (!pending || ![pending[@"chapter"] isEqual:chapter] || ([pending[@"preview"] boolValue] && songs.count)) return NO;
 NSMutableDictionary *run = [pending mutableCopy];
 run[@"nextSongs"] = songs;
 if (countedStart) run[@"countedStart"] = @YES; // Inherit the first leg's start, never re-arm it.
 pending = [run copy];
 return YES;
}
}
BOOL PMDoorArm(NSString *chapter,NSString *door,NSString *group,int slot,NSString *chart,double hp,NSArray<NSNumber*> *delta){
 if(!chapter.length||!door.length||!group.length||!chart.length||slot<0||slot>3||delta.count!=4||!(hp>=1&&hp<=10000)||playing)return NO;
 for(NSNumber *number in delta){double value=number.doubleValue;if(!(value>=-10000&&value<=10000))return NO;}
 PMDoorDiscardPreviewOutcome();
 pmstorysequence::handoff.take();
 replay=nil;
 pending=@{@"chapter":chapter,@"door":door,@"group":group,@"slot":@(slot),@"chart":chart,@"hp":@(hp),@"delta":[delta copy]};return YES;
}
BOOL PMDoorBeginExactTrack(NSString *group,int slot,NSString *chart,double *hp,double delta[4]){
 PMDoorDiscardPreviewOutcome();
 pmstorysequence::handoff.take(); // A replay or unrelated level cannot claim an older clear.
 NSDictionary *candidate=pending;pending=nil;playing=nil;
 if(!hp||!delta||![candidate[@"group"] isEqual:group]||slot!=[candidate[@"slot"] intValue]||![candidate[@"chart"] isEqual:chart])return NO;
 playing=candidate;*hp=[candidate[@"hp"] doubleValue];for(int i=0;i<4;++i)delta[i]=[candidate[@"delta"][i] doubleValue];return YES;
}
BOOL PMDoorBeginTrack(NSString *group,int slot,double *hp,double delta[4]){return PMDoorBeginExactTrack(group,slot,group,hp,delta);}
BOOL PMDoorSetPendingCountAttempt(BOOL value) {
 if (!NSThread.isMainThread || !pending) return NO;
 // The starts suffix uses one more byte than the historical clear key.
 if (value && [pending[@"door"] length] > PMOSProgressKeyMax - (sizeof("door..starts") - 1)) return NO;
 NSMutableDictionary *run = [pending mutableCopy];
 run[@"countAttempt"] = @(value);
 pending = [run copy];
 return YES;
}
BOOL PMDoorCommitStartedAttempt(void) {
 if (!NSThread.isMainThread || ![playing[@"countAttempt"] boolValue] || [playing[@"preview"] boolValue]) return NO;
 NSMutableDictionary *run = [playing mutableCopy];
 [run removeObjectForKey:@"countAttempt"];
 run[@"countedStart"] = @YES;
 playing = [run copy];
 NSString *key = [NSString stringWithFormat:@"door.%@.starts", playing[@"door"]];
 enqueueProgress([playing[@"chapter"] copy], ^NSDictionary *(NSDictionary *current) {
  return @{key: @(incrementCounter(current[key]))};
 });
 return YES;
}
BOOL PMDoorIgnoreSongEffectsForPendingRun(void){
 if(!pending)return NO;
 NSMutableDictionary *run=[pending mutableCopy];run[@"ignoreSongEffects"]=@YES;pending=[run copy];return YES;
}
BOOL PMDoorPendingIgnoresSongEffects(NSString *chart){return [pending[@"ignoreSongEffects"] boolValue] && [pending[@"chart"] isEqual:chart];}
BOOL PMDoorSetPendingNoPause(BOOL value){
 if(!pending)return NO;
#ifndef PMDOOR_RUN_HOST_TEST
 // Level.Awake excludes assisted attempts. Reject this launch before NormalStart
 // so it cannot silently start a regular, pausable song instead of the challenge.
 if(value && !PMReadOptions(PMSettings.shared.snapshot).allowsDoorChallenge()){
  PMDiagnosticsWrite("Chapter challenge requires manual play at normal speed outside practice mode");
  return NO;
 }
#endif
 NSMutableDictionary *run=[pending mutableCopy];run[@"noPause"]=@(value);pending=[run copy];return YES;
}
BOOL PMDoorPlayingNoPause(){return [playing[@"noPause"] boolValue] || playing[@"timedHP"]!=nil;}
static bool boundedNumber(id number,double low,double high){
 if(![number isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)number)==CFBooleanGetTypeID())return false;
 double n=[number doubleValue];return n>=low && n<=high;
}
BOOL PMDoorSetPendingTimedProfile(NSString *group,int slot,NSString *chart,NSDictionary *profile){
 if(!NSThread.isMainThread || !pending || ![pending[@"group"] isEqual:group] || slot!=[pending[@"slot"] intValue] ||
    ![pending[@"chart"] isEqual:chart] || pending[@"terminal"] || ![profile isKindOfClass:NSDictionary.class])return NO;
 NSArray *delta=profile[@"delta"];
 if(![profile[@"windows"] isEqual:@"course"] || !boundedNumber(profile[@"at"],0,100000) ||
    !boundedNumber(profile[@"hp"],1,10000) || ![delta isKindOfClass:NSArray.class] || delta.count!=4)return NO;
 for(id n in delta)if(!boundedNumber(n,-10000,10000))return NO;
 if(!PMDoorSetPendingNoPause(YES))return NO;
 NSMutableDictionary *run=[pending mutableCopy];
 run[@"timedHP"]=@{@"at":profile[@"at"],@"hp":profile[@"hp"],@"delta":[delta copy],@"windows":@"course"};
 pending=[run copy];return YES;
}
NSDictionary *PMDoorPlayingTimedProfile(){return playing[@"timedHP"];}
void PMDoorTimedProfileApplied(){
 if(!playing[@"timedHP"])return;
 NSMutableDictionary *run=[playing mutableCopy];run[@"timedApplied"]=@YES;playing=[run copy];
}

BOOL PMDoorSetPendingPreview(BOOL value){
 if(!pending || (value && [pending[@"nextSongs"] count]))return NO;
 NSMutableDictionary *run=[pending mutableCopy];run[@"preview"]=@(value);pending=[run copy];return YES;
}
BOOL PMDoorPlayingPreview(){return [playing[@"preview"] boolValue];}
BOOL PMDoorSetPendingTerminal(NSString *chart,int slot){
 if(!pending || pending[@"timedHP"] || ![pending[@"chart"] isEqual:chart] || [pending[@"slot"] intValue]!=slot)return NO;
 NSMutableDictionary *run=[pending mutableCopy];run[@"terminal"]=@YES;pending=[run copy];return YES;
}
BOOL PMDoorArmReplay(NSString *group,int slot,NSString *chart){
 if(pending||playing||replay||!group.length||!chart.length||slot<0||slot>3)return NO;
 PMDoorDiscardPreviewOutcome();
 pmstorysequence::handoff.take();replay=@{@"group":[group copy],@"slot":@(slot),@"chart":[chart copy]};return YES;
}
BOOL PMDoorReplayPending(){return replay!=nil;}
BOOL PMDoorConsumeReplay(NSString *group,int slot,NSString *chart){
 NSDictionary *request=replay;replay=nil;
 return [request[@"group"] isEqual:group]&&slot==[request[@"slot"] intValue]&&[request[@"chart"] isEqual:chart];
}
BOOL PMDoorActive(){return playing!=nil;}
void PMDoorAbandon(){
 // Finish already consumed playing and published a return event. Late/no-op
 // OnDestroy cleanup must not erase it before Program preload + revealed ack.
 // A genuinely abandoned active/pending attempt still issues no outcome.
 if(playing || pending || replay)PMDoorDiscardPreviewOutcome();
 replay=nil;pending=nil;playing=nil;pmstorysequence::handoff.take();
}
void PMDoorCancelPending(){pending=nil;replay=nil;}
static void enqueueOutcome(NSString *chapter, NSString *door, int tier, BOOL clear, BOOL countedStart);
static void finishRun(BOOL clear,BOOL terminal){
 NSDictionary *run=playing;playing=nil;if(!run)return;
 // Last-line persistence defense: even a failed/missing Progress.Start binding
 // cannot fall back to ordinary audio-end success for an opted-in terminal run.
 if(clear && run[@"timedHP"] && ![run[@"timedApplied"] boolValue]){pmstorysequence::handoff.take();return;}
 if(clear && [run[@"terminal"] boolValue] && !terminal){pmstorysequence::handoff.take();return;}
 if([run[@"preview"] boolValue]){
  publishPreviewOutcome(run,clear);
  pmstorysequence::handoff.take();return;
 }
 // Only the final clear unlocks the door. A failure on any leg is recorded once.
 if(clear && [run[@"nextSongs"] count]){pmstorysequence::handoff.issue(run);return;}
 enqueueOutcome(run[@"chapter"],run[@"door"],-1,clear,[run[@"countedStart"] boolValue]);
}
void PMDoorFinish(BOOL clear){finishRun(clear,NO);}
BOOL PMDoorFinishTerminal(){
 if(!playing || ![playing[@"terminal"] boolValue] || [playing[@"nextSongs"] count])return NO;
 finishRun(YES,YES); // A quitting terminal cannot advance a sequence.
 PMDoorProgressBarrier(); // D321 saves at terminal presentation, not normal result/next launch.
 return YES;
}
NSDictionary *PMDoorPreviewOutcomeSnapshot(NSString *chapter){
 std::lock_guard<std::mutex> lock(previewMutex);
 return [previewOutcome[@"chapter"] isEqual:chapter]?previewOutcome:nil;
}
BOOL PMDoorAckPreviewOutcome(NSNumber *token){
 std::lock_guard<std::mutex> lock(previewMutex);
 if(!token || ![previewOutcome[@"token"] isEqual:token])return NO;
 previewOutcome=nil;return YES;
}
void PMDoorDiscardPreviewOutcome(){
 std::lock_guard<std::mutex> lock(previewMutex);previewOutcome=nil;
}
void PMDoorRecordCourseOutcome(NSString *chapter,NSString *door,int launchedTier,BOOL clear){
 if(launchedTier<0||launchedTier>PMChapterLifeMax)return;
 enqueueOutcome(chapter,door,launchedTier,clear,NO);
}
static void enqueueOutcome(NSString *chapter,NSString *door,int tier,BOOL clear, BOOL countedStart){
 NSString *key=[NSString stringWithFormat:@"door.%@.%@",door,clear?@"clear":@"fail"];
 enqueueProgress(chapter, ^NSDictionary *(NSDictionary *current){
   int value=[current[key] intValue];
   int next=clear?1:incrementCounter(current[key]);
   NSMutableDictionary *updates=[@{key:@(next)} mutableCopy];
   if(clear && countedStart){
    NSString *wins=[NSString stringWithFormat:@"door.%@.wins",door];
    updates[wins]=@(incrementCounter(current[wins]));
   }
   // A first-clear event is separate from permanent clear state. Old saves with
   // clear=1 do not retroactively queue a new return scene after a script update.
   if(clear && value<=0)updates[[NSString stringWithFormat:@"door.%@.new",door]]=@1;
   if(tier>=0){
    PMChapterLifeState life=PMChapterLifeRead([current[@PMChapterLifeCeilingKey] intValue],
                                             [current[@PMChapterLifeChoiceKey] intValue]);
    if(PMChapterLifeApplyOutcome(&life,tier,clear))
     [updates addEntriesFromDictionary:@{@PMChapterLifeCeilingKey:@(life.ceiling), @PMChapterLifeChoiceKey:@(life.selected+1)}];
   }
   return updates;
 });
}
uint64_t PMDoorSubmissionRevision(){return doorSubmissions.load();}
void PMDoorProgressBarrier(){dispatch_sync(writes(),^{});}

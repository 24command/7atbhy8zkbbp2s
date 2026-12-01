#import "../PhiMod/Sources/PMDoorRun.h"
#import "../PhiMod/Sources/PMDiagnostics.h"
#include <cassert>
#include <cstdio>

NSString *PMDoorRunTestRoot(){assert(false && "preview attempted persistence");return nil;}
void PMDiagnosticsWrite(const char *message){std::fprintf(stderr,"%s\n",message);}
static void arm(){assert(PMDoorArm(@"chapter",@"gate",@"group",3,@"actual AT",5,@[@0,@0,@(-1),@(-2)]));}
static BOOL attach(NSDictionary *profile){return PMDoorSetPendingTimedProfile(@"group",3,@"actual AT",profile);}
static void begin(){
 double hp=0,d[4]={};assert(PMDoorBeginExactTrack(@"group",3,@"actual AT",&hp,d));
 assert(hp==5 && d[1]==0 && d[2]==-1 && d[3]==-2);
}
int main(){@autoreleasepool {
 NSMutableArray *d=[@[@0,@(-1),@(-5),@(-10)] mutableCopy];
 NSDictionary *p=@{@"at":@159,@"hp":@300,@"delta":d,@"windows":@"course"};
 assert(!PMDoorIgnoreSongEffectsForPendingRun());
 arm();assert(PMDoorIgnoreSongEffectsForPendingRun());
 assert(PMDoorPendingIgnoresSongEffects(@"actual AT") && !PMDoorPendingIgnoresSongEffects(@"another chart"));
 PMDoorCancelPending();assert(!PMDoorPendingIgnoresSongEffects(@"actual AT"));
 assert(!attach(p));arm();assert(!PMDoorPendingIgnoresSongEffects(@"actual AT"));
 assert(!PMDoorSetPendingTimedProfile(@"group",2,@"actual AT",p));
 assert(!PMDoorSetPendingTimedProfile(@"group",3,@"shown IN",p));
 assert(!PMDoorSetPendingTimedProfile(@"other",3,@"actual AT",p));
 for(NSString *key in p){NSMutableDictionary *bad=[p mutableCopy];[bad removeObjectForKey:key];assert(!attach(bad));}
 NSMutableDictionary *bad=[p mutableCopy];bad[@"hp"]=@YES;assert(!attach(bad));
 assert(attach(p));d[1]=@(-33);assert(PMDoorSetPendingPreview(YES));begin();
 assert(PMDoorPlayingNoPause() && PMDoorPlayingPreview());assert([PMDoorPlayingTimedProfile()[@"delta"][1] intValue]==-1);
 assert(!attach(p));PMDoorFinish(YES);assert(!PMDoorPreviewOutcomeSnapshot(@"chapter"));
 for(NSNumber *clear in @[@YES,@NO]){
  arm();assert(attach(p));assert(PMDoorSetPendingPreview(YES));begin();
  if(clear.boolValue)PMDoorTimedProfileApplied();PMDoorFinish(clear.boolValue);
  NSDictionary *outcome=PMDoorPreviewOutcomeSnapshot(@"chapter");assert(outcome && [outcome[@"clear"] isEqual:clear]);
  assert(PMDoorAckPreviewOutcome(outcome[@"token"]));assert(!PMDoorPlayingTimedProfile());
 }
 arm();assert(attach(p));PMDoorCancelPending();arm();begin();assert(!PMDoorPlayingTimedProfile() && !PMDoorPlayingNoPause());PMDoorAbandon();
 PMDoorProgressBarrier();puts("Timed door profile transport and preview lifecycle passed");
}}

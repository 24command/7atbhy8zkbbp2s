static NSProgress *entryWork,*menuLoadToken;
static NSProgress *beginMenuLoad(){menuLoadToken=[NSProgress discreteProgressWithTotalUnitCount:1];return menuLoadToken;}
static void cancelMenuLoad(){[menuLoadToken cancel];menuLoadToken=nil;}
// One menu visit owns one candidate and one associated presentation.
static NSString *warmKey;
static PMNativeOSProgram *warmProgram,*mediaProgram;
static bool programPending;
static PMNativeOSLoadCompletion programWaiter;
static uint64_t warmProgress,warmDoor;
static NSDictionary *warmPreview;
static NSUInteger warmRevision;

static PMNativeOSEntryTimeline *warmTimeline;
static PMNativeOSEntryTimelineCompletion warmWaiter;
static dispatch_source_t cardClock;
static dispatch_source_t waitDeadline;
static void cancelMenuDeadline(){if(waitDeadline){dispatch_source_cancel(waitDeadline);waitDeadline=nil;}}
static void armMenuDeadline(unsigned seconds,void (^work)(void)){
    cancelMenuDeadline();
    waitDeadline=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_main_queue());
    dispatch_source_set_timer(waitDeadline,dispatch_time(DISPATCH_TIME_NOW,int64_t(seconds)*NSEC_PER_SEC),DISPATCH_TIME_FOREVER,0);
    dispatch_source_set_event_handler(waitDeadline,^{cancelMenuDeadline();work();});dispatch_resume(waitDeadline);
}
static UIView *waitShield;
static __weak UIView *disabledGameView;
static void hideMenuWait(){
    [waitShield removeFromSuperview];waitShield=nil;
    disabledGameView.userInteractionEnabled=YES;disabledGameView=nil;
}
static bool showMenuWait(){
    NSCAssert(NSThread.isMainThread,@"chapter input belongs to the menu thread");
    UIView *gameView=PMGameplayUnityView();UIWindow *window=gameView.window;
    if(!window || !window.isKeyWindow || window==gameView || window.hidden || window.rootViewController.presentedViewController)return false;
    UIView *shield=[[UIView alloc] initWithFrame:window.bounds];
    shield.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    shield.backgroundColor=[UIColor colorWithWhite:0 alpha:.18];shield.accessibilityViewIsModal=YES;
    UIActivityIndicatorView *spinner=[[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    spinner.color=UIColor.whiteColor;spinner.accessibilityLabel=@"正在准备章节";
    spinner.center=CGPointMake(CGRectGetMidX(shield.bounds),CGRectGetMidY(shield.bounds));
    spinner.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin|UIViewAutoresizingFlexibleRightMargin|UIViewAutoresizingFlexibleTopMargin|UIViewAutoresizingFlexibleBottomMargin;
    [shield addSubview:spinner];[spinner startAnimating];[window addSubview:shield];waitShield=shield;
    // The shield is a sibling, not a child of the view being disabled. Only
    // restore the exact live view if this request actually changed its state.
    if(gameView.userInteractionEnabled){disabledGameView=gameView;gameView.userInteractionEnabled=NO;}
    return true;
}
static void discardEntryWork(){
    [entryWork cancel];entryWork=nil;warmTimeline=nil;warmKey=nil;warmWaiter=nil;
    warmProgram=nil;mediaProgram=nil;programPending=false;programWaiter=nil;warmPreview=nil;
}
static void endMenuVisit(){
    if(cardClock){dispatch_source_cancel(cardClock);cardClock=nil;}discardEntryWork();
}
static void prepareEntryPictures(PMNativeOSProgram *p,NSProgress *token,PMNativeOSEntryTimelineCompletion done){
    if(p.entrySequencePath){
        const auto &cut=p.page->entryTransition;
        [PMNativeOSEntryTimeline prepareMenuSequence:p.entrySequencePath duration:cut.duration
            marker:cut.load==PMOSEntryLoadEnd?cut.duration:cut.at token:token completion:done];
    }else [PMNativeOSEntryTimeline prepareWithProgram:p token:token completion:done];
}
static void warmCard(NSString *key,NSUInteger revision){
    if(!key && !warmKey)return;
    uint64_t progress=key?PMOSChapterProgressRevision(key):0,door=PMDoorSubmissionRevision();
    NSDictionary *preview=key?PMDoorPreviewOutcomeSnapshot(key):nil;
    if([key isEqual:warmKey] && revision==warmRevision && progress==warmProgress && door==warmDoor &&
       preview==warmPreview && (!warmProgram || warmProgram.menuSnapshotCurrent))return;
    discardEntryWork();if(!key)return;
    warmKey=[key copy];warmRevision=revision;warmProgress=progress;warmDoor=door;warmPreview=preview;
    NSProgress *token=entryWork=[NSProgress discreteProgressWithTotalUnitCount:1];programPending=true;
    [PMNativeOSProgram prewarmMenuChapter:key token:token completion:^(PMNativeOSProgram *p,NSError *error){
        if(token!=entryWork || token.cancelled)return;
        programPending=false;
        if(revision==PMContentStore.shared.revision && [p.chapter isEqual:key] && p.menuSnapshotCurrent){
            warmProgram=p;
            if(!p.transitionError && p.page->entryTransition.declared && p.page->entryTransition.kind==PMOSEntryTransitionTimeline){
                mediaProgram=p;
                prepareEntryPictures(p,token,^(PMNativeOSEntryTimeline *timeline,NSError *failure){
                    if(token!=entryWork || token.cancelled)return;
                    auto deliver=warmWaiter;warmWaiter=nil;
                    if(!timeline)mediaProgram=nil;
                    if(deliver)deliver(timeline,failure);else warmTimeline=timeline;
                });
            }
        }
        auto waiting=programWaiter;programWaiter=nil;
        if(waiting){auto ready=warmProgram;warmProgram=nil;waiting(ready,error);}
    }];
}
// A hit invokes the caller on THIS stack. No main-queue bounce, worker, Lua,
// library snapshot, audio preparation or frame scan on the accepted Play path.
static void acquireMenuProgram(NSString *key,NSUInteger revision,PMNativeOSLoadCompletion finish){
    auto deliver=^(PMNativeOSProgram *p,NSError *){
        if(p && [p.chapter isEqual:key] && revision==PMContentStore.shared.revision && p.menuSnapshotCurrent){finish(p,nil);return;}
        discardEntryWork();
        if(revision!=PMContentStore.shared.revision){finish(nil,nil);return;}
        if(!cutChecked([&]{[PMNativeOSProgram loadChapter:key token:beginMenuLoad() completion:finish];}))finish(nil,nil);
    };
    if([key isEqual:warmKey] && revision==warmRevision){
        if(programPending){programWaiter=[deliver copy];return;}
        auto p=warmProgram;warmProgram=nil;deliver(p,nil);return;
    }
    deliver(nil,nil);
}
static void prepareMenuTimeline(PMNativeOSProgram *p,NSUInteger revision,PMNativeOSEntryTimelineCompletion finish){
    if(p==mediaProgram && warmRevision==revision){
        if(warmTimeline){auto ready=warmTimeline;warmTimeline=nil;finish(ready,nil);}else warmWaiter=[finish copy];
        return;
    }
    discardEntryWork();entryWork=[NSProgress discreteProgressWithTotalUnitCount:1];
    prepareEntryPictures(p,entryWork,finish);
}

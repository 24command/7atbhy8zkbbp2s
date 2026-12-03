// Independent of chapter-card entry media: never borrows its ticket, resume
// callback or selector handoff. All state and presenter callbacks are main-only.
using ExitPhase = pmchapterexit::Phase;
struct ChapterExit {
    pmchapterexit::Gate gate;
    uint64_t serial=0, source=0;
    NSProgress *decode=nil;
    bool ownsMedia=false;
    void (^resume)(BOOL)=nil;
} chapterExit;
static bool exitSource(Runtime &r){
    return &r==game && mode==Mode::map && visit && visit==chapterExit.source && scene::activeRoot(r);
}
static void endChapterExit(Runtime &r,bool fallback,const char *message){
    auto sourceVisit=chapterExit.source;
    bool source=exitSource(r), cancel=chapterExit.ownsMedia;
    [chapterExit.decode cancel];
    auto serial=chapterExit.serial;
    chapterExit={};chapterExit.serial=serial+1; // Invalidate before synchronous completion.
    if(cancel)PMCancelUnlockMedia();
    if(message)PMDiagnosticsWrite(message);
    if(mode==Mode::map && visit==sourceVisit)busy=false;
    if(source && fallback)leave(r,true);
}
static void observeChapterExitSingle(Runtime &r,int handle){
    if(chapterExit.gate.phase==ExitPhase::Idle)return;
    bool expected=false;
    cutChecked([&]{expected=chapterExit.gate.single(
        stockScene(r,handle,5,@"Assets/Phigros2/Loading/Loading.unity"),
        stockScene(r,handle,6,@"Assets/Phigros2/ChapterSelector/ChapterSelector.unity"),handle);});
    if(!expected)endChapterExit(r,false,"Chapter exit: interrupted by another Single; not routing again");
}
static bool exitBlocksMenuInput(Runtime &r){
    return chapterExit.gate.handle && menu.runtime==&r && menu.handle==chapterExit.gate.handle;
}
static void awaitExitMenu(Runtime *rt,uint64_t id){
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,16*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if(id!=chapterExit.serial || !chapterExit.resume)return;
        auto &gate=chapterExit.gate;
        if(!cutChecked([&]{
            if(gate.phase!=ExitPhase::Waiting)return;
            bool visible=false;int frame=-1;
            if(UIApplication.sharedApplication.applicationState==UIApplicationStateActive &&
               menu.runtime==rt && menu.owner && menu.handle==gate.handle && activeCutScene(*rt)==gate.handle){
                P owner=rt->gchandle_get_target(menu.owner);
                if(rt->alive(owner) && !rt->get<bool>(owner,"leave") &&
                   !rt->staticValue<bool>(rt->klass("Loading"),"lockTouch","System.Boolean")){
                    P cards=rt->get<P>(owner,"_chapterInfos");int i=rt->get<int>(owner,"_nowChapterIndex");
                    P card=cards && i>=0 && uintptr_t(i)<rt->array_length(cards)?rt->arrayAt(cards,i):nullptr;
                    visible=rt->alive(card) && rt->unbox<bool>(rt->call(rt->call(card,"get_gameObject"),"get_activeInHierarchy"));
                    if(visible)frame=rt->unbox<int>(rt->stat(rt->type("UnityEngine","Time"),"get_frameCount"));
                }
            }
            if(gate.rendered(visible,frame)){
                auto resume=chapterExit.resume;chapterExit.resume=nil;
                PMDiagnosticsWrite("Chapter exit: visible chapter menu rendered; continuing PMA");resume(YES);
            }
        })){endChapterExit(*rt,false,"Chapter exit: menu readiness failed; releasing overlay");return;}
        if(id==chapterExit.serial && chapterExit.resume)awaitExitMenu(rt,id);
    });
}
static void prepareExitOnForeground(Runtime *rt,uint64_t id,PMNativeOSEntryTimeline *timeline,bool prepared,int ticks){
    if(id!=chapterExit.serial || chapterExit.gate.phase!=ExitPhase::Preparing)return;
    if(!exitSource(*rt)){endChapterExit(*rt,false,nullptr);return;}
    bool active=UIApplication.sharedApplication.applicationState==UIApplicationStateActive;
    if(active && ((!prepared && ticks<=0) || (prepared && !timeline) || revision!=PMContentStore.shared.revision)){
        endChapterExit(*rt,true,"Chapter exit: preparation unavailable; using stock Back");return;
    }
    if(!active || !prepared){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            prepareExitOnForeground(rt,id,timeline,prepared,ticks-active);
        });return;
    }
    const auto &cfg=program.page->entryTransition;
    chapterExit.gate.phase=ExitPhase::Playing;
    const double marker=cfg.load==PMOSEntryLoadEnd?-1:cfg.at;
    chapterExit.ownsMedia=true;
    BOOL shown=PMPresentTransitionMedia(nil,timeline.view,cfg.duration,marker,^(double t){[timeline sample:t];},
        ^(void (^resume)(BOOL)){
            if(id!=chapterExit.serial){resume(NO);return;}
            if(!chapterExit.gate.claimLoad())return;
            if(!exitSource(*rt) || revision!=PMContentStore.shared.revision){endChapterExit(*rt,true,"Chapter exit: source changed at marker");return;}
            chapterExit.resume=[resume copy]; // Claim BEFORE submission; never retry an accepted Single.
            if(!leave(*rt,true)){endChapterExit(*rt,false,"Chapter exit: stock Back rejected; staying on map");return;}
            PMDiagnosticsWrite("Chapter exit: authored hold reached; submitted stock Back");
            // chapterMenu starts the visible-frame check after the retail Start.
        },^(BOOL ok){
            if(id!=chapterExit.serial)return;
            bool beforeLoad=chapterExit.gate.phase==ExitPhase::Playing;
            chapterExit.ownsMedia=false;
            endChapterExit(*rt,beforeLoad,ok?nullptr:"Chapter exit: playback stopped");
        });
    if(!shown && id==chapterExit.serial){chapterExit.ownsMedia=false;endChapterExit(*rt,true,"Chapter exit: presenter declined; using stock Back");}
}
static bool beginChapterExit(Runtime &r){
    if(chapterExit.gate.phase!=ExitPhase::Idle)return true;
    if(mode!=Mode::map || !visit || !program.page || !program.page->entryTransition.exitToChapter ||
       !program.entrySequencePath || program.transitionError || PMUnlockMediaBusy() || revision!=PMContentStore.shared.revision)return false;
    busy=true;chapterExit.source=visit;chapterExit.gate.phase=ExitPhase::Preparing;
    uint64_t id=++chapterExit.serial;Runtime *rt=&r;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        prepareExitOnForeground(rt,id,nil,false,79); // Foreground-only decode watchdog.
    });
    chapterExit.decode=[NSProgress discreteProgressWithTotalUnitCount:1];
    [PMNativeOSEntryTimeline prepareWithProgram:program token:chapterExit.decode completion:^(PMNativeOSEntryTimeline *timeline,NSError *error){
        prepareExitOnForeground(rt,id,timeline,true,0);
    }];
    return true;
}

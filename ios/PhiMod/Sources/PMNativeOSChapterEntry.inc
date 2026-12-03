// Only a real retail chapter play button may authorize replacing its stock listener.
// One menu, one outstanding tap, one expected Single-scene itinerary (main queue).
#include "PMNativeOSMenuWarm.inc"
enum class TapPhase { Idle, Loading, Media, Dispatching, Leaving };
struct ChapterMenu {
    Runtime *runtime=nullptr;
    uint32_t owner=0;
    int handle=0;
    uint32_t buttonRoot=0;
    NSString *key=nil;
    void (^stock)(void)=nil;
    TapPhase phase=TapPhase::Idle;
    uint64_t serial=0;
} menu;
enum class MenuHop { None, Loading, Selector, Arrived };
struct MenuTrip {
    MenuHop next=MenuHop::None;
    PMNativeOSProgram *plan=nil;
    NSUInteger revision=0;
    bool authored=false;
    int destination=0;
} trip;
static bool stockScene(Runtime &r,int handle,int index,NSString *path){
    P s=r.type("UnityEngine.SceneManagement","Scene");
    return handle && r.unbox<int>(r.stat(s,"GetBuildIndexInternal",{"System.Int32"},{&handle}))==index &&
           [r.string(r.stat(s,"GetPathInternal",{"System.Int32"},{&handle})) isEqual:path];
}
static void menuTrace(uint64_t serial,NSString *key,const char *event){
    PMDiagnosticsWrite([NSString stringWithFormat:@"Chapter Play #%llu %@: %s",(unsigned long long)serial,key,event].UTF8String);
}
static void clearMenuTap(){
    cancelMenuLoad();cancelMenuDeadline();hideMenuWait();
    ++menu.serial;menu.stock=nil;menu.key=nil;menu.phase=TapPhase::Idle;
    if(menu.buttonRoot)menu.runtime->gchandle_free(menu.buttonRoot);
    menu.buttonRoot=0;
}
static void closeMenu(Runtime &r){
    if(menu.stock && menu.phase!=TapPhase::Dispatching)menuTrace(menu.serial,menu.key,"pending tap expired: menu closed");
    endMenuVisit();clearMenuTap();
    if(menu.owner)r.gchandle_free(menu.owner);
    auto serial=menu.serial;menu={};menu.serial=serial;
}
static void watchCard(Runtime &r);
static void bindMenu(Runtime &r,P owner){
    closeMenu(r);trip={};
    if(!owner)return;
    int h=sceneHandle(r,r.call(r.call(owner,"get_gameObject"),"get_scene"));
    if(h!=activeCutScene(r)||!stockScene(r,h,6,@"Assets/Phigros2/ChapterSelector/ChapterSelector.unity"))return;
    menu.owner=r.gchandle_new(owner,false);menu.runtime=&r;menu.handle=h;
    if(menu.owner)watchCard(r);
}
static NSString *menuKey(Runtime &r,P button,bool ownMedia=false){
    if(!menu.owner || menu.runtime!=&r || menu.handle!=activeCutScene(r))return nil;
    P owner=r.gchandle_get_target(menu.owner);
    if(!r.alive(owner)||r.get<bool>(owner,"leave")||(PMUnlockMediaBusy()&&!ownMedia))return nil;
    P cards=r.get<P>(owner,"_chapterInfos");int i=r.get<int>(owner,"_nowChapterIndex");
    if(!cards||i<0||uintptr_t(i)>=r.array_length(cards))return nil;
    P card=r.arrayAt(cards,i);
    if(!r.alive(card)||r.get<P>(card,"play")!=button||!r.alive(button)||
       !r.unbox<bool>(r.call(button,"IsActive"))||!r.unbox<bool>(r.call(button,"IsInteractable")))return nil;
    NSString *key=r.string(r.get<P>(card,"chapterCode"));
    // Script/revision are preflight conditions, not stock listener identity.
    return [key hasPrefix:@"pm_"]?key:nil;
}
static void watchCard(Runtime &r){
    Runtime *rt=&r;
    cardClock=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_main_queue());
    dispatch_source_set_timer(cardClock,DISPATCH_TIME_NOW,300*NSEC_PER_MSEC,50*NSEC_PER_MSEC);
    dispatch_source_set_event_handler(cardClock,^{
        if(menu.phase!=TapPhase::Idle)return;
        if(UIApplication.sharedApplication.applicationState!=UIApplicationStateActive){discardEntryWork();return;}
        cutChecked([&]{
            P owner=rt->gchandle_get_target(menu.owner);
            if(!rt->alive(owner) || activeCutScene(*rt)!=menu.handle){endMenuVisit();return;}
            P cards=rt->get<P>(owner,"_chapterInfos");int i=rt->get<int>(owner,"_nowChapterIndex");
            P card=cards && i>=0 && uintptr_t(i)<rt->array_length(cards)?rt->arrayAt(cards,i):nullptr;
            NSString *key=rt->alive(card)?rt->string(rt->get<P>(card,"chapterCode")):nil;
            warmCard([key hasPrefix:@"pm_"]?key:nil,PMContentStore.shared.revision);
        });
    });dispatch_resume(cardClock);
}
static bool hasAuthoredCut(PMNativeOSProgram *p){
    return p && p.page && p.page->entryTransition.declared && !p.transitionError &&
           (p.page->entryTransition.kind==PMOSEntryTransitionTimeline || p.page->entryTransition.kind==PMOSEntryTransitionVideo);
}
// Reproduce ONLY the verified pm_* branch of 4.0.4 LoadSongSelector. Its
// StartNextScene("SongSelector") + cutOut + Loading are the part we replace.
static scene::Route menuDestination(PMNativeOSProgram *p){
    return p.nativeChapter==8?scene::Route::C8:p.page->nativePhase==2?scene::Route::C9Phase2:scene::Route::C9;
}
static bool stageFromMenu(Runtime &r,NSString *key,PMNativeOSProgram *plan){
    P info=r.klass("GameInformation"),owner=r.gchandle_get_target(menu.owner);
    P oldKey=r.staticValue<P>(info,"nowChapterCode","System.String"),oldNext=r.staticValue<P>(info,"nextScene","System.String");
    bool accepted=false;
    if(!cutChecked([&]{
        r.setStaticValue<P>(info,"nowChapterCode","System.String",r.managedString(key));
        r.setStaticValue<P>(info,"nextScene","System.String",r.string_new("SongSelector"));
        r.put(owner,"leave",true);
        accepted=scene::stageChapterSelector(r,menuDestination(plan));
    }) || !accepted){
        r.put(owner,"leave",false);
        r.setStaticValue<P>(info,"nextScene","System.String",oldNext);
        r.setStaticValue<P>(info,"nowChapterCode","System.String",oldKey);
        return false;
    }
    // Retail LoadSongSelector invokes the installed SEPlayer.Play(0) on accept.
    cutChecked([&]{int cue=0;P play=r.staticValue<P>(r.klass("SEPlayer"),"Play","SEPlayer.play");
        if(play)r.call(play,"Invoke",{"System.Int32"},{&cue});});
    return true;
}
// Keep the ChapterSelector itself on screen until the authored hold marker.
// No sampling/clone of the stock prefab takes place on this itinerary.
static void watchMenuStaging(uint64_t id,uint64_t serial,NSString *key,NSInteger foregroundTicks){
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if(id!=menuMediaID || cutTicket)return;
        NSInteger left=foregroundTicks-(UIApplication.sharedApplication.applicationState==UIApplicationStateActive);
        if(left>0){watchMenuStaging(id,serial,key,left);return;}
        trip={};stopMenuMedia();menuTrace(serial,key,"submitted selector did not become ready in time; stock not replayed");
    });
}
static void menuForeground(uint64_t id,void (^work)(void)){
    if(id!=menuMediaID || !menuMediaPlan)return;
    if(UIApplication.sharedApplication.applicationState==UIApplicationStateActive){work();return;}
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,100*NSEC_PER_MSEC),dispatch_get_main_queue(),^{menuForeground(id,work);});
}
// Pin the callback's managed receiver until it returns. No pooled event or
// borrowed C++ reference is needed by a delayed callback; serial owns the tap.
static P tapButton(uint64_t serial){
    return serial==menu.serial && menu.buttonRoot?menu.runtime->gchandle_get_target(menu.buttonRoot):nullptr;
}
static void replayMenuStock(uint64_t serial,PMNativeOSProgram *plan,NSUInteger revision){
    if(serial!=menu.serial)return;
    cancelMenuLoad();cancelMenuDeadline();hideMenuWait();discardEntryWork();
    P button=tapButton(serial);
    if(!button || !menu.stock)return;
    Runtime &r=*menu.runtime;
    bool current=false;
    cutChecked([&]{current=[menuKey(r,button) isEqual:menu.key];});
    if(!current){menuTrace(serial,menu.key,"stock skipped: original card no longer actionable");clearMenuTap();return;} // Dead, switched, leaving or blocked: never replay on a replacement.
    void (^invoke)(void)=menu.stock;menu.stock=nil;menu.phase=TapPhase::Dispatching;
    if(revision!=PMContentStore.shared.revision || !plan.menuSnapshotCurrent)plan=nil;
    trip={MenuHop::Loading,plan,revision,false,0};
    menuTrace(serial,menu.key,"dispatching original button listener");
    cutChecked([&]{invoke();}); // Even a throwing listener may already have run; do not retry it.
    if(menu.serial!=serial)return; // Listener can synchronously replace the menu.
    bool leaving=false;
    cutChecked([&]{P owner=r.gchandle_get_target(menu.owner);leaving=r.alive(owner)&&r.get<bool>(owner,"leave");});
    if(leaving){menu.phase=TapPhase::Leaving;return;}
    trip={};clearMenuTap(); // A listener that declined the action must not disable future taps.
}
static void startMenuMedia(Runtime *rt,uint64_t serial,NSString *key,PMNativeOSProgram *p,NSUInteger rev){
    const auto id=++menuMediaID;
    menuMediaPlan=p;menu.phase=TapPhase::Media;
    auto valid=^bool(bool owned){P button=tapButton(serial);return id==menuMediaID && button &&
        p.menuSnapshotCurrent && rev==PMContentStore.shared.revision && [menuKey(*rt,button,owned) isEqual:key] && wantsOSHome(p,key);};
    auto fallback=^(const char *reason){
        if(id!=menuMediaID)return;
        menuTrace(serial,key,reason);
        if(serial==menu.serial)trip={}; // A rejected stage cannot donate provenance to a later Single.
        stopMenuMedia(); // Invalidate media callbacks before considering stock dispatch.
        replayMenuStock(serial,p,rev);
    };
    auto present=^(PMNativeOSEntryTimeline *timeline){menuForeground(id,^{
        // Build all escaping ObjC blocks in a block/value context, not inside
        // a stack-bound [&] C++ closure passed to cutChecked.
        auto show=^{
            if(!valid(false)){fallback("media preflight expired before presentation");return;}
            const auto &cfg=p.page->entryTransition;
            const double marker=cfg.load==PMOSEntryLoadEnd?-1:cfg.at;
            void (^sample)(double)=nil;if(timeline)sample=^(double t){
                if(timeline.sequenceFailed && id==menuMediaID && menu.phase==TapPhase::Media){fallback("entry frame failed before submission");return;}
                [timeline sample:t];
            };
            // For an alpha PMA only the timeline UIView is installed. A video
            // path instead asks the presenter for an opaque AVPlayer backdrop.
            NSString *video=p.entrySequencePath ? nil : p.transitionPath;
            __block bool loadClaimed=false,staging=false,submitted=false;
            auto ended=^{
                if(id!=menuMediaID)return;
                authoredPlaying=false;
                if(!submitted){fallback("presentation ended before selector submission");return;}
                if(!cutTicket){stopMenuMedia();return;}
                if(targetPrepared && mapUnderMedia)continueEntrance(*rt,p.page->entryTransition.reveal!=PMOSEntryRevealNone);
                else cancelRouteCut();
            };
            authoredPlaying=true;
            BOOL shown=PMPresentTransitionMedia(video,timeline.view,cfg.duration,marker,sample,
                ^(void (^resume)(BOOL)){
                    if(id!=menuMediaID){resume(NO);return;}
                    if(loadClaimed)return;
                    loadClaimed=true;resumeAuthoredLoad=[resume copy];
                    staging=true;bool loaded=false,eligible=false;
                    cutChecked([&]{
                        if(!valid(true))return;
                        eligible=true;
                        menu.phase=TapPhase::Dispatching; // Claim before invoking Unity.
                        trip={MenuHop::Selector,p,rev,true,0};
                        loaded=stageFromMenu(*rt,key,p);
                    });
                    staging=false;submitted=loaded;if(!submitted){
                        fallback(eligible?"hold reached: selector NOT submitted (stage rejected or threw)":
                                          "hold reached: selector NOT submitted (source, revision or page no longer valid)");return;
                    }
                    menuTrace(serial,key,"hold reached: selector Single submitted");
                    if(serial==menu.serial){menu.stock=nil;menu.phase=TapPhase::Leaving;}
                    // If the requested Single never produces a usable selector,
                    // release just this media session, not a later menu visit.
                    watchMenuStaging(id,serial,key,48);
                },^(BOOL){
                    // Unity listeners can reenter during staging. Do not choose
                    // a fallback until the attempted submission has returned.
                    if(staging)dispatch_async(dispatch_get_main_queue(),ended);else ended();
                });
            if(shown && serial==menu.serial)hideMenuWait();
            if(!shown){authoredPlaying=false;fallback("media presenter declined");}
        };
        if(!cutChecked([&]{show();}))fallback("media presentation threw");
    });};
    if(p.page->entryTransition.kind==PMOSEntryTransitionTimeline){
        __block bool waiting=true;
        armMenuDeadline(20,^{
            if(id==menuMediaID && waiting){waiting=false;fallback("timeline preparation timed out");}
        });
        prepareMenuTimeline(p,rev,^(PMNativeOSEntryTimeline *timeline,NSError *error){
            if(id!=menuMediaID || !waiting)return;waiting=false;cancelMenuDeadline();
            if(!timeline){fallback(error.localizedDescription.UTF8String?:"timeline preparation failed");}else present(timeline);
        });
    }else present(nil);
}
static bool menuBlocksInput(Runtime &r){
    return menu.runtime==&r && (waitShield || (menu.phase==TapPhase::Media && menuMediaPlan));
}
static bool prepareMenuPress(Runtime &r,P button,void (^stock)(void)){
    if(!button || !menu.owner || !stock)return false;
    if(menuBlocksInput(r))return true; // Includes submit/reentrant Unity button paths, not just touches.
    bool same=button==tapButton(menu.serial);
    if(same && menu.phase==TapPhase::Dispatching)return true;
    if(menu.phase==TapPhase::Leaving){
        P owner=r.gchandle_get_target(menu.owner);
        if(menu.handle==activeCutScene(r) && r.alive(owner) && r.get<bool>(owner,"leave"))return same;
    }
    // Outside the owned wait/media interval, stock input routing is unchanged.
    NSString *key=menuKey(r,button);
    if(menu.phase==TapPhase::Dispatching)return false;
    if(menu.stock)menuTrace(menu.serial,menu.key,"pending tap superseded by new input");
    clearMenuTap();
    if(menuMediaPlan)stopMenuMedia();
    if(!key)return false;
    if(PMUnlockMediaBusy() || ![PMContentStore.shared hasChapterScript:key]){
        menuTrace(menu.serial,key,"passing original event: media busy or no chapter script");return false;
    }
    const auto tapRevision=PMContentStore.shared.revision;const auto serial=menu.serial;
    Runtime *rt=&r;
    menu.buttonRoot=r.gchandle_new(button,true); // The stock trampoline captured this address.
    if(!menu.buttonRoot){menuTrace(serial,key,"passing original event: cannot pin button");return false;}
    if(!showMenuWait()){clearMenuTap();return false;}
    menu.key=key;menu.stock=[stock copy];menu.phase=TapPhase::Loading;
    menuTrace(serial,key,"accepted: checking chapter program");
    auto finish=^(PMNativeOSProgram *p,NSError *error){
        if(serial!=menu.serial || menu.phase!=TapPhase::Loading)return;
        cancelMenuLoad();cancelMenuDeadline();
        const char *reason="";bool packaged=false;
        if(!cutChecked([&]{
            if(tapRevision!=PMContentStore.shared.revision){reason="preflight: content revision changed";return;}
            if(!p){reason=error.localizedDescription.UTF8String?:"preflight: no program";return;}
            if(![p.chapter isEqual:key]){reason="preflight: program chapter changed";return;}
            if(![menuKey(*rt,tapButton(serial)) isEqual:key]){reason="preflight: card no longer actionable";return;}
            if(!hasAuthoredCut(p)){reason=p.transitionError.UTF8String?:"stock selected: no authored entry";return;}
            if(!wantsOSHome(p,key)){reason="stock selected: list requested";return;}
            packaged=scene::canStageChapterSelector(*rt,menuDestination(p));
            if(!packaged)reason="preflight: selector staging unavailable";
        }))reason="preflight: bridge exception";
        if(packaged){
            menuTrace(serial,key,"authored entry selected: preparing presentation");
            if(cutChecked([&]{startMenuMedia(rt,serial,key,p,tapRevision);}))return;
            if(serial!=menu.serial)return;
            stopMenuMedia();reason="authored media preparation threw";
        }
        menuTrace(serial,key,reason);
        replayMenuStock(serial,p,tapRevision);
    };
    // Arm first so a synchronous loader exception cannot orphan this tap.
    armMenuDeadline(8,^{
        if(serial!=menu.serial || menu.phase!=TapPhase::Loading)return;
        menuTrace(serial,key,"preflight: chapter program timed out");replayMenuStock(serial,nil,tapRevision);
    });
    if(!cutChecked([&]{acquireMenuProgram(key,tapRevision,finish);}) && serial==menu.serial && menu.phase==TapPhase::Loading){
        menuTrace(serial,key,"preflight: loader threw");replayMenuStock(serial,nil,tapRevision);
    }
    return true;
}
static PMNativeOSProgram *takeMenuPlan(Runtime &r,int handle,NSString *key,bool &authored){
    authored=false;
    if(trip.next!=MenuHop::Arrived)return nil;
    auto arrival=trip;trip={};
    if(arrival.destination!=handle || arrival.revision!=PMContentStore.shared.revision || ![arrival.plan.chapter isEqual:key])return nil;
    authored=arrival.authored;return arrival.plan;
}

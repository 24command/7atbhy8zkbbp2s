// Only a real retail chapter play button may authorize replacing its stock listener.
// One menu, one outstanding tap, one expected Single-scene itinerary (main queue).
struct ChapterMenu {
    Runtime *runtime=nullptr;
    uint32_t owner=0;
    int handle=0;
    P pending=nullptr;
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
static void closeMenu(Runtime &r){
    if(menu.owner)r.gchandle_free(menu.owner);
    auto serial=menu.serial+1;menu={};menu.serial=serial;
}
static void bindMenu(Runtime &r,P owner){
    closeMenu(r);trip={};
    if(!owner)return;
    int h=sceneHandle(r,r.call(r.call(owner,"get_gameObject"),"get_scene"));
    if(h!=activeCutScene(r)||!stockScene(r,h,6,@"Assets/Phigros2/ChapterSelector/ChapterSelector.unity"))return;
    menu.owner=r.gchandle_new(owner,false);menu.runtime=&r;menu.handle=h;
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
    return [key hasPrefix:@"pm_"] && [PMContentStore.shared hasChapterScript:key]?key:nil;
}
static bool hasAuthoredCut(PMNativeOSProgram *p){
    return p && p.page->entryTransition.declared && !p.transitionError &&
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
static void watchMenuStaging(uint64_t id,NSInteger foregroundTicks){
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,250*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if(id!=menuMediaID || cutTicket)return;
        NSInteger left=foregroundTicks-(UIApplication.sharedApplication.applicationState==UIApplicationStateActive);
        if(left>0){watchMenuStaging(id,left);return;}
        trip={};stopMenuMedia();PMDiagnosticsWrite("Chapter OS: held selector preparation timed out");
    });
}
static void menuForeground(uint64_t id,void (^work)(void)){
    if(id!=menuMediaID || !menuMediaPlan)return;
    if(UIApplication.sharedApplication.applicationState==UIApplicationStateActive){work();return;}
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,100*NSEC_PER_MSEC),dispatch_get_main_queue(),^{menuForeground(id,work);});
}
static void startMenuMedia(Runtime *rt,P button,NSString *key,PMNativeOSProgram *p,NSUInteger rev,void (^stock)(void)){
    const auto id=++menuMediaID;const auto source=menu.handle;
    menuMediaPlan=p;menu.pending=button;
    auto valid=^bool(bool owned){return id==menuMediaID && menu.handle==source && menu.pending==button &&
        rev==PMContentStore.shared.revision && [menuKey(*rt,button,owned) isEqual:key] && wantsOSHome(p,key);};
    auto fallback=^{
        if(id!=menuMediaID)return;
        bool current=false;cutChecked([&]{current=menu.handle==source && rev==PMContentStore.shared.revision &&
            [menuKey(*rt,button,authoredPlaying) isEqual:key];});
        menu.pending=nullptr;stopMenuMedia();
        if(current){trip={MenuHop::Loading,p,rev,false,0};stock();}
    };
    auto present=^(PMNativeOSEntryTimeline *timeline){menuForeground(id,^{
        if(!cutChecked([&]{
            if(!valid(false)){fallback();return;}
            const auto &cfg=p.page->entryTransition;
            const double marker=cfg.load==PMOSEntryLoadEnd?-1:cfg.at;
            void (^sample)(double)=nil;if(timeline)sample=^(double t){[timeline sample:t];};
            // For an alpha PMA only the timeline UIView is installed. A video
            // path instead asks the presenter for an opaque AVPlayer backdrop.
            NSString *video=p.entrySequencePath ? nil : p.transitionPath;
            __block bool submitted=false;authoredPlaying=true;
            BOOL shown=PMPresentTransitionMedia(video,timeline.view,cfg.duration,marker,sample,
                ^(void (^resume)(BOOL)){
                    if(id!=menuMediaID){resume(NO);return;}
                    resumeAuthoredLoad=[resume copy];
                    bool loaded=false;
                    cutChecked([&]{
                        if(!valid(true))return;
                        trip={MenuHop::Selector,p,rev,true,0};
                        loaded=stageFromMenu(*rt,key,p);
                    });
                    submitted=loaded;if(!submitted){fallback();return;}
                    // If the requested Single never produces a usable selector,
                    // release just this media session, not a later menu visit.
                    watchMenuStaging(id,48);
                },^(BOOL completed){
                    if(id!=menuMediaID)return;
                    authoredPlaying=false;
                    if(!submitted){fallback();return;}
                    if(!cutTicket){stopMenuMedia();return;}
                    if(targetPrepared && mapUnderMedia)continueEntrance(*rt,p.page->entryTransition.reveal!=PMOSEntryRevealNone);
                    else cancelRouteCut();
                });
            if(!shown){authoredPlaying=false;fallback();}
        }))fallback();
    });};
    if(p.page->entryTransition.kind==PMOSEntryTransitionTimeline){
        __block bool waiting=true;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,20*NSEC_PER_SEC),dispatch_get_main_queue(),^{
            if(id==menuMediaID && waiting){waiting=false;fallback();}
        });
        [PMNativeOSEntryTimeline prepareWithProgram:p completion:^(PMNativeOSEntryTimeline *timeline,NSError *error){
            if(id!=menuMediaID || !waiting)return;waiting=false;
            if(!timeline){PMDiagnosticsWrite(error.localizedDescription.UTF8String);fallback();}else present(timeline);
        }];
    }else present(nil);
}
static bool prepareMenuPress(Runtime &r,P button,void (^stock)(void)){
    if(!menu.owner || !stock)return false;
    if(menu.pending==button || (trip.authored && resumeAuthoredLoad))return true;
    if(menuMediaPlan)stopMenuMedia();
    // A different button supersedes an asynchronous tap even if it is not a chapter.
    menu.pending=nullptr;const auto serial=++menu.serial;
    NSString *key=menuKey(r,button);if(!key)return false;
    const auto tapRevision=PMContentStore.shared.revision;
    Runtime *rt=&r;
    auto finish=^(PMNativeOSProgram *p,NSError *){
        if(serial!=menu.serial || menu.pending!=button)return;
        menu.pending=nullptr;++menu.serial;
        cutChecked([&]{
            if(tapRevision!=PMContentStore.shared.revision || ![menuKey(*rt,button) isEqual:key])return;
            bool direct=[p.chapter isEqual:key] && hasAuthoredCut(p) && wantsOSHome(p,key);
            bool packaged=false;
            if(direct)cutChecked([&]{packaged=scene::canStageChapterSelector(*rt,menuDestination(p));});
            if(packaged){startMenuMedia(rt,button,key,p,tapRevision,stock);return;}
            // Preserve the actual Button.Press, including all listeners, for an
            // ordinary list, old script, failed preflight or missing donor scene.
            trip={MenuHop::Loading,p,tapRevision,false,0};stock();
        });
    };
    menu.pending=button;
    [PMNativeOSProgram loadChapter:key completion:finish];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,8*NSEC_PER_SEC),dispatch_get_main_queue(),^{finish(nil,nil);});
    return true;
}
static PMNativeOSProgram *takeMenuPlan(Runtime &r,int handle,NSString *key,bool &authored){
    authored=false;
    if(trip.next!=MenuHop::Arrived)return nil;
    auto arrival=trip;trip={};
    if(arrival.destination!=handle || arrival.revision!=PMContentStore.shared.revision || ![arrival.plan.chapter isEqual:key])return nil;
    authored=arrival.authored;return arrival.plan;
}

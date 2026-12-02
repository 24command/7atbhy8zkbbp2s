// One transition owner spans the Single unload. Native clip sampling and authored
// movies/timelines share this destination-ready handshake; neither owns a second OS.
template<class F> bool cutChecked(F work) {
    @try {try{work();return true;}catch(const std::exception &e){PMDiagnosticsWrite(e.what());}}
    @catch(NSException *e){PMDiagnosticsWrite(e.reason.UTF8String);}return false;
}
int activeCutScene(Runtime &r){return sceneHandle(r,r.stat(r.type("UnityEngine.SceneManagement","SceneManager"),"GetActiveScene"));}
bool authoredPlaying=false,entryStoryPlaying=false,mapUnderMedia=false;
uint64_t menuMediaID=0;
PMNativeOSProgram *menuMediaPlan=nil;
void stopMenuMedia(){
    if(!menuMediaPlan)return;
    ++menuMediaID;menuMediaPlan=nil;
    auto resume=resumeAuthoredLoad;resumeAuthoredLoad=nil; // detach before synchronous completion
    if(authoredPlaying){authoredPlaying=false;PMCancelUnlockMedia();}
    if(resume)resume(NO);
}
void tickPreparedReveal(Runtime *runtime,transition::Ticket ticket,uint64_t mapVisit){
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,16*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if(ticket!=cutTicket || mapVisit!=mapID || !targetPrepared || cutToList)return;
        if(!map::tick(*runtime,mapVisit)){cancelRouteCut();return;}
        tickPreparedReveal(runtime,ticket,mapVisit);
    });
}
void showPreparedTarget(Runtime&r){
    if(cutToList)return;
    if(!mapID || !chrome::present(r,visit,chrome::Face::Map,false,0,!gated) ||
       !map::present(r,mapID,true,true,false))throw std::runtime_error("Chapter OS: prepared target disappeared");
    tickPreparedReveal(&r,cutTicket,mapID);
    // A captured stock entrance frame must not cover the now-ready OS behind CutIn.
    P mask=r.get<P>(r.mainGame(),"sceneSwitchMask");
    if(r.alive(mask) && (authoredPlaying || r.call(mask,"get_texture"))){
        float transparent[4]={};r.call(mask,"set_texture",{"UnityEngine.Texture"},{nullptr});
        r.call(mask,"set_color",{"UnityEngine.Color"},{transparent});
    }
}
// A persisted choice is issued only by a user's switch, never by a map refresh,
// automatic checkpoint, uncovered staging list, or a test/gameplay return.
static transition::Ticket preferenceTicket=0;
static NSString *preferenceChapter=nil;
void finishPreference(transition::Ticket ticket,bool ok,bool list){
    if(!ticket || ticket!=preferenceTicket)return;
    NSString *key=preferenceChapter;preferenceTicket=0;preferenceChapter=nil;
    auto face=list?pmnativeosnavigation::Face::List:pmnativeosnavigation::Face::OS;
    if(ok && [key isEqual:chapter] && navigation.showing(key.UTF8String?:"",face))
        pmchapterface::write(NSUserDefaults.standardUserDefaults,key,face);
}
void finishRouteCut(transition::Ticket ticket,bool ok){
    if(ticket!=cutTicket)return;
    auto resume=resumeAuthoredLoad;auto revealed=mapRevealed;
    const bool listRevealed=ok && cutToList && targetPrepared && mode==Mode::list && selector;
    cutTicket=0;resumeAuthoredLoad=nil;mapRevealed=nil;
    bool mediaOwned=authoredPlaying||entryStoryPlaying;authoredPlaying=false;entryStoryPlaying=false;menuMediaPlan=nil;++menuMediaID;mapUnderMedia=false;targetPrepared=false;listStaging=false;stableListFrames=0;
    if(mediaOwned)PMCancelUnlockMedia();
    if(resume)resume(NO);
    releaseEntryCover(*game);
    if(ok){
        if(listRevealed)normalStart(*game,selector); // Before a first-frame stock Back can detach it.
        if(revealed)revealed();
        finishPreference(ticket,cutToList?listRevealed:(revealed && mode==Mode::map),cutToList);return;
    }
    finishPreference(ticket,false,false);
    PMDiagnosticsWrite("Chapter OS: transition cancelled; restoring the current usable page");
    if(mode==Mode::listCut)mode=Mode::list;
    else if(mode==Mode::mapCut || (mapID && scene::activeRoot(*game))){
        if(revealed)revealed();else presentMap(*game);
    }
    // A Single request already accepted by Unity cannot be undone. Its fenced
    // arrival remains valid and will mount normally if the cover has timed out.
}
void cancelRouteCut(){if(cutTicket)transition::cancel(cutTicket);}
void continueEntrance(Runtime&r,bool animate=true){
    const auto ticket=cutTicket;if(!ticket||!targetPrepared)return;
    auto reveal=^{
        if(ticket!=cutTicket)return;
        entryStoryPlaying=false;
        if(!cutChecked([&]{if(!mapUnderMedia)showPreparedTarget(*game);if(!transition::reveal(ticket,animate))throw std::runtime_error("Chapter OS: reveal rejected");}))cancelRouteCut();
    };
    // Preserve legacy onEnterMovie ordering: story first, then reveal the map.
    // The target is already ready, so a long story does not consume the load timeout.
    if(!cutToList && program.page->entryMovieKey[0] && !program.page->entryMovieSeen){
        mode=Mode::map;busy=true;entryStoryPlaying=true;
        if([actions playEntryMovie:^(BOOL completed){reveal();}])return;
        entryStoryPlaying=false;
    }
    reveal();
}
// Readiness means resources are mounted, not that Unity has rendered the map.
// Keep the authored marker held and input locked through a later render frame.
void resumeOnMapFrame(Runtime *rt,transition::Ticket ticket,int frame){
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,16*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if(ticket!=cutTicket || !mapUnderMedia || !resumeAuthoredLoad)return;
        if(!cutChecked([&]{
            if(!scene::activeRoot(*rt))throw std::runtime_error("Chapter OS: map lost before reveal");
            if(UIApplication.sharedApplication.applicationState!=UIApplicationStateActive ||
               rt->unbox<int>(rt->stat(rt->type("UnityEngine","Time"),"get_frameCount"))==frame){
                resumeOnMapFrame(rt,ticket,frame);return;
            }
            auto resume=resumeAuthoredLoad;resumeAuthoredLoad=nil;resume(YES);
        }))cancelRouteCut();
    });
}
void targetReady(Runtime&r){
    if(!cutTicket || targetPrepared)return;
    auto ticket=cutTicket;targetPrepared=true;
    if(!transition::ready(ticket,true)){cancelRouteCut();return;}
    if(authoredPlaying){
        if(!resumeAuthoredLoad || !cutChecked([&]{
            releaseEntryCover(r);showPreparedTarget(r);mapUnderMedia=true;
            resumeOnMapFrame(&r,ticket,r.unbox<int>(r.stat(r.type("UnityEngine","Time"),"get_frameCount")));
        }))cancelRouteCut();
    }
    else continueEntrance(r);
}
void pollPreparedMap(Runtime *runtime,uint64_t token,uint64_t epoch,transition::Ticket ticket){
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,16*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if(ticket!=cutTicket || token!=visit || epoch!=generation)return;
        if(UIApplication.sharedApplication.applicationState!=UIApplicationStateActive){pollPreparedMap(runtime,token,epoch,ticket);return;}
        if(!cutChecked([&]{
            if(revision!=PMContentStore.shared.revision)throw std::runtime_error("Chapter OS: content changed during transition");
            auto readiness=map::pollPrepared(*runtime,mapID,ticket);
            if(readiness.state==map::Readiness::Invalid)throw std::runtime_error("Chapter OS: map readiness visit changed");
            if(readiness.complete()){
                if(readiness.failed)PMDiagnosticsWrite("Chapter OS: unavailable media uses its authored poster/fallback");
                targetReady(*runtime);
            }else pollPreparedMap(runtime,token,epoch,ticket);
        }))cancelRouteCut();
    });
}
P cutSource(Runtime&r,Mode direction){
    if(direction==Mode::listCut)return selector;
    P root=scene::activeRoot(r),type=nullptr;
    switch(chapterRoute()){
        case scene::Route::C8:type=r.klass("Chapter8SelectMusicControl");break;
        case scene::Route::C9:type=r.type("Phigros2.Chapter9","Chapter9Phase1Control");break;
        case scene::Route::C9Phase2:type=r.type("Phigros2.Chapter9.Scripts","Chapter9Phase2Control");break;
        default:throw std::runtime_error("Chapter OS: unknown transition source");
    }
    bool inactive=true;
    return r.call(root,"GetComponentInChildren",{"System.Type","System.Boolean"},
                  {r.type_get_object(r.class_get_type(type)),&inactive});
}
void requestCutTarget(transition::Ticket ticket){
    if(ticket!=cutTicket)return;
    Runtime&r=*game;
    if(revision!=PMContentStore.shared.revision)throw std::runtime_error("Chapter OS: content changed before scene handoff");
    if(cutToList){
        listStaging=true;
        if(!scene::activeRoot(r) || gated || !leave(r,false))throw std::runtime_error("Chapter OS: list transition rejected");
    }else{
        if(!r.alive(selector) || !selectorReady(r,selector) ||
           sceneHandle(r,r.call(r.call(selector,"get_gameObject"),"get_scene"))!=activeCutScene(r))
            throw std::runtime_error("Chapter OS: source selector is no longer ready or active");
        enter(r);if(mode!=Mode::entering)throw std::runtime_error("Chapter OS: OS transition rejected");
    }
}
void beginRouteCut(Runtime&r,Mode direction,bool autoEntry){
    if(cutTicket)return;
    mode=direction;cutToList=direction==Mode::mapCut;targetPrepared=false;stableListFrames=0;
    if(cutToList)syncMapAudio(r); // Freeze source audio now; cancellation resumes the same cursor.
    PMNativeOSProgram *p=program;
    // A matching program on a gameplay/result return is NOT a chapter-menu tap.
    bool authored=autoEntry && bridge.menuAuthored && bridge.runtime==&r &&
        bridge.revision==revision && [bridge.chapter isEqual:chapter] &&
        authoredPlaying && resumeAuthoredLoad && menuMediaPlan==p;
    bridge.menuAuthored=false;
    if(p.transitionError)PMDiagnosticsWrite(p.transitionError.UTF8String);
    if(!cutChecked([&]{
        P owner=cutSource(r,direction);
        if(sceneHandle(r,r.call(r.call(owner,"get_gameObject"),"get_scene"))!=activeCutScene(r))throw std::runtime_error("Chapter OS: switch source scene changed");
        if(authored && bridge.handle!=activeCutScene(r))throw std::runtime_error("Chapter OS: menu selector mismatch");
        if(cutToList && (!map::present(r,mapID,true,false,false)||!chrome::present(r,visit,chrome::Face::Map,false)))throw std::runtime_error("Chapter OS: could not suspend map input");
        const bool mediaOnly=authored && p.page->entryTransition.reveal==PMOSEntryRevealNone;
        cutTicket=transition::begin(r,mediaOnly?nullptr:r.get<P>(owner,"cutOut"),autoEntry,authored,
            ^(transition::Ticket ticket){requestCutTarget(ticket);},
            ^(transition::Ticket ticket,bool ok){finishRouteCut(ticket,ok);},mediaOnly,authored && !mediaOnly);
        if(!cutTicket)throw std::runtime_error("Chapter OS: could not create persistent cut");
        if(authored && !transition::request(cutTicket))throw std::runtime_error("Chapter OS: held entry request rejected");
    })){
        if(cutTicket)cancelRouteCut();
        else{if(authored)stopMenuMedia();if(direction==Mode::listCut){mode=Mode::list;releaseEntryCover(r);}else presentMap(r);}
    }
}
void beginManualCut(Runtime&r,Mode direction){
    if(cutTicket)return;
    beginRouteCut(r,direction,false);
    if(cutTicket){preferenceTicket=cutTicket;preferenceChapter=[chapter copy];}
}
void beginChapterCut(Runtime&r){beginRouteCut(r,Mode::listCut,true);}

// Included in pmscene. Only the selector Update touches Unity game state.
namespace songsearch {
static PMSongSearchPanel *panel;
static unsigned tick;
static CGRect lastBounds;
static NSDictionary *request;
static void (^completion)(BOOL);
static bool opening,click;

static bool listed(Runtime&r,P row){
    return row && r.get<bool>(row,"visible") && !r.unbox<bool>(r.call(row,"get_InfoHidden"));
}
static NSArray *catalog(Runtime&r,P selector){
    P list=r.call(selector,"get_SongItems");int count=r.count(list);
    NSMutableArray *songs=[NSMutableArray arrayWithCapacity:std::max(0,count)];
    NSArray *labels=@[@"EZ",@"HD",@"IN",@"AT"];
    for(int i=0;i<count;++i) @autoreleasepool {
        P row=r.at(list,i);if(!listed(r,row))continue;
        P info=r.get<P>(row,"songInfo");if(!info)continue;
        NSString *key=r.string(r.get<P>(info,"songsId"));if(!key.length)continue;
        NSString *name=r.string(r.get<P>(info,"songsName"));
        P values=r.get<P>(info,"difficulty");
        int slots=values?std::min({4,(int)r.array_length(values),r.unbox<int>(r.call(row,"get_PlayableLevelCount"))}):0;
        NSMutableArray *levels=[NSMutableArray array];
        for(int d=0;d<slots;d++){
            float f=r.unbox<float>(r.arrayAt(values,d));
            if(f>0 && f<1000)[levels addObject:[NSString stringWithFormat:@"%@ %d",labels[d],int(f)]];
        }
        BOOL locked=!r.unbox<bool>(r.call(row,"get_Unlocked"));
        [songs addObject:@{@"id":key,@"title":name.length?name:key,@"artist":r.string(r.get<P>(info,"composer")),
            @"difficulty":locked?@"未解锁":[levels componentsJoinedByString:@"  "],@"locked":@(locked),@"row":@(i)}];
    }
    return songs;
}
static bool jump(Runtime&r,P owner,NSDictionary *song){
    if(r.get<bool>(owner,"fingerOnSongList")||r.unbox<bool>(r.call(owner,"get_ChallengeSelectionLocked")))return false;
    P list=r.call(owner,"get_SongItems");int n=r.count(list),index=[song[@"row"] intValue];
    auto matches=[&](int i){
        if(i<0||i>=n)return false;
        P row=r.at(list,i),info=row?r.get<P>(row,"songInfo"):nullptr;
        return info && [r.string(r.get<P>(info,"songsId")) isEqual:song[@"id"]] && listed(r,row);
    };
    if(!matches(index)){
        for(index=0;index<n&&!matches(index);++index){}
        if(index==n)return false;
    }
    // Same two named coroutines as SongEntry. Do not overwrite nowLevel,
    // unlock a song, simulate Start or reorder the underlying SongItems.
    int previous=r.get<int>(owner,"targetSong");
    for(const char *method:{"ToNowSong","ListSlowDown"})r.call(owner,"StopCoroutine",{"System.String"},{r.string_new(method)});
    try{
        r.put(owner,"targetSong",index);r.put(owner,"isJumping",true);r.put(owner,"isMoving",true);
        if(r.call(owner,"StartCoroutine",{"System.String"},{r.string_new("ToNowSong")}))return true;
    }catch(const std::exception &e){PMDiagnosticsWrite(e.what());}
    r.put(owner,"isMoving",false);r.put(owner,"isJumping",false);r.put(owner,"targetSong",previous);
    return false;
}
static CGRect project(Runtime&r,P bar,P label,UIWindow *w){
    P canvas=r.call(label,"get_canvas");if(!r.alive(canvas))return CGRectZero;
    P camera=r.enumValue(r.call(canvas,"get_renderMode"),"UnityEngine.RenderMode")?r.call(canvas,"get_worldCamera"):nullptr;
    P screen=r.type("UnityEngine","Screen");
    int width=r.unbox<int>(r.stat(screen,"get_width")),height=r.unbox<int>(r.stat(screen,"get_height"));
    if(width<=0||height<=0)return CGRectZero;
    P corners=r.array_new(r.type("UnityEngine","Vector3"),4);uint32_t root=r.gchandle_new(corners,false);
    CGRect rect=CGRectNull;
    try{
        r.call(bar,"GetWorldCorners",{"UnityEngine.Vector3[]"},{corners});
        for(int i=0;i<4;++i){
            V3 v=r.unbox<V3>(r.arrayAt(corners,i));
            V2 p=r.unbox<V2>(r.stat(r.type("UnityEngine","RectTransformUtility"),"WorldToScreenPoint",{"UnityEngine.Camera","UnityEngine.Vector3"},{camera,&v}));
            rect=CGRectUnion(rect,CGRectMake(p.x*w.bounds.size.width/width,(height-p.y)*w.bounds.size.height/height,0,0));
        }
    }catch(...){r.gchandle_free(root);throw;}
    r.gchandle_free(root);return rect;
}
}
void closeSongSearch(){
    using namespace songsearch;
    if(!panel)return;
    request=nil;completion=nil;opening=click=false;tick=0;
    [panel endEditing:YES];[panel removeFromSuperview];panel=nil;
}
void searchFrame(Runtime&r,P owner){
    using namespace songsearch;
    if(!NSThread.isMainThread || target(r,selectorRoot)!=owner || pmnativecoordinator::transitioning() ||
       pmnativecoordinator::transitionCoverActive() || PMUnlockMediaBusy() || r.get<bool>(owner,"exit") || r.get<bool>(owner,"disableSongSelector")){
        closeSongSearch();return;
    }
    if(!panel||++tick%6==0||opening||request){
        P bar=r.get<P>(owner,"topBar"),label=r.get<P>(owner,"sortTypeText");
        if(!r.alive(bar)||!r.alive(label)||!r.unbox<bool>(r.call(go(r,bar),"get_activeInHierarchy"))){closeSongSearch();return;}
        CGFloat alpha=r.unbox<float>(r.call(r.call(label,"get_canvasRenderer"),"GetInheritedAlpha"));
        UIWindow *w=panel.window?:window();
        if(!w||alpha<=.01){closeSongSearch();return;}
        if(!panel||tick%30==0||!CGRectEqualToRect(lastBounds,w.bounds)||alpha<.99){
            CGRect anchor=project(r,bar,label,w);
            if(CGRectIsEmpty(anchor)||!CGRectIntersectsRect(anchor,w.bounds)){closeSongSearch();return;}
            if(!panel){
                panel=[[PMSongSearchPanel alloc] initWithFrame:w.bounds];
                panel.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
                panel.clickSound=^{click=true;};
                panel.willOpen=^{opening=true;};
                panel.selectSong=^(NSDictionary *song,void (^done)(BOOL)){
                    if(request){done(NO);return;}request=song;completion=[done copy];
                };
                [w addSubview:panel];
            }
            lastBounds=w.bounds;panel.toolbarAnchor=anchor;
        }
        panel.alpha=alpha;
    }
    if(click){click=false;try{int cue=0;P play=r.staticValue<P>(r.klass("SEPlayer"),"Play","SEPlayer.play");
        if(play)r.call(play,"Invoke",{"System.Int32"},{&cue});}catch(const std::exception &e){PMDiagnosticsWrite(e.what());}}
    if(opening){opening=false;panel.songs=catalog(r,owner);}
    if(request){
        NSDictionary *song=request;auto done=completion;request=nil;completion=nil;
        BOOL ok=NO;try{ok=jump(r,owner,song);}catch(const std::exception &e){PMDiagnosticsWrite(e.what());}
        if(done)done(ok);
    }
}

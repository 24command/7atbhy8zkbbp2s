// Included once by PMHookBackend.mm. All scene state belongs to the Unity main thread.
#include "PMExtraSong.hpp"
#import "PMChapterArt.h"
#import <ImageIO/ImageIO.h>
#include "PMNativeOSFrameSequence.hpp"
namespace pmextrasong {
using pmbridge::P;
using pmbridge::Runtime;
namespace {
enum class Phase { Idle, Armed, Bound, Playing, Holding, Resumed, Aborting, Result, Settling, Returning };
struct Track {
    Phase phase = Phase::Idle;
    uint64_t ticket = 0;
    uint32_t start = 0, result = 0, resultOwner = 0;
    NSUInteger revision = 0;
    NSString *chart = nil, *key = nil, *label = nil;
    P level = nullptr, progress = nullptr, judge = nullptr, notes = nullptr, audio = nullptr;
    P source = nullptr, score = nullptr;
    UIImage *art = nil;
    UIView *overlay = nil;
    UIImageView *glyph = nil;
    double trigger = 0, elapsed = 0, lastTick = 0, dsp = 0, mono = 0;
    bool preview = false;
    NSObject *frames = nil;
    NSUInteger count = 0, displayed = 0;
    double delay = 0, duration = 0;
    bool decoding = false;
};
Track track;
uint64_t sequence = 0;
dispatch_queue_t decoder() {
    static dispatch_queue_t queue=dispatch_queue_create("org.phimod.extra.frames",DISPATCH_QUEUE_SERIAL);
    return queue;
}
UIImage *decode(NSObject *frames, NSUInteger index) {
    CGImageRef frame=PMOSFrameSequenceCopyFrame(frames,index,1024,nullptr);
    if (!frame) return nil;
    UIImage *image=[UIImage imageWithCGImage:frame];
    CGImageRelease(frame);
    return image;
}
void presentFrame() {
    NSUInteger index=std::min(track.count-1,NSUInteger(track.elapsed/track.delay));
    if (track.decoding || index==track.displayed) return;
    track.decoding=true;
    uint64_t ticket=track.ticket;
    NSObject *frames=track.frames;
    dispatch_async(decoder(),^{ @autoreleasepool {
        UIImage *image=decode(frames,index);
        dispatch_async(dispatch_get_main_queue(),^{
            if (track.ticket!=ticket || track.phase!=Phase::Holding) return;
            track.decoding=false;
            if (!image) {track.count=1; PMDiagnosticsWrite("EXTRA motion frame unreadable"); return;}
            track.glyph.image=image;
            track.displayed=index;
        });
    }});
}
std::atomic<bool> ownsAttempt{false}; // Practice controls, not persistence.
void reset(Runtime &r) {
    [track.overlay removeFromSuperview];
    if (track.start) r.gchandle_free(track.start);
    if (track.result) r.gchandle_free(track.result);
    if (track.resultOwner) r.gchandle_free(track.resultOwner);
    track = Track{};
    ownsAttempt.store(false);
}
UIView *unityChild(UIView *view) {
    if ([NSStringFromClass(view.class) hasPrefix:@"Unity"]) return view;
    for (UIView *child in view.subviews) if (UIView *found=unityChild(child)) return found;
    return nil;
}
UIView *host() {
    static auto unityView = reinterpret_cast<UIView *(*)()>(dlsym(RTLD_DEFAULT,"UnityGetGLView"));
    static auto unityVC = reinterpret_cast<UIViewController *(*)()>(dlsym(RTLD_DEFAULT,"UnityGetGLViewController"));
    UIView *view = unityView ? unityView() : nil;
    if (!view.window && unityVC) view = unityVC().viewIfLoaded;
    if (view.window) return view;
    UIView *found=nil;
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window.hidden || window.windowLevel!=UIWindowLevelNormal) continue;
        UIView *candidate=unityChild(window.rootViewController.viewIfLoaded);
        if (!candidate) continue;
        if (found) return nil;
        found=candidate;
    }
    return found;
}
bool sameStart(Runtime &r, P info) {
    return info && info == r.gchandle_get_target(track.start) &&
        [r.string(r.get<P>(info,"songsId")) isEqual:track.chart] &&
        [r.string(r.get<P>(info,"chartAddressableKey")) isEqual:track.key] &&
        [r.string(r.get<P>(info,"songsLevel")) isEqual:track.label];
}
bool bind(Runtime &r, P level) {
    if (track.phase != Phase::Armed) return false;
    P pc = r.get<P>(level,"progressControl");
    if (!pc || r.get<bool>(pc,"_inChallengeMode") || track.revision != PMContentStore.shared.revision ||
        !sameStart(r,r.get<P>(r.mainGame(),"levelStartInfo"))) { reset(r); return false; }
    track.progress = pc;
    track.level = level;
    track.phase = Phase::Bound;
    ownsAttempt.store(true);
    return true;
}
// Awake claims the exact launch before HP preparation. Resolve native children
// after stock Progress.Start, not from partially initialized Awake state.
void attach(Runtime &r,P pc) {
    if (track.phase!=Phase::Bound || track.progress!=pc) return;
    track.judge = r.get<P>(pc,"judgeControl");
    track.notes = r.get<P>(track.judge,"noteUpdateManager");
    track.audio = r.get<P>(pc,"audioSource");
    track.score = r.get<P>(pc,"scoreControl");
    if (!track.notes || !track.audio || !track.score) throw std::runtime_error("Missing EXTRA gameplay components");
    track.phase = Phase::Playing;
    PMDiagnosticsWrite(track.preview ? "EXTRA preview bound" : "EXTRA story bound");
}
double dspTime(Runtime &r) { return r.unbox<double>(r.stat(r.type("UnityEngine","AudioSettings"),"get_dspTime")); }
double levelTime(Runtime &r) { return r.unbox<float>(r.stat(r.type("UnityEngine","Time"),"get_timeSinceLevelLoad")); }
void beginHold(Runtime &r) {
    UIView *view = host();
    if (!view) throw std::runtime_error("Missing Unity view for EXTRA glyph");
    P source = r.get<P>(track.audio,"audioSource");
    if (!r.alive(source) || !r.unbox<bool>(r.call(source,"get_isPlaying"))) return;
    // Pause the real Unity voice. Wrapper.Pause stops the voice and clears its
    // clock history. Keep both the sample cursor and that history intact here.
    r.resolve(r.object_get_class(source),"UnPause");
    (void)r.get<double>(track.audio,"dspTimeOffset");
    (void)r.get<double>(track.audio,"lastFrameMonoTime");
    track.dsp = dspTime(r);
    track.mono = levelTime(r);
    track.overlay = [[UIView alloc] initWithFrame:view.bounds];
    track.overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    track.overlay.backgroundColor = UIColor.blackColor;
    track.glyph = [[UIImageView alloc] initWithImage:track.art];
    track.glyph.contentMode = UIViewContentModeScaleAspectFit;
    track.glyph.alpha = 0;
    [track.overlay addSubview:track.glyph];
    [view addSubview:track.overlay];
    track.lastTick = NSProcessInfo.processInfo.systemUptime;
    track.source = source;
    r.call(source,"Pause");
    track.phase = Phase::Holding;
}
void resume(Runtime &r) {
    // AddressableAudioSource.Update uses two absolute time bases. The other
    // samples in its smoothing window are clip-relative and remain valid.
    double offset = r.get<double>(track.audio,"dspTimeOffset") + dspTime(r) - track.dsp;
    double last = r.get<double>(track.audio,"lastFrameMonoTime") + levelTime(r) - track.mono;
    r.put(track.audio,"dspTimeOffset",offset);
    r.put(track.audio,"lastFrameMonoTime",last);
    r.call(track.source,"UnPause");
    [track.overlay removeFromSuperview];
    track.overlay = nil;
    track.glyph = nil;
    track.phase = Phase::Resumed;
}
// Video 2 title ROI, 19.2s through 24.3s, including its slow fade-in and
// accelerating exit. The title spans ~58% of the reference square at y=.42.
double opacity(double age) {
    constexpr double keys[][2]={{0,0},{.2,.59},{.5,.80},{.8,.89},{1.4,.97},{2.1,1},
        {4.2,1},{4.6,.92},{4.7,.83},{4.8,.59},{4.9,.32},{5,.08},{5.1,0}};
    for (size_t i=1;i<sizeof(keys)/sizeof(keys[0]);++i) if (age<=keys[i][0]) {
        double t=(age-keys[i-1][0])/(keys[i][0]-keys[i-1][0]);
        return keys[i-1][1]+t*(keys[i][1]-keys[i-1][1]);
    }
    return 0;
}
bool tick(Runtime &r,P component) {
    if (track.phase!=Phase::Playing && track.phase!=Phase::Holding) return false;
    if (!component || (component!=track.progress && component!=track.notes && component!=track.audio && component!=track.judge)) return false;
    if (track.phase==Phase::Playing) {
        if (component!=track.progress) return false; // pre/post native clock gates only
        P info=r.get<P>(track.progress,"levelInformation");
        if (!info || !r.get<bool>(info,"chartLoaded") || !r.get<bool>(track.audio,"loadOver") || r.get<bool>(info,"levelOver") ||
            !r.get<bool>(track.progress,"isPlaying") || r.get<bool>(track.progress,"levelBreak") ||
            !r.get<bool>(track.progress,"_playPrepared") || !r.get<bool>(track.progress,"_volumeSet") ||
            r.get<bool>(track.progress,"leave") || !(r.get<float>(track.progress,"nowTime")>=track.trigger) || !r.get<bool>(track.audio,"playFlag")) return false;
        beginHold(r);
        if (track.phase!=Phase::Holding) return false;
    }
    double now=NSProcessInfo.processInfo.systemUptime;
    if (UIApplication.sharedApplication.applicationState==UIApplicationStateActive && now-track.lastTick<1)
        track.elapsed+=std::max(now-track.lastTick,0.0);
    track.lastTick=now;
    CGRect box=track.overlay.bounds;
    CGFloat side=MIN(box.size.width,box.size.height);
    if (track.frames) {
        track.glyph.bounds=CGRectMake(0,0,side,side);
        track.glyph.center=CGPointMake(CGRectGetMidX(box),CGRectGetMidY(box));
        track.glyph.alpha=1;
        presentFrame();
    } else {
        track.glyph.bounds=CGRectMake(0,0,side*.58,side*.16);
        track.glyph.center=CGPointMake(CGRectGetMidX(box),CGRectGetMidY(box)-side*.08);
        track.glyph.alpha=opacity(track.elapsed*5.1/track.duration);
    }
    if (track.elapsed>=track.duration) resume(r);
    return track.phase==Phase::Holding;
}
bool block(Runtime &r,P component) {
    @try {try {return tick(r,component);} catch(const std::exception &e){PMDiagnosticsWrite(e.what());}}
    @catch(NSException *e){PMDiagnosticsWrite(e.reason.UTF8String);}
    // A missing voice/view must never leave the player stuck behind the banner.
    // LevelBreak takes the existing cancellation path and never earns a result.
    track.phase=Phase::Aborting;
    [track.overlay removeFromSuperview];
    try {r.call(track.progress,"LevelBreak",{"System.String"},{r.string_new("SongSelector")});}
    catch(const std::exception &e){PMDiagnosticsWrite(e.what());}
    return false;
}
void captureResult(Runtime &r,P score,P result) {
    if ((track.phase!=Phase::Resumed && track.phase!=Phase::Playing) || score!=track.score || !result || r.get<bool>(track.progress,"levelBreak")) return;
    P info=r.get<P>(track.progress,"levelInformation");
    if (!info || !r.get<bool>(info,"levelOver")) return;
    if (track.result) r.gchandle_free(track.result);
    track.result=r.gchandle_new(result,false);
}
void destroyed(Runtime &r,P level) {
    if (!level || level!=track.level) return;
    if (!track.result || r.get<bool>(track.progress,"levelBreak") ||
        r.gchandle_get_target(track.result)!=r.get<P>(r.mainGame(),"levelResultInfo")) {reset(r);return;}
    track.phase=Phase::Result;
    track.level=track.progress=track.judge=track.notes=track.audio=track.source=track.score=nullptr;
}
bool sameResult(Runtime &r) {
    P game=r.mainGame();
    return sameStart(r,r.get<P>(game,"levelStartInfo")) && track.result &&
           r.get<P>(game,"levelResultInfo")==r.gchandle_get_target(track.result);
}
P nextChapter(Runtime &r,P owner) {
    P next=r.call(owner,"StartNextScene",{"System.String"},{r.string_new("ChapterSelector")});
    if (!next) throw std::runtime_error("Missing native EXTRA result transition");
    track.phase=Phase::Returning;
    return next;
}
P chapterTransition(Runtime &r,P owner) {
    if (track.phase!=Phase::Result) return nullptr;
    if (!sameResult(r)) {reset(r);return nullptr;}
    if (track.preview) return nextChapter(r,owner); // no reward/save coroutine
    track.resultOwner=r.gchandle_new(owner,false);
    if (track.resultOwner) track.phase=Phase::Settling;
    return nullptr; // formal play must run stock Start and all its MoveNexts
}
void finishedResult(Runtime &r,P iterator) {
    if (track.phase!=Phase::Settling) return;
    P owner=r.gchandle_get_target(track.resultOwner);
    if (!owner || r.get<P>(iterator,"<>4__this")!=owner) return;
    if (!sameResult(r)) {reset(r);return;}
    P next=nextChapter(r,owner);
    if (!r.call(owner,"StartCoroutine",{"System.Collections.IEnumerator"},{next}))
        throw std::runtime_error("EXTRA chapter transition not scheduled");
}
}
uint64_t arm(Runtime &r,const pmnativeosrows::Start &exact,NSString *dir,NSString *art,bool preview,double trigger,double duration) {
    if (!NSThread.isMainThread || track.phase!=Phase::Idle || !exact.info || !exact.chartID.length ||
        !exact.group.length || exact.slot<0 || exact.slot>3 || !std::isfinite(trigger) || trigger<0 || !std::isfinite(duration) || duration<=0 || duration>600 || !pmsecretcourse::backendReady() || !host()) return 0;
    @try {try {
        NSUInteger rev=PMContentStore.shared.revision;
        NSString *path=PMOSLocalMediaPath(dir,art,@[@"png",@"pma"]);
        if (!path) return 0;
        __block UIImage *image=nil;
        __block NSObject *frames=nil;
        __block NSUInteger count=0;
        __block double delay=0;
        if ([art.pathExtension.lowercaseString isEqual:@"pma"]) {
            dispatch_sync(decoder(),^{ @autoreleasepool {
                frames=PMOSFrameSequenceOpen(path,nullptr);
                if (!frames) return;
                count=PMOSFrameSequenceCount(frames);
                delay=PMOSFrameSequenceDelay(frames);
                image=decode(frames,0);
            }});
        } else image=[UIImage imageWithContentsOfFile:path];
        if (!image.CGImage) return 0;
        NSDictionary *chart=nil;
        for (NSDictionary *row in [PMContentStore.shared snapshot][@"songs"]) if ([row[@"id"] isEqual:exact.chartID]) {
            if (chart) return 0;
            chart=row;
        }
        if (!chart || ![([chart[@"groupId"] length]?chart[@"groupId"]:exact.chartID) isEqual:exact.group]) return 0;
        int stock=PMStockDifficulty(chart[@"level"]);
        if ((stock<0?3:stock)!=exact.slot) return 0;
        NSString *key=[NSString stringWithFormat:@"PM/%@/chart@%lu",exact.chartID,(unsigned long)rev];
        NSString *label=r.string(r.get<P>(exact.info,"songsLevel"));
        if (!label.length || (PMStockDifficulty(label)!=exact.slot && ![label isEqual:PMDifficultyName(chart[@"level"])])) return 0;
        if (![r.string(r.get<P>(exact.info,"songsId")) isEqual:exact.chartID] ||
            ![r.string(r.get<P>(exact.info,"chartAddressableKey")) isEqual:key]) return 0;
        // Verify the result iterator contract before accepting an automatic launch.
        r.resolve(r.klass("LevelOverControl"),"StartNextScene",{"System.String"});
        track.start=r.gchandle_new(exact.info,false);
        if (!track.start) return 0;
        track.revision=rev; track.chart=[exact.chartID copy]; track.key=key; track.label=[label copy];
        track.art=image; track.frames=frames; track.count=count; track.delay=delay; track.duration=duration; track.trigger=trigger; track.preview=preview;
        track.ticket=++sequence; track.phase=Phase::Armed;
        return track.ticket;
    } catch(const std::exception &e){PMDiagnosticsWrite(e.what());}} @catch(NSException *e){PMDiagnosticsWrite(e.reason.UTF8String);}
    reset(r);return 0;
}
void cancel(Runtime &r,uint64_t ticket) {
    if (NSThread.isMainThread && ticket && track.phase==Phase::Armed && track.ticket==ticket) reset(r);
}
}

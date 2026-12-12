#include "PMChartOffsetRuntime.hpp"
#include "PMChartOffsetClock.hpp"
#import "PMDiagnostics.h"
#import "PMContentStore.h"

extern BOOL PMChartOffsetStore(NSString *, NSInteger);
namespace pmchartoffset {
using pmbridge::P;
using pmbridge::Runtime;
namespace {
// Unity main thread only, scene-owned fields. Cleared before a replacement Awake
// and on the owning OnDestroy. No persistence or managed lookups per frame.
struct Binding {
    Runtime *runtime;
    P level, chart, progress, info;
    NSString *key;
    Clock clock;
} active{};
LevelProbe currentLevel=nullptr;
NSString *launchKey;
NSString *startKey(Runtime &r, NSString **installedID = nullptr) {
    P start = r.get<P>(r.mainGame(),"levelStartInfo");
    if (!start) return nil;
    NSString *song = r.string(r.get<P>(start,"songsId")), *address = r.string(r.get<P>(start,"chartAddressableKey"));
    NSString *key = PMChartOffsetKey(song, address);
    if (installedID && key && [address hasPrefix:@"PM/"]) *installedID = song;
    return key;
}

bool owns(P progress) {
    if (!bound(progress)) return false;
    auto &r = *active.runtime;
    return r.alive(active.level) && r.alive(progress) && r.alive(active.info) &&
        r.get<P>(active.level,"chart") == active.chart &&
        r.get<P>(progress,"levelInformation") == active.info;
}
void apply(int ms, bool live) {
    auto &r = *active.runtime;
    active.clock.apply(r,active.info,active.progress,ms,live);
}
}
bool bound(P progress) {
    // A callback from a retired scene must not even ask Unity whether its old
    // objects are alive. The backend probe only compares native identities.
    return progress && progress==active.progress && active.level && currentLevel && currentLevel()==active.level;
}
bool store(NSString *key, NSInteger ms) { return PMChartOffsetStore(key,ms); }
bool preview(P pc, NSString *key, int ms) {
    if (!NSThread.isMainThread || ms<PMChartOffsetMinMS || ms>PMChartOffsetMaxMS ||
        ![active.key isEqualToString:key] || !owns(pc)) return false;
    apply(ms,true); return true;
}
void clear() { active = {}; currentLevel=nullptr; launchKey = nil; }
void begin(Runtime &r, LevelProbe current) { clear(); currentLevel=current; launchKey = startKey(r); }
void bind(Runtime &r, P level) {
    if (!level || !currentLevel || currentLevel()!=level) return;
    P chart = r.get<P>(level,"chart"), info = r.get<P>(level,"levelInformation"), pc = r.get<P>(level,"progressControl");
    const bool sameClock = active.level == level && active.chart == chart && active.info == info;
    if (sameClock && active.progress == pc) return;
    if (!sameClock) active = {};
    else active.progress = nullptr; // a replacement ProgressControl shares the already-corrected info
    if (!chart || !info || !pc || r.get<P>(pc,"levelInformation") != info) return;
    NSString *installedID = nil;
    NSString *key = startKey(r, &installedID);
    // The stock iterator yields during asset loading. Do not consume a different
    // launch tuple published while this level was waiting for its chart.
    if (launchKey && ![launchKey isEqualToString:key]) return;
    if (!key) return;
    if (!sameClock) {
        float native = r.get<float>(info,"offset");
        if (!std::isfinite(native)) return;
        double managerMs = installedID ? [PMContentStore.shared managerOffsetMsForChart:installedID] : 0;
        active = {&r, level, chart, pc, info, key, Clock::forChart(native,managerMs)};
    } else {
        if (![active.key isEqualToString:key]) return;
        active.progress = pc;
    }
    int ms = (int)PMChartOffsetMilliseconds(key);
    apply(ms, false); // stock Update will initialize its own _offset and _audioLength
}
}
NSString *PMChartOffsetActiveKey(void *progress) {
    if (!NSThread.isMainThread) return nil;
    try { return pmchartoffset::owns(progress) ? pmchartoffset::active.key : nil; }
    catch (const std::exception &e) { PMDiagnosticsWrite(e.what()); return nil; }
}
BOOL PMSetChartOffsetMilliseconds(NSString *key, NSInteger ms) {
    if (!NSThread.isMainThread || !PMChartOffsetStore(key,ms)) return NO;
    try {
        if ([pmchartoffset::active.key isEqualToString:key] && pmchartoffset::owns(pmchartoffset::active.progress))
            pmchartoffset::apply((int)ms, true);
        return YES;
    } catch (const std::exception &e) { PMDiagnosticsWrite(e.what()); return NO; }
}
BOOL PMSetActiveChartOffsetMilliseconds(void *progress, NSString *key, NSInteger ms) {
    return [PMChartOffsetActiveKey(progress) isEqualToString:key] && PMSetChartOffsetMilliseconds(key,ms);
}

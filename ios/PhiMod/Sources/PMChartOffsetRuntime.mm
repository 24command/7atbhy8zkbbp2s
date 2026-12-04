#include "PMChartOffsetRuntime.hpp"
#include "PMChartOffsetClock.hpp"
#import "PMDiagnostics.h"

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
NSString *startKey(Runtime &r) {
    P start = r.get<P>(r.mainGame(),"levelStartInfo");
    if (!start) return nil;
    return PMChartOffsetKey(r.string(r.get<P>(start,"songsId")), r.string(r.get<P>(start,"chartAddressableKey")));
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
    if (active.level == level && active.chart == chart && active.info == info && active.progress == pc) return;
    active = {};
    if (!chart || !info || !pc || r.get<P>(pc,"levelInformation") != info) return;
    NSString *key = startKey(r);
    // The stock iterator yields during asset loading. Do not consume a different
    // launch tuple published while this level was waiting for its chart.
    if (launchKey && ![launchKey isEqualToString:key]) return;
    float base = r.get<float>(info,"offset");
    if (!key || !std::isfinite(base)) return;
    active = {&r, level, chart, pc, info, key, {base}};
    int ms = (int)PMChartOffsetMilliseconds(key);
    if (ms) apply(ms, false); // stock Update will initialize its own _offset and _audioLength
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

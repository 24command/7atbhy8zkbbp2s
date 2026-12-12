#include "../PhiMod/Sources/PMChartOffsetClock.hpp"
#include <cassert>
#include <cstring>
#include <initializer_list>
struct NativeFields {
    float info, cache = -100.f;
    int writes = 0;
    float &field(int owner, const char *name) {
        if (owner == 1 && !std::strcmp(name,"offset")) return info;
        assert(owner == 2 && !std::strcmp(name,"_offset")); return cache;
    }
    template<class T> T get(int owner, const char *name) { return field(owner,name); }
    void put(int owner, const char *name, float value) { field(owner,name) = value; ++writes; }
};
int main() {
    const float file = .141f, global = -.031f, mainOffset = .017f;
    NativeFields r{(file + global) + mainOffset};
    pmchartoffset::Clock clock{r.info};
    auto apply = [&](int ms, bool live){ clock.apply(r,1,2,ms,live); };
    apply(0,false); assert(r.writes == 0);
    apply(75,false); assert(r.info == clock.base+.075f && r.cache == -100.f);
    apply(75,true); assert(r.writes == 1 && r.cache == -100.f);
    r.cache = r.info; // native Update latches, then nowTime = audioTime - _offset
    apply(-23,true); assert(r.cache == clock.base-.023f && r.info == r.cache);
    int writes = r.writes; apply(-23,true); assert(writes == r.writes);
    apply(-500,true); assert(r.info == clock.base-.5f && r.cache == r.info);
    apply(500,true); assert(r.info == clock.base+.5f && r.cache == r.info);
    apply(0,true); assert(r.cache == clock.base && r.info == clock.base);
    // Native Start already accounts for the source chart, global, and main offsets.
    // No pause preference is needed for the manager correction to reach gameplay.
    for (double manager : {125.5, -675.25, 0.0}) {
        float native = (file + global) + mainOffset;
        NativeFields chart{native};
        auto bound = pmchartoffset::Clock::forChart(chart.info, manager);
        auto edit = [&](int pause, bool live){ bound.apply(chart,1,2,pause,live); };
        float corrected = float(native + manager / 1000.);
        edit(0,false); assert(chart.info == corrected && chart.cache == -100.f);
        int initialWrites = chart.writes;
        edit(0,false); assert(chart.writes == initialWrites);
        chart.cache = chart.info; // Progress.Update latches the corrected base
        edit(-23,true); assert(chart.cache == corrected-.023f && chart.info == chart.cache);
        edit(0,true); assert(chart.cache == corrected && chart.info == corrected);
    }
    NativeFields other{-0.2f}; pmchartoffset::Clock{other.info}.apply(other,1,2,0,false);
    assert(!other.writes && other.cache == -100.f);
}

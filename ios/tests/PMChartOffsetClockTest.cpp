#include "../PhiMod/Sources/PMChartOffsetClock.hpp"
#include <cassert>
#include <cstring>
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
    NativeFields other{-0.2f}; pmchartoffset::Clock{other.info}.apply(other,1,2,0,false);
    assert(!other.writes && other.cache == -100.f);
}

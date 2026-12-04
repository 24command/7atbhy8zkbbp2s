#pragma once
#include <cmath>
namespace pmchartoffset {
// The base is captured ONCE from native LevelInformation for this loaded Chart.
// Never use the previous effective offset as the input to the next edit.
struct Clock {
    float base;
    float effective(int ms) const { return ms ? base + float(ms) / 1000.f : base; }
    // Progress.Update uses abs(_offset + 100) < 1e-6 as its uninitialized
    // sentinel. It must still take its normal clip length + clock init path.
    bool cached(float value) const { return std::isfinite(value) && std::fabs(value + 100.f) >= 1e-6; }
    template<class R, class P>
    void apply(R &r, P info, P progress, int ms, bool live) const {
        const float seconds = effective(ms);
        if (live) {
            float prev = r.template get<float>(progress,"_offset");
            if (cached(prev) && prev != seconds) r.put(progress,"_offset",seconds);
        }
        if (r.template get<float>(info,"offset") != seconds) r.put(info,"offset",seconds);
    }
};
}

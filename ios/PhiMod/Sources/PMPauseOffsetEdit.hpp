#pragma once
#include "PMChartOffsetLimits.h"
#include <algorithm>
#include <cmath>

namespace pmpauseoffset {
// Main thread; value belongs to one immutable chart key/visit. No IO in sample().
struct Edit {
    int saved=0, value=0;
    double deadline=0;
    bool failed=false;
    explicit Edit(int ms=0): saved(ms), value(ms) {}
    bool sample(float raw,double now) {
        if (!std::isfinite(raw)) return false;
        int ms=(int)std::lround(std::clamp(raw,float(PMChartOffsetMinMS),float(PMChartOffsetMaxMS)));
        if (ms==value) return false;
        value=ms; deadline=now+.35; return true;
    }
    template<class Write> void flush(double now,bool exiting,Write write) {
        if ((!failed && saved==value) || (!exiting && now<deadline)) return;
        failed=!write(value);
        if (!failed) saved=value;
        else deadline=now+2.; // don't hammer preferences on a failing disk
    }
};
}

#pragma once
#include <algorithm>
#include <cmath>

namespace phimod {
// Wall time drives only the counter. Song time drives the one-shot trigger.
struct LifeCounter {
 double start;
 float before,target;
 static constexpr double travel=.25, count=.65, hold=.20;
 static float smooth(double x){float t=float(std::clamp(x,0.,1.));return t*t*(3-2*t);}
 float center(double now) const {return smooth((now-start)/travel)*(1-smooth((now-start-travel-count-hold)/travel));}
 float fraction(double now) const {return smooth((now-start-travel)/count);}
 float value(double now) const {return std::round(before+(target-before)*fraction(now));}
 float width(double now,float oldCap) const {
  float old=std::clamp(before/std::max(1.f,oldCap),0.f,1.f);
  float rebased=std::clamp(before/std::max(1.f,target),0.f,1.f);
  float startWidth=old+(rebased-old)*smooth((now-start)/travel);
  return startWidth+(1-startWidth)*fraction(now);
 }
 bool done(double now) const {return now-start>=travel+count+hold+travel;}
};
}

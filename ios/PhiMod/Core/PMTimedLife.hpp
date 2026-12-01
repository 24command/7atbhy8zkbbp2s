#pragma once
#include <algorithm>
#include <cmath>

namespace phimod {
// Wall time drives only the counter. Song time drives the one-shot trigger.
struct LifeCounter {
 double start;
 float before,target;
 float value(double now) const {
  double t=std::clamp((now-start)/.65,0.,1.);
  if(t>=1)return target;
  if(t<=0)return before;
  double eased=t*t*(3-2*t);
  return std::clamp(float(std::round(before+(target-before)*eased)),std::min(before,target),std::max(before,target));
 }
 bool done(double now) const {return now-start>=.90;}
};
}

#pragma once
#include "PMIL2CPP.hpp"
namespace pmrpen {
void install(pmbridge::Runtime &, void *level);
void clear(pmbridge::Runtime &);
void markerFrame(pmbridge::Runtime &, void *progress);
bool ownsCarrierTouches(pmbridge::Runtime &, void *judge);
void beginJudge();
bool blocking(pmbridge::Runtime &, void *judge, float x, float y, void **out);
}

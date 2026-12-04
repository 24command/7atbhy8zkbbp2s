#pragma once
#import "PMChartOffset.h"
#include "PMIL2CPP.hpp"
namespace pmchartoffset {
// Pause preview adjusts only the owning live clock. Persistence is separately coalesced.
bool preview(pmbridge::P progress, NSString *key, int ms);
bool store(NSString *key, NSInteger ms);
void clear();
using LevelProbe = pmbridge::P (*)();
bool bound(pmbridge::P progress); // identity only; no Unity calls
void begin(pmbridge::Runtime &r, LevelProbe current);
void bind(pmbridge::Runtime &r, pmbridge::P level);
}

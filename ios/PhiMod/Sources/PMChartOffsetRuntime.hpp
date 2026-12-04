#pragma once
#import "PMChartOffset.h"
#include "PMIL2CPP.hpp"
namespace pmchartoffset {
void clear();
void begin(pmbridge::Runtime &r);
void bind(pmbridge::Runtime &r, pmbridge::P level);
}

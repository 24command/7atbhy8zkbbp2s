#pragma once
#include "PMIL2CPP.hpp"
namespace pmrpen {
void install(pmbridge::Runtime &, void *level);
void clear(pmbridge::Runtime &);
void beginJudge();
bool blocking(pmbridge::Runtime &, void *judge, float x, float y, void **out);
}

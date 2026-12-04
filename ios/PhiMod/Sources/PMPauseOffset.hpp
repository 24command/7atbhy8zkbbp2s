#pragma once
#include "PMIL2CPP.hpp"
namespace pmpauseoffset {
using pmbridge::P;
using pmbridge::Runtime;
using Allowed = bool(*)(P);
void bind(Runtime &r,P progress,Allowed allowed);
void tick(P progress);
void close(P progress);
void clear();
bool press(P button,P pointerEvent=nullptr);
}

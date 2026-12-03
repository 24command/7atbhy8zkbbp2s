#pragma once
#include <cmath>
#include <stdexcept>
namespace phimod {
// Retail 4.0.4 RedFlash/Image Fade tween: 1 s, over opaque black. The stock
// 1.5 s OnNonPerfect callback delay includes a separate black hold.
inline constexpr float deathFlashSeconds=1.f;
class FailureDelay {
 float began_=-1;
 public:
 void reset(){began_=-1;}
 bool started()const{return began_>=0;}
 void begin(float now){if(!std::isfinite(now)||now<0)throw std::invalid_argument("Invalid Unity time");if(!started())began_=now;}
 bool ready(float now)const{return started()&&std::isfinite(now)&&now-began_>=deathFlashSeconds;}
};
// Guarded result iterator always yields once, then presents; never invokes
// the stock reward/unlock MoveNext. A stopped iterator cannot replay helpers.
inline int resultStep(int state){return state==0?1:state==1?2:0;}
}

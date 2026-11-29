#pragma once
#include "PMNativeOSDetailPresentation.hpp"

namespace pmnativegameplay {
enum class Mode { normal, hidden, scramble, question };
// Pure policy/cadence. normal must not even sample or restore a native label.
// Reuse the detail panel's private RNG, bounded cadence and original kana source.
struct Text {
    Mode mode=Mode::normal;
    pmnativedetail::presentation::Text animation;
    bool ownsText() const { return mode!=Mode::normal; }
    bool render(double now) {
        if(!ownsText())return false;
        animation.mode=mode==Mode::scramble?pmnativedetail::presentation::Mode::scramble:
                                           pmnativedetail::presentation::Mode::custom;
        animation.base=mode==Mode::question?"?":"";
        return animation.render(now);
    }
};
} // namespace pmnativegameplay

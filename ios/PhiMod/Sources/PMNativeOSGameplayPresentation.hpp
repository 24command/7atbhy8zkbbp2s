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
// attachUI protocol codes. Ownership is per native HUD field, never per chart,
// text value, shader or event type. Call BEFORE registering/binding/evaluating
// any storyboard modification (text, transform, alpha, color, visibility).
inline constexpr int titleHudCode=6, difficultyHudCode=7;
inline bool allowsStoryboardHud(int code,const Text &title,const Text &difficulty) noexcept {
    if(code==titleHudCode)return !title.ownsText();
    if(code==difficultyHudCode)return !difficulty.ownsText();
    return true; // All unrelated HUD continues through the original path.
}
} // namespace pmnativegameplay

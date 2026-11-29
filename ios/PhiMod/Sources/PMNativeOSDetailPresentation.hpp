#pragma once
#include <cmath>
#include <cstdint>
#include <stdexcept>
#include <string>
#include <vector>

namespace pmnativedetail::presentation {
// Local Assembly-CSharp.dll evidence: RandomMojibakeText::initialize (0x07c6/7)
// waits 0.08 seconds. GetRandomMojibakeText (0x07c9) draws 15 kana, encodes
// with Encoding.Default, then decodes the first N bytes as Shift-JIS.
// MusicChainCardObejct::SetMusicData passes N=20 for title, 15 for artist/designer.
// This is the SOURCE alphabet, not a guessed set of already-corrupted glyphs.
inline constexpr double originalInterval = 0.08;
inline constexpr const char *originalCharacters =
    "あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆよん";
inline constexpr int originalSourceLength = 15;
inline constexpr int originalByteCounts[] = {20,15,15};
enum class Mode { normal, custom, scramble };
struct Text {
    Mode mode=Mode::normal;
    std::string base;
    std::vector<std::string> characters; // whole composed characters, never UTF-8 bytes
    size_t length=0;
    bool original=false;
    double interval=originalInterval;
    double last=0;
    bool started=false;
    uint64_t random=1;
    std::string shown;
    uint64_t next() {
        // Private stream: never perturb UnityEngine.Random / gameplay randomness.
        random += UINT64_C(0x9e3779b97f4a7c15);
        uint64_t z=random;
        z=(z^(z>>30))*UINT64_C(0xbf58476d1ce4e5b9);
        z=(z^(z>>27))*UINT64_C(0x94d049bb133111eb);
        return z^(z>>31);
    }
    void validate() const {
        if (!std::isfinite(interval)||interval<=0||length>4096||characters.size()>4096)
            throw std::invalid_argument("detail: invalid scramble configuration");
        if(mode==Mode::scramble&&(characters.empty()||length==0))
            throw std::invalid_argument("detail: empty scramble alphabet/text");
        for(const auto &c:characters)if(c.empty())throw std::invalid_argument("detail: empty character");
    }
    // At most one redraw after a stall: no unbounded catch-up work on the UI thread.
    bool render(double now, bool force=false) {
        if(!std::isfinite(now)||now<0||(started&&now<last))return false;
        if(!force&&started&&(mode!=Mode::scramble||now-last<interval))return false;
        if(mode==Mode::scramble) {
            validate();shown.clear();
            for(size_t i=0;i<length;++i)shown+=characters[size_t(next()%characters.size())];
        }else shown=base;
        last=now;started=true;return true;
    }
};
struct Clock {
    bool started=false;
    double epoch=0,last=0;
    bool advance(double seconds,double &elapsed) {
        if(!std::isfinite(seconds)||seconds<0||(started&&seconds<last))return false;
        if(!started){epoch=seconds;started=true;}
        last=seconds;elapsed=seconds-epoch;return true;
    }
};
} // namespace pmnativedetail::presentation

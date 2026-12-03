#pragma once
// Exact retail Back itinerary. A new Single after the destination (even another
// ChapterSelector) cannot inherit an old hold or its permission to reveal.
namespace pmchapterexit {
enum class Phase { Idle, Preparing, Playing, Loading, Chapter, Waiting, Revealing };
struct Gate {
    Phase phase = Phase::Idle;
    int handle = 0, firstFrame = -1;
    bool claimLoad() {
        if (phase != Phase::Playing) return false;
        phase = Phase::Loading; return true;
    }
    bool single(bool loading, bool chapter, int incoming) {
        if (phase == Phase::Loading && loading) { phase = Phase::Chapter; return true; }
        if (phase == Phase::Chapter && chapter && incoming) {
            handle = incoming; phase = Phase::Waiting; return true;
        }
        return false;
    }
    bool rendered(bool visible, int frame) {
        if (phase != Phase::Waiting) return false;
        if (!visible) { firstFrame = -1; return false; }
        if (firstFrame < 0) firstFrame = frame;
        if (firstFrame == frame) return false;
        phase = Phase::Revealing; return true;
    }
};
}

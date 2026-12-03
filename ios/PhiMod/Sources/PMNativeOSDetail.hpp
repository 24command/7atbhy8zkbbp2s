#pragma once
#include "PMIL2CPP.hpp"

// 4.0.4 presentation only. The host supplies a private, initialized donor
// hierarchy (not the active official chapter), and owns its scene lifetime.
namespace pmnativedetail {
using pmbridge::P; using pmbridge::Runtime;
enum class Style { c8, c9 };
struct Speech { NSString *heading=nil; NSString *transcript=nil; double seconds=0; NSData *waveform=nil; };
// Find exactly one serialized controller under a host-owned GameObject,
// including inactive children. No global search and no additive scene loads.
P findDonor(Runtime&, P donorRoot, Style);
// Inputs are live Unity objects except row (a plain managed SongSelectorItem).
// C8: disable Chapter8SelectMusicControl BEFORE first activation (its OnDisable writes saves).
// Supply an active root enclosing both controller and canvas, never the stock scene.
// One disposable donor per visit. Never reuse its delayed animation callbacks.
// Coordinator owns input: it routes slot changes through update(), accepts
// Start only via the checked OS scene launch, and calls close before unload.
// C9 builds stock addressable keys internally. For a PM/ cover pass the live
// Unity Sprite resolved for this exact selection, or a row whose cover loader
// has already settled on its exact coverAssetCode. Otherwise open/update fails.
uint64_t open(Runtime&, Style, P donorRoot, P row, int slot, const Speech& = {}, bool narrow=false, P coverSprite=nullptr, NSDictionary *presentation=nil, unsigned lockedSlots=0);
bool update(Runtime&, uint64_t visit, P row, int slot, P coverSprite=nullptr, NSDictionary *presentation=nil, unsigned lockedSlots=0);
// Presentation is copied at open/update; nil resets all overrides. No SongInfo writes.
// title/composer/charter: {mode:normal|custom|scramble,text?,characters?,interval?}.
// coverPath: local image path (takes precedence over coverSprite); optional coverData:
// prevalidated NSData (<=32 MiB) avoids main-thread file I/O. Same path is immutable
// within a visit and reuses one texture/sprite. difficultyText: name AND number string;
// showAT:false hides the panel AT LevelInfo only; the host filters its own choices.
// lockedSlots replaces only visible, unavailable grade numbers with private lock images.
// C9 has no serialized charter label.
// Call after native animation updates on the main thread (e.g. at 30 Hz).
// The two-argument overload supplies std::chrono::steady_clock seconds.
// First tick anchors the clock; invalid/stale/backwards ticks return false.
// A successful update resets text cadence but retains the visit clock.
bool tick(Runtime&, uint64_t visit);
bool tick(Runtime&, uint64_t visit, double elapsedSeconds);
void close(Runtime&, uint64_t visit);
}

#pragma once
#include "PMNativeOSRows.hpp"
#include <cstdint>
namespace pmextrasong {
// Unity main thread, inside the map's final ArmPlay callback, after verifying
// exact.info == its info argument. Zero rejects the launch. chapterDir is the
// installed chapter asset directory. Pass the basename from the validated PMOSArtPath. PNG is a cropped title;
// PMA is a square authored canvas. Duration is finite and in (0,600].
uint64_t arm(pmbridge::Runtime&, const pmnativeosrows::Start &exact,
             NSString *chapterDir, NSString *bannerBasename, bool preview,
             double triggerSeconds = 0.0, double bannerDuration = 5.1);
// Only cancels the caller's as-yet-unclaimed ticket.
void cancel(pmbridge::Runtime&, uint64_t ticket);
}

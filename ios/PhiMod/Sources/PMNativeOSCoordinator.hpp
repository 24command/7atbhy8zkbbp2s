#pragma once
#import "PMStorySequence.h"
namespace pmbridge { struct Runtime; }
namespace pmnativecoordinator {
// Called after the existing chapter-start automatic story/checkpoint routing.
void chapterMenu(pmbridge::Runtime&, void *visibleMenuOrNull);
bool chapterPlay(pmbridge::Runtime&, void *button, void (^originalPress)(void));
bool chapterPointer(pmbridge::Runtime&,void *button,void *event,void (^originalPress)(void));
void chapterSingle(pmbridge::Runtime&, int incomingHandle);
void chapterExitSingle(pmbridge::Runtime&, int incomingHandle);
void chapterReady(pmbridge::Runtime&, void *chapterSelector, bool automaticallyRouted);
// Observe only an owned visible list, before accepted NormalStart detaches it.
void normalStart(pmbridge::Runtime&, void *selector);
void selectorLoaded(pmbridge::Runtime&, int handle, NSString *chapter);
void abortSelectorEntry(pmbridge::Runtime&);
// Confirmed ordinary chapter entry, not a hidden story/course waypoint.
void ordinaryChapter(NSString *chapter);
void ready(pmbridge::Runtime&, void *selector, NSString *chapter);
void selectorFrame(pmbridge::Runtime&, void *selector);
void detach(pmbridge::Runtime&);
bool press(pmbridge::Runtime&, void *button);
bool pointerClick(pmbridge::Runtime&, void *button, void *pointerEvent);
void sceneUnloaded(pmbridge::Runtime&, int handle, bool owned);
bool transitioning();
bool transitionCoverActive();
// Hidden return-selector preparation; consumes Update only for this owned handoff.
bool ownsMenuSelector(pmbridge::Runtime&,void *selector);
bool stageSelector(pmbridge::Runtime&,void *selector,void (^nativeUpdate)(void));
}

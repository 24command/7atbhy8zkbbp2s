#include "../PhiMod/Sources/PMNativeOSNavigation.hpp"
#include <cassert>
int main(){
 pmnativeosnavigation::Visit v;
 assert(!v.expectsPreviewReturn("chapter"));v.presentedOS("chapter");
 v.expectPreviewReturn("chapter");assert(v.expectsPreviewReturn("chapter")&&!v.expectsPreviewReturn("other"));
 v.chapterReady(6,"Assets/Phigros2/ChapterSelector/ChapterSelector.unity",true,true);
 assert(v.expectsPreviewReturn("chapter")); // Hidden waypoint retains return intent.
 v.presentedList("chapter",true,true,true);assert(v.expectsPreviewReturn("chapter"));
 v.previewReturnShown("other");assert(v.expectsPreviewReturn("chapter"));
 v.previewReturnShown("chapter");assert(!v.expectsPreviewReturn("chapter"));
 v.expectPreviewReturn("chapter");v.chapter("other");assert(!v.expectsPreviewReturn("chapter"));
 v.expectPreviewReturn("chapter");v.chapterReady(6,"Assets/Phigros2/ChapterSelector/ChapterSelector.unity",true,false);
 assert(!v.expectsPreviewReturn("chapter"));
}

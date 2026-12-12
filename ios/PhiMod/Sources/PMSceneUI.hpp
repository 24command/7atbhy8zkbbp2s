#pragma once
#include "PMIL2CPP.hpp"
namespace pmscene {
void selectorFrame(pmbridge::Runtime&,void*);
void closeSongSearch();
void searchFrame(pmbridge::Runtime&,void*);
void selectorOff(pmbridge::Runtime&);
bool settingsPreviewSuspended(pmbridge::Runtime&,void*);
void settingsFrame(pmbridge::Runtime&,void*);
void settingsLeave(pmbridge::Runtime&,const char* reason="external");
bool settingsTabRequest(pmbridge::Runtime&,void* owner,int index);
bool press(pmbridge::Runtime&,void*);
bool ownsButton(void*);
void resultRecovery(pmbridge::Runtime&,void*,const std::string&);
void clearRecovery(pmbridge::Runtime&);
}

#pragma once
#include <cmath>
#include <cstdint>
namespace pmnativeblackplay {
// A scene-arrival event alone is never chart readiness. The host supplies all
// owned resource gates after native initialization. No input/audio before Done.
struct Readiness {bool scene=false, chart=false, audio=false, visuals=false, features=false;};
enum class Phase {Closing,Loading,Revealing,Done,Failed};
struct Gate {
 Phase phase=Phase::Closing;
 bool covered=false,loadIssued=false,revealIssued=false,waitReady=true,loadCovered=true;
 bool cover(){if(phase!=Phase::Closing&&phase!=Phase::Loading)return false;covered=true;return true;}
 bool load(){if(loadIssued||phase==Phase::Failed||phase==Phase::Done||(loadCovered&&!covered))return false;loadIssued=true;phase=Phase::Loading;return true;}
 bool ready(Readiness r){
  if(phase!=Phase::Loading||!covered||!r.scene||revealIssued)return false;
  if(waitReady&&!(r.chart&&r.audio&&r.visuals&&r.features))return false;
  revealIssued=true;phase=Phase::Revealing;return true;
 }
 bool finish(){if(phase!=Phase::Revealing)return false;phase=Phase::Done;return true;}
 bool fail(){if(phase==Phase::Failed||phase==Phase::Done)return false;phase=Phase::Failed;return true;}
 bool hold()const{return loadIssued&&phase!=Phase::Done;}
};
}
#ifdef __OBJC__
#import <Foundation/Foundation.h>
namespace pmbridge {struct Runtime;}
namespace pmnativeblackplay {
using Arm=bool (^)(pmbridge::Runtime&,void *info);
using Finished=void (^)(bool routed);
// Accept only from the live native OS scene. prefab is its existing CutOut.
bool begin(pmbridge::Runtime&,void *prefab,void *info,bool loadCovered,bool waitReady,Arm,Finished);
void levelAwake(pmbridge::Runtime&,void *level);
void levelInformationReady(pmbridge::Runtime&,void *level);
void levelDestroyed(pmbridge::Runtime&,void *level);
bool blockProgress(pmbridge::Runtime&,void *progress);
bool blockJudge(pmbridge::Runtime&,void *judge);
bool blockNotes(pmbridge::Runtime&,void *notes);
void sceneLoaded(pmbridge::Runtime&,int scene,int mode);
bool active();
}
#endif

#pragma once
#include <cmath>
#include <cstdint>
#include <stdexcept>
namespace pmnativeblackplay {
// Scene is a managed value type, not System.Int32 even though both are four
// bytes. Keep the checked Runtime ABI and reject other boxed value types.
struct SceneValue { int32_t handle; };
static_assert(sizeof(SceneValue)==4,"stock Unity Scene handle ABI");
template<class Runtime> int sceneHandle(Runtime &r,void *boxed){
 if(!boxed || r.object_get_class(boxed)!=r.type("UnityEngine.SceneManagement","Scene"))
  throw std::runtime_error("Black play: unexpected Unity Scene value");
 return r.template unbox<SceneValue>(boxed).handle;
}
// A scene-arrival event alone is never chart readiness. The host supplies all
// owned resource gates after native initialization. No input/audio before Done.
struct Readiness {bool scene=false, chart=false, audio=false, visuals=false, features=false;};
enum class Phase {Closing,AwaitingMovieCover,PlayingMovie,MovieComplete,Loading,Revealing,Done,Failed};
struct Gate {
 Phase phase;
 bool covered=false,loadIssued=false,revealIssued=false,waitReady,loadCovered;
 explicit Gate(bool coveredLoad=true,bool fullReadiness=true,bool movie=false)
  :phase(movie?Phase::AwaitingMovieCover:Phase::Closing),waitReady(movie||fullReadiness),loadCovered(movie||coveredLoad){}
 bool cover(){
  if(phase!=Phase::Closing&&phase!=Phase::AwaitingMovieCover&&phase!=Phase::Loading)return false;
  covered=true;return true;
 }
 bool startMovie(){
  if(!covered||phase!=Phase::AwaitingMovieCover)return false;
  phase=Phase::PlayingMovie;return true;
 }
 bool endMovie(bool completed){
  if(phase!=Phase::PlayingMovie)return false;
  phase=completed?Phase::MovieComplete:Phase::Failed;return true;
 }
 bool load(){
  if((phase!=Phase::Closing&&phase!=Phase::MovieComplete)||(loadCovered&&!covered))return false;
  loadIssued=true;phase=Phase::Loading;return true;
 }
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
// info is the actual chart. A non-nil resolved chapter movie path requires
// successful playback (or an explicitly permitted Skip) under cover before Arm revalidates info.
// Movie launches always load covered and wait for every readiness gate.
bool begin(pmbridge::Runtime&,void *prefab,void *info,bool loadCovered,bool waitReady,Arm,Finished,
           NSString *coveredMoviePath=nil,bool movieSkippable=false);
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

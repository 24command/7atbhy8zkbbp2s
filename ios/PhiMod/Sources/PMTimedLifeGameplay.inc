// Main thread only. NativeHost supplies the same rooted scene/component checks,
// chart freeze and DSP resume as the story interruption, without its terminal UI.
namespace timedlife {
using Host=songinterruption::NativeHost;
using Entry=songinterruption::Entry;
enum class Phase { idle,armed,holding,course,recovering };
Phase phase=Phase::idle;
Host::Owner owner{};
Host::Snapshot saved{};
phimod::LifeCounter counter{};
std::array<float,4> delta{};
double threshold=0;
auto &host=songinterruption::nativeHost;
phimod::judge::PatchState *patch=nullptr;
P modeField=nullptr;
P pc(){return Host::object(owner,Host::Progress);}

// Cached metadata for the three static timing fields. The scoped write only
// spans this owner's native judge/note callback, including inlined note paths.
struct WindowFields {
 P field[3]{};
 using Values=std::array<float,3>;
 Values read() const {Values v;for(int i=0;i<3;++i)R().field_static_get_value(field[i],&v[i]);return v;}
 void write(Values v) const {for(int i=0;i<3;++i)R().field_static_set_value(field[i],&v[i]);}
 void resolve(Runtime&r,P judge){
  const char* names[]={"PerfectTimeRange","GoodTimeRange","BadTimeRange"};
  for(int i=0;i<3;++i)field[i]=r.field(judge,names[i],"System.Single",true);
 }
} fields;
WindowFields::Values courseWindows{};
struct JudgeScope {
 WindowFields::Values previous{};
 bool active=false;
 JudgeScope(Entry entry,P object){
  if(phase!=Phase::course || !host.matches(owner,entry,object))return;
  previous=fields.read();fields.write(courseWindows);active=true;
 }
 ~JudgeScope(){if(active)fields.write(previous);}
};

// 4.0.4 ProgressControl.Update, 0x159355c..0x15936ac: the stock course
// branch updates its ten-frame history and writes all three windows. With
// chartLoaded/levelOver/isPlaying false and _overTime below 3.5 it then
// returns without running the chart, audio or result paths. Use this isolated
// pass so nested result callbacks never observe a course-mode ProgressControl.
void sampleCourse(P progress,P mi){
 auto&r=R();P info=Host::object(owner,Host::Info);
 if(r.get<bool>(info,"levelOver") || !(r.get<float>(progress,"_overTime")<3.5f) ||
    r.get<bool>(progress,"_inChallengeMode"))throw std::runtime_error("Course sampler outside active level");
 P history=r.get<P>(progress,"_lastFrameTimes");
 if(!history || r.array_length(history)!=10)throw std::runtime_error("Stock course history unavailable");
 struct BorrowBool {
  Runtime &r;P object,field;bool old=false;
  BorrowBool(Runtime&r,P obj,const char*name,bool v):r(r),object(obj),field(r.field(r.object_get_class(obj),name,"System.Boolean",false)){
   r.field_get_value(object,field,&old);r.field_set_value(object,field,&v);
  }
  ~BorrowBool(){r.field_set_value(object,field,&old);}
 } loaded(r,info,"chartLoaded",false),playing(r,progress,"isPlaying",false),leave(r,progress,"leave",false),course(r,progress,"_inChallengeMode",true);
 struct Restore {
  Runtime&r;P mode;bool oldMode;WindowFields::Values original;
  phimod::judge::PatchState *patch,oldPatch;
  ~Restore(){fields.write(original);r.field_static_set_value(mode,&oldMode);if(patch)*patch=oldPatch;}
 } restore{r,modeField,false,fields.read(),patch,patch?*patch:phimod::judge::PatchState{}};
 r.field_static_get_value(modeField,&restore.oldMode);
 if(patch)patch->enabled=0;
 orig<VoidFn>(h::progressUpdate)(progress,mi);
 auto v=fields.read();bool stockCourse=false;r.field_static_get_value(modeField,&stockCourse);
 if(!stockCourse || !phimod::judge::valid({v[0],v[1],v[2]}))throw std::runtime_error("Stock course windows unavailable");
 courseWindows=v;
}
void discard(){
 pmhp::endPhaseCounter(R());host.release(owner);owner={};saved={};phase=Phase::idle;
}
void release(){
 if(phase==Phase::idle)return;
 if((phase==Phase::holding || phase==Phase::recovering) && host.live(owner)){
  try{host.resume(owner,saved);}catch(const std::exception&e){diagf("Timed HP restoring audio: %s",e.what());phase=Phase::recovering;return;}
 }
 discard();
}
// A late callback may clean up its own roots, never the successor's run.
void abandonOwner(){
 const bool bound=doorProgress && doorProgress==pc();
 release();
 if(bound)abandonBoundDoor();
}
void begin(P level,P progress,double at,float hp,const std::array<float,4>& rates){
 try{
  host.keep(owner,Host::Level,level);host.keep(owner,Host::Progress,progress);owner.scene=host.levelScene(level);
  if(!host.live(owner))throw std::runtime_error("Timed HP scene mismatch");
  auto&r=R();P jc=r.klass("JudgeControl");fields.resolve(r,jc);
  modeField=r.field(jc,"InChallengeMode","System.Boolean",true);patch=r.judgePatch(false);
  threshold=at;counter.target=hp;delta=rates;
  phase=Phase::armed;
 }catch(const std::exception&e){diagf("Timed HP bind: %s",e.what());discard();abandonBoundDoor();}
}
void unload(int scene){
 if(phase==Phase::idle || owner.scene!=scene)return;
 const bool bound=doorProgress && doorProgress==pc();
 discard(); // The unloaded scene cannot be resumed.
 if(bound)abandonBoundDoor();
}
bool tick(Entry entry,P object,P mi,bool after=false){
 if(phase==Phase::idle)return false;
 if(entry!=Entry::Progress && (phase==Phase::armed || phase==Phase::course))return false;
 if(!host.matches(owner,entry,object))return false;
 try{
  if(phase==Phase::recovering){release();return phase!=Phase::idle;}
  if(phase==Phase::course && after)return false;
  if(phase==Phase::armed && !(host.time(owner)>=threshold))return false;
  P progress=pc();
  if(!attempt || doorProgress!=progress || !host.live(owner)){abandonOwner();return false;}
  P info=R().get<P>(progress,"levelInformation");
  if(broken || levelOverStarted || attempt->trackLost() || R().get<bool>(progress,"levelBreak") || (info && R().get<bool>(info,"levelOver"))){
   // A valid audio end has already switched and must still settle normally.
   if(phase==Phase::holding){discard();abandonBoundDoor();}
   else release();
   return false;
  }
  if(phase==Phase::course){sampleCourse(progress,mi);return false;}
  if(phase==Phase::armed){
   if(!host.eligible(owner))return false;
   host.capture(owner,saved);phase=Phase::holding;
   host.pause(owner);host.hold(owner,saved);
   counter.before=attempt->hp();counter.start=songinterruption::visualNow();
   pmhp::phaseCounter(R(),counter.before,0,counter.width(counter.start,attempt->options().hpMax));
   diagf("Timed HP pause song=%.6f clip=%.6f hp=%g target=%g",saved.now,saved.clipTime,counter.before,counter.target);
   return true;
  }
  if(entry!=Entry::Progress)return true;
  host.repauseIfPlaying(owner);host.hold(owner,saved);
  double now=songinterruption::visualNow();pmhp::phaseCounter(R(),counter.value(now),counter.center(now),counter.width(now,attempt->options().hpMax));
  if(!counter.done(now))return true;
  sampleCourse(progress,mi);
  const auto previous=attempt->options();
  try{
   pmhp::changeLifeCap(R(),counter.target);attempt->changeLifePhase(counter.target,delta);
   host.resume(owner,saved);
  }catch(...){
   attempt->changeLifePhase(previous.hpMax,previous.hpDelta);attempt->seedTrackHP(counter.before);
   pmhp::changeLifeCap(R(),previous.hpMax);pmhp::frame(R(),counter.before);throw;
  }
  phase=Phase::course;PMDoorTimedProfileApplied();pmhp::endPhaseCounter(R());
  diagf("Timed HP resumed song=%.6f hp=%g course P/G/B=%.6f/%.6f/%.6f",saved.now,attempt->hp(),courseWindows[0],courseWindows[1],courseWindows[2]);
  return true;
 }catch(const std::exception&e){diagf("Timed HP abandoned: %s",e.what());abandonOwner();return phase==Phase::recovering;}
}
} // namespace timedlife

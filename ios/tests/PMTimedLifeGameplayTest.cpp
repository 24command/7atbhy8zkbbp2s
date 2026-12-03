// Compile the production phase controller with a fake Unity bridge. The binary
// probe tests the stock routine separately; this harness observes its boundaries.
#include "../PhiMod/Core/PMGameplayCore.hpp"
#include "../PhiMod/Core/PMTimedLife.hpp"
#include "../PhiMod/Core/PMJudgeCore.hpp"
#include <cassert>
#include <cstring>
#include <memory>
#include <string>
using P=void*;
static int objects[8];
P level=&objects[0],clockObject=&objects[1],info=&objects[2],judge=&objects[3],audio=&objects[4],notes=&objects[5],other=&objects[6];
struct Runtime {
 bool playing=true,loaded=true,leave=false,nativeCourse=false,staticCourse=false,over=false,exiting=false;
 float overTime=0,w[3]={.08f,.16f,.22f};
 phimod::judge::PatchState patch{};
 P field(P,const char* name,const char*,bool){return const_cast<char*>(name);}
 P klass(const char*){return judge;} P object_get_class(P p){return p;}
 phimod::judge::PatchState* judgePatch(bool){return &patch;}
 P value(const char*k){
  if(!strcmp(k,"InChallengeMode"))return &staticCourse;
  if(!strcmp(k,"chartLoaded"))return &loaded;
  if(!strcmp(k,"levelOver"))return &over;
  if(!strcmp(k,"levelBreak"))return &exiting;
  if(!strcmp(k,"_overTime"))return &overTime;
  if(!strcmp(k,"isPlaying"))return &playing;
  if(!strcmp(k,"leave"))return &leave;
  if(!strcmp(k,"_inChallengeMode"))return &nativeCourse;
  if(!strcmp(k,"PerfectTimeRange"))return w;
  if(!strcmp(k,"GoodTimeRange"))return w+1;
  assert(!strcmp(k,"BadTimeRange"));return w+2;
 }
 template<class T>T get(P,const char*k){if constexpr(std::is_same_v<T,P>)return info;else return *static_cast<T*>(value(k));}
 void field_get_value(P,P f,P out){*static_cast<bool*>(out)=*static_cast<bool*>(value((char*)f));}
 void field_set_value(P,P f,P in){*static_cast<bool*>(value((char*)f))=*static_cast<bool*>(in);}
 void field_static_get_value(P f,P out){memcpy(out,value((char*)f),!strcmp((char*)f,"InChallengeMode")?sizeof(bool):sizeof(float));}
 void field_static_set_value(P f,P in){memcpy(value((char*)f),in,!strcmp((char*)f,"InChallengeMode")?sizeof(bool):sizeof(float));}
 size_t array_length(P){return 10;}
} runtime;
Runtime&R(){return runtime;}
namespace h{enum Index{progressUpdate};}
using VoidFn=void(*)(P,P);
int samples=0,applied=0;bool broken=false,levelOverStarted=false,failSample=false;
void stock(P p,P){
 auto&r=R();assert(p==clockObject && !r.playing && !r.loaded && !r.leave && r.nativeCourse && !r.patch.enabled);
 ++samples;r.staticCourse=true;r.patch.engineBad=1;r.w[0]=.05f;r.w[1]=.10f;r.w[2]=failSample?0:.15f;
}
template<class T>T orig(h::Index){return stock;}
void diagf(const char*,...){}
P doorProgress=nullptr;
void abandonBoundDoor();
void PMDoorTimedProfileApplied(){++applied;}
std::unique_ptr<phimod::Session> attempt;
namespace pmhp {
 float display=-1,cap=0;
 float center=0,width=0;void phaseCounter(Runtime&,float x,float y,float z){display=x;center=y;width=z;}void endPhaseCounter(Runtime&){display=-1;}
 void changeLifeCap(Runtime&,float value){cap=value;}void frame(Runtime&,float){}
}
namespace songinterruption {
 enum class Entry{Progress,Judge,Audio,Notes};
 double wall=0;double visualNow(){return wall;}
 struct NativeHost {
  enum Root{Level,Progress,Info}; struct Owner{P roots[3]{};int scene=0;};struct Snapshot{double now,clipTime;};
  int paused=0,resumed=0;double song=0,cursor=0;bool valid=true,active=true,failResume=false;
  static P object(const Owner&o,Root r){return o.roots[r];}
  static void keep(Owner&o,Root r,P p){o.roots[r]=p;}int levelScene(P){return 77;}
  bool live(const Owner&){return valid;}void release(Owner&o){o={};}
  bool matches(const Owner&o,Entry e,P p){return p==(e==Entry::Progress?object(o,Progress):e==Entry::Judge?judge:e==Entry::Audio?audio:notes);}
  double time(const Owner&){return song;}bool eligible(const Owner&){return active;}
  void capture(Owner&o,Snapshot&s){o.roots[Info]=info;s={song,cursor};}
  void pause(const Owner&){++paused;}void repauseIfPlaying(const Owner&){}
  void hold(const Owner&,const Snapshot&s){song=s.now;R().playing=false;}
  void resume(const Owner&,const Snapshot&s){if(failResume)throw std::runtime_error("resume");++resumed;song=s.now;cursor=s.clipTime;R().playing=true;}
 } nativeHost;
}
#include "../PhiMod/Sources/PMTimedLifeGameplay.inc"
void abandonBoundDoor(){timedlife::release();doorProgress=nullptr;}
using E=songinterruption::Entry;
auto& fake=songinterruption::nativeHost;
bool progressTick(){return timedlife::tick(E::Progress,clockObject,nullptr);}
void start(int hp,int target,std::array<float,4> d){
 fake={};runtime={};runtime.patch.enabled=1;runtime.patch.engineBad=.22f;doorProgress=clockObject;applied=samples=0;
 attempt=std::make_unique<phimod::Session>();attempt->setCoverage({true,true,true,true,true,true,true});
 phimod::Options o;o.hpEnabled=true;o.hpMax=float(hp);o.hpDelta={0,0,-1,-2};attempt->request(o);assert(attempt->begin({.08f,.16f,.22f}));
 for(int i=1;i<=5;++i)attempt->registerNote({float(i),float(i),0,1});
 timedlife::begin(level,clockObject,159,float(target),d);
}
int main(){
 const int init[]={1,5,10,30,30,30,50,100,100,999},target[]={100,300,500,500,500,500,600,700,999,999};
 for(int i=0;i<10;++i){
  std::array<float,4> d={0,-1,i==0?-10.f:i<7?-5.f:-3.f,i==0?-20.f:i<7?-10.f:-5.f};
  start(init[i],target[i],d);attempt->excludeRecords();
  fake.song=158.99;assert(!progressTick() && samples==0 && attempt->hp()==init[i]);
  assert(attempt->observe(1,0,phimod::Rating::Good) && attempt->hp()==init[i]);
  fake.song=159.012;fake.cursor=159.043;fake.active=false;assert(!progressTick());fake.active=true;
  assert(!timedlife::tick(E::Progress,other,nullptr));songinterruption::wall=1;
  assert(progressTick() && fake.paused==1 && pmhp::display==init[i]);
  for(auto e:{E::Audio,E::Notes,E::Judge}){
   assert(!timedlife::tick(e,other,nullptr));assert(timedlife::tick(e,e==E::Audio?audio:e==E::Notes?notes:judge,nullptr));
  }
  songinterruption::wall=1.25;assert(progressTick() && pmhp::center==1 && pmhp::display==init[i]);
  float rebased=pmhp::width; songinterruption::wall=1.55;assert(progressTick() && attempt->hp()==init[i]);
  if(init[i]!=target[i])assert(pmhp::display>init[i] && pmhp::display<target[i] && pmhp::width>rebased && pmhp::width<1);
  songinterruption::wall=2.01;assert(progressTick() && pmhp::display==target[i] && !fake.resumed);
  songinterruption::wall=2.2;assert(progressTick() && pmhp::center<1 && pmhp::center>0 && pmhp::width==1 && !fake.resumed);
  songinterruption::wall=2.4;assert(progressTick() && fake.resumed==1 && fake.song==159.012 && fake.cursor==159.043);
  assert(applied==1 && pmhp::display<0 && pmhp::cap==target[i] && attempt->hp()==target[i] && samples==1);
  assert(!progressTick() && samples==2 && fake.paused==1 && runtime.patch.enabled==1 && runtime.patch.engineBad==.22f);
  assert(runtime.w[0]==.08f && !runtime.staticCourse && !runtime.nativeCourse && runtime.playing && runtime.loaded);
  {timedlife::JudgeScope wrong(E::Judge,other);assert(runtime.w[0]==.08f);}
  {timedlife::JudgeScope right(E::Notes,notes);assert(runtime.w[0]==.05f && runtime.w[2]==.15f);}
  assert(runtime.w[0]==.08f && attempt->excluded() && !attempt->observe(1,0,phimod::Rating::Bad));
  float life=float(target[i]);for(int j=0;j<4;++j){assert(attempt->observe(float(j+2),0,static_cast<phimod::Rating>(j)));life+=d[j];assert(attempt->hp()==life);}
  timedlife::unload(3);assert(timedlife::phase==timedlife::Phase::course);timedlife::unload(77);assert(!doorProgress);
 }
 start(999,100,{0,-1,-5,-10});fake.song=159;assert(progressTick());songinterruption::wall+=.35;assert(progressTick() && pmhp::display<999 && pmhp::display>100);
 failSample=true;songinterruption::wall+=1;assert(!progressTick() && !doorProgress && !applied && fake.resumed==1);failSample=false;
 assert(runtime.w[2]==.22f && runtime.patch.enabled && !runtime.nativeCourse && runtime.playing);
 start(1,100,{0,-1,-10,-20});fake.song=159;assert(progressTick());fake.valid=false;assert(!progressTick() && !doorProgress && !fake.resumed);
 start(1,100,{0,-1,-10,-20});fake.song=159;assert(progressTick());fake.failResume=true;songinterruption::wall+=1.4;
 assert(progressTick() && timedlife::phase==timedlife::Phase::recovering && !doorProgress && !applied);
 assert(attempt->hp()==1 && attempt->options().hpMax==1 && pmhp::cap==1);
 fake.failResume=false;assert(!progressTick() && fake.resumed==1 && pmhp::display<0);
 start(1,100,{0,-1,-10,-20});doorProgress=other;timedlife::unload(77);assert(doorProgress==other);
 puts("Timed HP: ten profiles, countdown frames, exact owner, stock scope, isolation and recovery passed");
}

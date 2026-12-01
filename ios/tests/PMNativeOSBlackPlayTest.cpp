#include "../PhiMod/Sources/PMNativeOSBlackPlay.hpp"
#include <cassert>
#include <cstdio>
#include <cstddef>
#include <type_traits>
#include <cstring>
#include <initializer_list>
using namespace pmnativeblackplay;
// Simulate the bridge's strict primitive/type-size contract. The previous
// unbox<int>(Scene) must fail, while production sceneHandle keeps the checks.
struct Box { int type; std::size_t bytes; int32_t value; };
struct SceneRuntime {
 void *type(const char *space,const char *name){assert(!strcmp(space,"UnityEngine.SceneManagement")&&!strcmp(name,"Scene"));return (void*)1;}
 void *object_get_class(void *box){return reinterpret_cast<void*>(static_cast<intptr_t>(static_cast<Box*>(box)->type));}
 template<class T> T unbox(void *box){
  auto &b=*static_cast<Box*>(box);
  if(b.bytes!=sizeof(T))throw std::runtime_error("Value size contract mismatch");
  if(std::is_same<T,int>::value&&b.type!=2)throw std::runtime_error("Primitive type contract mismatch");
  T out{};memcpy(&out,&b.value,sizeof(T));return out;
 }
};
static void testCoveredMovie(){
 const Readiness all{true,true,true,true,true};
 // Even opt-out load/readiness flags cannot bypass the movie contract.
 Gate movie(false,false,true);
 assert(!movie.startMovie()&&!movie.endMovie(true)&&!movie.load());
 assert(movie.cover()&&!movie.load()&&movie.startMovie());
 assert(!movie.cover()&&!movie.startMovie()&&!movie.load()&&!movie.ready(all));
 assert(movie.endMovie(true)&&!movie.endMovie(true)&&!movie.ready(all));
 assert(movie.load()&&!movie.load()&&movie.hold());
 for(int bits=0;bits<31;++bits){
  assert(!movie.ready({bool(bits&1),bool(bits&2),bool(bits&4),bool(bits&8),bool(bits&16)}));
 }
 assert(movie.ready(all)&&movie.hold()&&movie.finish()&&!movie.hold());

 for(bool abortedByCut:{false,true}){
  Gate failed(true,true,true);
  assert(failed.cover()&&failed.startMovie());
  assert(abortedByCut?failed.fail():failed.endMovie(false));
  assert(!failed.endMovie(true)&&!failed.load()&&!failed.ready(all)&&!failed.finish());
 }
 Gate ordinary;
 assert(ordinary.cover()&&!ordinary.startMovie()&&ordinary.load());
}
int main(){
 testCoveredMovie();
 SceneRuntime runtime;Box scene{1,4,123},integer{2,4,123},wrongSize{1,8,123};
 bool rejected=false;try{runtime.unbox<int>(&scene);}catch(const std::runtime_error&){rejected=true;}assert(rejected);
 assert(sceneHandle(runtime,&scene)==123);
 for(void *invalid:std::initializer_list<void*>{nullptr,&integer,&wrongSize}){rejected=false;try{sceneHandle(runtime,invalid);}catch(const std::runtime_error&){rejected=true;}assert(rejected);}

 Gate g;assert(!g.load()&&!g.hold());assert(g.cover()&&g.load()&&!g.load()&&g.hold());
 for(int bits=0;bits<31;++bits){Readiness r{bool(bits&1),bool(bits&2),bool(bits&4),bool(bits&8),bool(bits&16)};assert(!g.ready(r));}
 assert(g.ready({true,true,true,true,true})&&g.hold());assert(!g.ready({true,true,true,true,true}));assert(g.finish()&&!g.hold()&&!g.finish());
 Gate early;early.loadCovered=false;assert(early.load());assert(!early.ready({true,true,true,true,true}));assert(early.cover());assert(early.ready({true,true,true,true,true}));
 Gate noWait;noWait.waitReady=false;assert(noWait.cover()&&noWait.load());assert(!noWait.ready({}));assert(noWait.ready({true,false,false,false,false}));
 for(int phase=0;phase<3;++phase){Gate f;if(phase>0){assert(f.cover());assert(f.load());}if(phase>1)assert(f.ready({true,true,true,true,true}));assert(f.fail());assert(!f.finish()&&!f.load()&&!f.ready({true,true,true,true,true}));}
 puts("Black launch: covered-only load, full resource readiness, once reveal and failure gates passed");
}

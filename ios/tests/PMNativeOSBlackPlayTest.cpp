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
int main(){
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

#include "../PhiMod/Sources/PMNativeOSBlackPlay.hpp"
#include <cassert>
#include <cstdio>
using namespace pmnativeblackplay;
int main(){
 Gate g;assert(!g.load()&&!g.hold());assert(g.cover()&&g.load()&&!g.load()&&g.hold());
 for(int bits=0;bits<31;++bits){Readiness r{bool(bits&1),bool(bits&2),bool(bits&4),bool(bits&8),bool(bits&16)};assert(!g.ready(r));}
 assert(g.ready({true,true,true,true,true})&&g.hold());assert(!g.ready({true,true,true,true,true}));assert(g.finish()&&!g.hold()&&!g.finish());
 Gate early;early.loadCovered=false;assert(early.load());assert(!early.ready({true,true,true,true,true}));assert(early.cover());assert(early.ready({true,true,true,true,true}));
 Gate noWait;noWait.waitReady=false;assert(noWait.cover()&&noWait.load());assert(!noWait.ready({}));assert(noWait.ready({true,false,false,false,false}));
 for(int phase=0;phase<3;++phase){Gate f;if(phase>0){assert(f.cover());assert(f.load());}if(phase>1)assert(f.ready({true,true,true,true,true}));assert(f.fail());assert(!f.finish()&&!f.load()&&!f.ready({true,true,true,true,true}));}
 puts("Black launch: covered-only load, full resource readiness, once reveal and failure gates passed");
}

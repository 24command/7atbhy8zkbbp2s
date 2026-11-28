#include "../PhiMod/Core/PMGameplayCore.hpp"
#include <cassert>
#include <cstdio>
int main(){
 phimod::Session s;phimod::Options o;o.hpEnabled=true;o.hpMax=10;o.hpDelta={0,-1,-1,-1};
 s.setCoverage({true,true,true,true,true,true,true});s.request(o);assert(s.begin({}));
 assert(s.allowRecordWrite());s.excludeRecords();assert(!s.allowRecordWrite()&&s.shouldApplyGameplay());
 s.registerNote({1,1,0,1});assert(s.observe(1,0,phimod::Rating::Good));assert(s.hp()==9);
 assert(!s.observe(1,0,phimod::Rating::Miss)&&s.hp()==9);
 s.request(o);assert(s.sync()&&!s.allowRecordWrite());s.restartSegment();assert(!s.allowRecordWrite());
 s.result();assert(!s.allowRecordWrite());s.finishResult();assert(s.allowRecordWrite());
 s.request(o);assert(s.begin({})&&s.allowRecordWrite());
 puts("Preview save latch preserves HP/judgment and clears only after result completion");
}

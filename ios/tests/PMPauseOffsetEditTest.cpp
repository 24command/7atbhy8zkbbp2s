#include "../PhiMod/Sources/PMPauseOffsetEdit.hpp"
#include "../PhiMod/Sources/PMPauseOffsetInput.hpp"
#include <cassert>
#include <limits>
#include <vector>
using pmpauseoffset::Edit;
int main() {
    // Donor components outlive a runtime rebind. No duplicate AddComponent,
    // including a partial previous setup; never toggle a foreign EventSystem.
    int local[2]={0,0}, adds=0; bool enabled[2]={false,false};
    auto open=[&](int current){ pmpauseoffset::configureInput(current,
        [&](bool input){return local[input];},
        [&](bool input){assert(!local[input]); ++adds; return local[input]=1+int(input);},
        [&](int id,bool on){assert(id==1 || id==2); enabled[id-1]=on;}); };
    open(99); assert(adds==0);
    local[0]=1; open(0); assert(adds==1 && enabled[0] && enabled[1]);
    open(99); assert(adds==1 && !enabled[0] && !enabled[1]);
    open(0); open(1); assert(adds==1 && enabled[0] && enabled[1]);
    local[0]=local[1]=0; open(0); open(0); assert(adds==3);
    Edit a(-12); std::vector<int> saved;
    auto write=[&](int v){ saved.push_back(v); return true; };
    // Thousands of unchanged frames: zero preference writes, even on close.
    for(int i=0;i<600;++i){ assert(!a.sample(-12,i)); a.flush(i,false,write); }
    a.flush(600,true,write); assert(saved.empty());
    // Continuous drag uses in-memory rounded values / no disk per frame.
    for(int n=1;n<=100;++n){ assert(a.sample(n,n*.01)); a.flush(n*.01,false,write); }
    assert(saved.empty()); a.flush(1.36,false,write); a.flush(2.,true,write);
    assert(saved==std::vector<int>{100});
    // Last drag and immediate resume/retry/exit must not wait for quiet time.
    assert(a.sample(-999,3)); a.flush(3,true,write); assert(saved.back()==-500);
    assert(!a.sample(a.value-1,4)); // minus at the lower endpoint
    assert(!a.sample(std::numeric_limits<float>::quiet_NaN(),4));
    assert(a.sample(a.value+1,5)); assert(a.value==-499);
    assert(a.sample(999,6)); assert(a.value==500 && !a.sample(a.value+1,7));
    assert(a.sample(a.value-1,7)); assert(a.value==499);
    assert(a.sample(-499.5f,7)); assert(a.value==-500);
    assert(a.sample(499.5f,7)); assert(a.value==500);
    assert(a.sample(0,8)); a.flush(8,true,write); assert(saved.back()==0);
    // A failed write can have mutated the process preferences. Even a return
    // to the last durable value must synchronize, without repeated frame IO.
    assert(a.sample(20,9)); int attempts=0; auto fail=[&](int){++attempts;return false;};
    a.flush(9,true,fail); a.flush(9.1,false,fail); assert(attempts==1);
    assert(a.sample(0,9.2)); a.flush(9.2,true,write); assert(saved.size()==4 && !a.failed);
    Edit b(13); b.flush(10,true,write); assert(b.value==13 && saved.size()==4);
}

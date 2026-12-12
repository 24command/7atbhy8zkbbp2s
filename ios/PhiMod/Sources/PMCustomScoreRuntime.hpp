#pragma once
#include "PMIL2CPP.hpp"
#import "PMContentStore.h"
#include "PMCustomScoreStore.hpp"
namespace pmlocal {
inline Store &store(){static Store s(PMContentStore.shared.root);return s;}
inline NSDictionary *values(pmbridge::Runtime &r,void *record,NSString *song,NSString *level){
 return @{@"id":song,@"level":level,@"s":@(r.get<int>(record,"s")),@"a":@(r.get<float>(record,"a")),@"c":@(r.get<int>(record,"c"))};
}
}

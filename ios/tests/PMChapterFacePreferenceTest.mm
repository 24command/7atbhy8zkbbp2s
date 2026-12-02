#import "../PhiMod/Sources/PMChapterFacePreference.h"
#include <cassert>
#include <cstring>
using namespace pmchapterface;
int main(int argc,char **argv){ @autoreleasepool {
    assert(argc==3); NSString *suite=[NSString stringWithUTF8String:argv[1]];
    NSUserDefaults *store=[[NSUserDefaults alloc] initWithSuiteName:suite];
    if(!std::strcmp(argv[2],"write")){
        [store removePersistentDomainForName:suite];
        assert(read(store,@"pm_a")==Face::Default);
        write(store,@"pm_a",Face::OS);write(store,@"pm_b",Face::OS);write(store,@"pm_a",Face::List);
        write(store,@"Chapter1",Face::OS);write(store,nil,Face::List);
        assert([store synchronize]); return 0;
    }
    assert(!std::strcmp(argv[2],"read"));
    pmnativeosnavigation::Visit v;
    auto os=[&](NSString *chapter,bool homeList,bool gate=false,bool routed=false){
        return v.wantsOS(chapter.UTF8String,homeList,gate,routed,read(store,chapter));
    };
    assert(!os(@"pm_a",false) && os(@"pm_b",true));
    v.chapter("pm_b"); v.presentedOS("pm_b"); v.chapter("pm_a");
    assert(!os(@"pm_a",false) && os(@"pm_a",false,true) && os(@"pm_a",false,false,true));
    assert(read(store,@"Chapter1")==Face::Default && !os(@"pm_new",true));
    assert(read(store,@"pm_a")==Face::List); // forced entries did not rewrite anything
    [store removePersistentDomainForName:suite];[store synchronize];
} }

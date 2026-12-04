#import <Foundation/Foundation.h>
#import "../PhiMod/Sources/PMRPENSkinResource.h"
#include <cassert>
int main(int argc,char **argv) { @autoreleasepool {
    assert(argc==2); NSString *folder=[[NSString stringWithUTF8String:argv[1]] stringByAppendingPathComponent:@"chart"];
    NSFileManager *fm=NSFileManager.defaultManager;
    NSString *root=[folder stringByAppendingPathComponent:@"shader/skin"], *images=[root stringByAppendingPathComponent:@"tex"];
    assert([fm createDirectoryAtPath:images withIntermediateDirectories:YES attributes:nil error:nil]);
    NSString *file=[images stringByAppendingPathComponent:@"眼.png"];
    assert([@"test" writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    assert([PMRPENSkinFile(folder,@"shader/skin",@"tex/眼.png") isEqual:file.stringByResolvingSymlinksInPath]);
    for (NSString *bad in @[@"../skin/tex/眼.png",@"/tex/眼.png",@"tex//眼.png",@"./tex/眼.png",@"tex?q",@"tex",@"gone"]) assert(!PMRPENSkinFile(folder,@"shader/skin",bad));
    assert(!PMRPENSkinFile(folder,@"shader/skin/tex",@"眼.png"));
    assert([fm createSymbolicLinkAtPath:[root stringByAppendingPathComponent:@"redirect"] withDestinationPath:images error:nil]);
    assert(!PMRPENSkinFile(folder,@"shader/skin",@"redirect/眼.png"));
    assert([fm removeItemAtPath:folder error:nil]);
} }

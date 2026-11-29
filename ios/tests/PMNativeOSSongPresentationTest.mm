#import "../PhiMod/Sources/PMNativeOSSongPresentation.h"
#import "../PhiMod/Sources/PMNativeOSMojibake.h"
#include <cassert>
#include <cstdio>
int main(){@autoreleasepool{
 PMOSSongPresentation p={};NSError *error=nil;
 NSDictionary *d=PMOSSongPresentationConfig(p,@"unused",&error);assert(d.count==0&&!error);
 p.hasTitle=1;p.title.mode=PMOSPresentationNormal;d=PMOSSongPresentationConfig(p,@"unused",&error);
 assert([d[@"title"][@"mode"] isEqual:@"normal"]&&!d[@"title"][@"interval"]&&!d[@"composer"]);
 p.title.mode=PMOSPresentationCustom;p.title.hasText=1;strcpy(p.title.text,"custom");
 p.hasShowAT=1;p.showAT=0;p.hasDifficultyText=1;strcpy(p.difficultyText,"?");
 p.hasTransition=1;p.transition.style=PMOSPresentationBlack;p.transition.load=PMOSPresentationCovered;p.transition.waitReady=1;
 d=PMOSSongPresentationConfig(p,@"unused",&error);
 assert([d[@"title"][@"text"] isEqual:@"custom"]&&[d[@"difficultyText"] isEqual:@"?"]&&![d[@"showAT"]boolValue]);
 assert([d[@"transition"][@"style"] isEqual:@"black"]&&[d[@"transition"][@"load"] isEqual:@"covered"]&&[d[@"transition"][@"waitReady"]boolValue]);
 p.hasCover=1;strcpy(p.cover,"../wrong.png");assert(!PMOSSongPresentationConfig(p,@"unused",&error)&&error);
 assert([PMOSMojibake(@"ABC",3) isEqual:@"ABC"]);
 assert(PMOSMojibake(@"あいうえおかきくけこさしすせそ",20).length>0);
 assert(PMOSMojibake(@"あ",1).length>0);assert(PMOSMojibake(@"",20).length==0);
 puts("Song presentation: omission/defaults, overrides, black-load config, path safety and system mojibake passed");
}return 0;}

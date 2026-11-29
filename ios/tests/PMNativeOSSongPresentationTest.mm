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
 // Gameplay is a separate dictionary: omitted fields remain absent and never
 // inherit the detail title/difficulty overrides above.
 assert(!d[@"gameplay"]);
 p.hasGameplay=1;
 d=PMOSSongPresentationConfig(p,@"unused",&error);
 assert(!error&&[d[@"gameplay"] isKindOfClass:NSDictionary.class]&&[d[@"gameplay"] count]==0);
 p.gameplay.hasTitle=1;p.gameplay.title.mode=PMOSPresentationNormal;
 d=PMOSSongPresentationConfig(p,@"unused",&error);
 assert([d[@"gameplay"][@"title"][@"mode"] isEqual:@"normal"]);
 assert(!d[@"gameplay"][@"difficulty"]&&[d[@"gameplay"][@"title"] count]==1);
 p.gameplay.title.mode=PMOSPresentationHidden;
 p.gameplay.hasDifficulty=1;p.gameplay.difficulty.mode=PMOSPresentationQuestion;
 d=PMOSSongPresentationConfig(p,@"unused",&error);
 assert([d[@"gameplay"][@"title"][@"mode"] isEqual:@"hidden"]);
 assert([d[@"gameplay"][@"difficulty"][@"mode"] isEqual:@"question"]);
 assert([d[@"title"][@"text"] isEqual:@"custom"]&&[d[@"difficultyText"] isEqual:@"?"]);
 assert(!d[@"gameplay"][@"title"][@"text"]&&!d[@"gameplay"][@"difficulty"][@"text"]);
 p.gameplay.title.mode=PMOSPresentationScramble;
 p.gameplay.title.hasCharacters=1;strcpy(p.gameplay.title.characters,"あ👩‍💻é");
 p.gameplay.title.hasInterval=1;p.gameplay.title.interval=.12;
 p.gameplay.difficulty.mode=PMOSPresentationScramble;
 d=PMOSSongPresentationConfig(p,@"unused",&error);
 assert(!error&&[d[@"gameplay"][@"title"][@"mode"] isEqual:@"scramble"]);
 assert([d[@"gameplay"][@"title"][@"characters"] isEqual:@"あ👩‍💻é"]);
 assert([d[@"gameplay"][@"title"][@"interval"] doubleValue]==.12);
 assert([d[@"gameplay"][@"difficulty"][@"mode"] isEqual:@"scramble"]);
 assert(!d[@"gameplay"][@"difficulty"][@"characters"]&&!d[@"gameplay"][@"difficulty"][@"interval"]);
 // Bridged data owns its values; later declaration edits cannot change it.
 p.gameplay.title.characters[0]=0;p.gameplay.title.interval=1;
 assert([d[@"gameplay"][@"title"][@"characters"] isEqual:@"あ👩‍💻é"]);
 assert([d[@"gameplay"][@"title"][@"interval"] doubleValue]==.12);
 p.hasGameplay=0;
 NSDictionary *withoutGameplay=PMOSSongPresentationConfig(p,@"unused",&error);
 assert(!withoutGameplay[@"gameplay"]&&[withoutGameplay[@"title"][@"text"] isEqual:@"custom"]);
 p.hasCover=1;strcpy(p.cover,"../wrong.png");assert(!PMOSSongPresentationConfig(p,@"unused",&error)&&error);
 assert([PMOSMojibake(@"ABC",3) isEqual:@"ABC"]);
 assert(PMOSMojibake(@"あいうえおかきくけこさしすせそ",20).length>0);
 assert(PMOSMojibake(@"あ",1).length>0);assert(PMOSMojibake(@"",20).length==0);
 puts("Song presentation: omission/defaults, overrides, independent gameplay modes/ownership, black-load config, path safety and system mojibake passed");
}return 0;}

#import <Foundation/Foundation.h>
#include <cassert>
#import "../PhiMod/Sources/PMDeletionFiles.h"
#import "../PhiMod/Sources/PMAssetLayout.h"
#import "../PhiMod/Sources/PMOSCheckpoint.h"
#import "../PhiMod/Sources/PMOSAuthorProgress.h"
#import "../PhiMod/Sources/PMChapterFacePreference.h"

static NSString *fixtureRoot;
NSString *PMOSCheckpointTestRoot(void) { return fixtureRoot; }
static NSError*err(NSString*s){return [NSError errorWithDomain:@"test" code:1 userInfo:@{NSLocalizedDescriptionKey:s}];}
static BOOL safeID(NSString*s){return [s isKindOfClass:NSString.class]&&[s hasPrefix:@"pm_"]&&![s containsString:@"/"]&&![s containsString:@".."];}
static id clone(id object){return [NSJSONSerialization JSONObjectWithData:[NSJSONSerialization dataWithJSONObject:object options:0 error:nil] options:NSJSONReadingMutableContainers error:nil];}
static BOOL writeJSON(id object,NSString*path,NSError**error){NSData*d=[NSJSONSerialization dataWithJSONObject:object options:0 error:error];return d&&[d writeToFile:path options:NSDataWritingAtomic error:error];}
@interface TrashTest:NSObject
@property(nonatomic,strong)NSString*root;
@property(nonatomic,strong)NSMutableDictionary*db;
@property(nonatomic,assign)BOOL failCommit;
@end
@implementation TrashTest
- (NSDictionary*)snapshot{return clone(self.db);}
- (NSString*)asset:(NSString*)id{return [[self.root stringByAppendingPathComponent:@"assets"]stringByAppendingPathComponent:id];}
- (BOOL)commit:(NSDictionary*)db error:(NSError**)error{if(self.failCommit){if(error)*error=err(@"forced failure");return NO;}self.db=clone(db);return YES;}
#include "../PhiMod/Sources/PMTrashStore.inc"
#include "../PhiMod/Sources/PMChapterDeletion.inc"
@end
static void chapterRemoval(BOOL trash) {
 NSFileManager *fm = NSFileManager.defaultManager;
 TrashTest *store = [TrashTest new];
 fixtureRoot = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
 store.root = fixtureRoot;
 NSString *(^path)(NSString *) = ^NSString *(NSString *relative) { return [fixtureRoot stringByAppendingPathComponent:relative]; };
 for (NSString *folder in @[@"assets/chapters/pm_c", @"assets/pm_a", @"assets/pm_b", @"trash", @"author-progress"])
  assert([fm createDirectoryAtPath:path(folder) withIntermediateDirectories:YES attributes:nil error:nil]);
 NSDictionary *library = @{@"songs":@[@{@"id":@"pm_a",@"targetChapter":@"pm_c",@"title":@"Owned"},
                                   @{@"id":@"pm_b",@"targetChapter":@"pm_other"}],
    @"chapters":@[@{@"id":@"pm_local",@"songs":@[]},@{@"id":@"pm_c",@"songs":@[@"pm_b",@"Official"]},
                 @{@"id":@"pm_other",@"songs":@[@"pm_a",@"pm_b"],@"before":@"pm_c"}],
    @"chapterOverrides":@{@"OfficialChapter":@{@"addedSongs":@[@"pm_a",@"pm_b"]}},
    @"officialMoves":@{@"Official":@"pm_c",@"Other":@"pm_other"}, @"chartSelections":@{@"group@3":@"pm_a"}};
 store.db=clone(library);
 NSDictionary *checkpoint=@{@"chapter":trash?@"pm_c":@"pm_other",@"token":@"token",@"scriptHash":@"hash",@"page":@0};
 assert(PMOSSaveCheckpoint(checkpoint,nil));
 NSData *sentinel=[@"preserve bytes" dataUsingEncoding:NSUTF8StringEncoding];
 NSString *progress=path(@"author-progress/706d5f63.plist"), *other=path(@"author-progress/706d5f62.plist");
 NSString *records=path(@"records.json"), *chapterFile=path(@"assets/chapters/pm_c/OS.plist");
 for (NSString *file in @[progress,other,records,chapterFile]) assert([sentinel writeToFile:file atomically:YES]);
 NSError *error=nil;
 for (NSString *bad in @[@"OfficialChapter",@"pm_local",@"../pm_c",@"pm_missing"]) assert(![store removeChapter:bad trashOwnedSongs:trash error:&error]);
 store.failCommit=YES;
 assert(![store removeChapter:@"pm_c" trashOwnedSongs:trash error:&error]);
 assert([error.localizedDescription isEqual:@"forced failure"]);
 assert([store.db isEqual:library] && [store trashItems].count==0);
 assert([fm fileExistsAtPath:[store asset:@"pm_a"]] && ![fm fileExistsAtPath:path(@"assets/pm_a/trash-entry.json")]);
 assert([checkpoint isEqual:PMOSLastCheckpoint()]);
 for (NSString *file in @[progress,other,records,chapterFile]) assert([[NSData dataWithContentsOfFile:file] isEqual:sentinel]);
 store.failCommit=NO;
 if (trash) {
  NSMutableDictionary *partial=clone(library);
  [partial[@"songs"] addObject:@{@"id":@"pm_missing",@"targetChapter":@"pm_c"}];
  store.db=clone(partial);
  assert(![store removeChapter:@"pm_c" trashOwnedSongs:YES error:&error]);
  assert([store.db isEqual:partial] && [store trashItems].count==0 && [fm fileExistsAtPath:[store asset:@"pm_a"]]);
  assert(![fm fileExistsAtPath:path(@"assets/pm_a/trash-entry.json")] && [fm fileExistsAtPath:chapterFile]);
  assert([fm fileExistsAtPath:progress] && [PMOSLastCheckpoint() isEqual:checkpoint]);
  store.db=clone(library);
 }
 NSString *legacy=path(@"assets/pm_c");
 assert([fm createSymbolicLinkAtPath:legacy withDestinationPath:[store asset:@"pm_b"] error:nil]);
 assert(![store removeChapter:@"pm_c" trashOwnedSongs:trash error:&error]);
 assert([store.db isEqual:library] && [fm fileExistsAtPath:chapterFile]);
 assert([fm removeItemAtPath:legacy error:nil]);
 assert([store removeChapter:@"pm_c" trashOwnedSongs:trash error:&error]);
 assert(![fm fileExistsAtPath:progress] && ![fm fileExistsAtPath:path(@"assets/chapters/pm_c")]);
 assert([fm fileExistsAtPath:[store asset:@"pm_b"]] && [store.db[@"songs"] containsObject:library[@"songs"][1]]);
 assert(!store.db[@"officialMoves"][@"Official"] && [store.db[@"officialMoves"][@"Other"] isEqual:@"pm_other"]);
 assert([[NSData dataWithContentsOfFile:other] isEqual:sentinel] && [[NSData dataWithContentsOfFile:records] isEqual:sentinel]);
 assert(trash ? PMOSLastCheckpoint()==nil : [PMOSLastCheckpoint() isEqual:checkpoint]);
 if (trash) {
  assert(![fm fileExistsAtPath:[store asset:@"pm_a"]] && !store.db[@"chartSelections"][@"group@3"]);
  NSArray *items=[store trashItems]; assert(items.count==1 && [items[0][@"song"] isEqual:library[@"songs"][0]]);
  assert([store restoreTrash:items[0][@"token"] error:&error]);
 } else assert([store trashItems].count==0);
 assert([store.db[@"chapters"][0][@"songs"] containsObject:@"pm_a"] && [store.db[@"chapters"][1][@"songs"] containsObject:@"pm_a"]);
 assert([store.db[@"chapterOverrides"][@"OfficialChapter"][@"addedSongs"] containsObject:@"pm_a"]);
 assert([store.db[@"chartSelections"][@"group@3"] isEqual:@"pm_a"] && [fm fileExistsAtPath:[store asset:@"pm_a"]]);
 assert([fm removeItemAtPath:fixtureRoot error:nil]);
}
int main(){@autoreleasepool{
 chapterRemoval(YES); chapterRemoval(NO);
 NSFileManager*f=NSFileManager.defaultManager;TrashTest*s=[TrashTest new];s.root=[NSTemporaryDirectory()stringByAppendingPathComponent:NSUUID.UUID.UUIDString];NSError*error=nil;
 for(NSString*name in @[@"assets/pm_a",@"trash",@"exports"] )assert([f createDirectoryAtPath:[s.root stringByAppendingPathComponent:name] withIntermediateDirectories:YES attributes:nil error:&error]);
 s.db=clone(@{@"songs":@[@{@"id":@"pm_a",@"title":@"A",@"targetChapter":@"pm_local",@"level":@"AT"}],@"chapters":@[@{@"id":@"pm_local",@"songs":@[@"pm_a"]}],@"chartSelections":@{@"pm_a@3":@"pm_a"}});
 s.failCommit=YES;assert(![s removeSongs:@[@"pm_a"] error:&error]);assert([f fileExistsAtPath:[s asset:@"pm_a"]]);assert([s.db[@"songs"]count]==1);
 error=nil;s.failCommit=NO;assert([s removeSongs:@[@"pm_a"] error:&error]);assert(![f fileExistsAtPath:[s asset:@"pm_a"]]);assert([s.db[@"songs"]count]==0);
 NSArray*items=[s trashItems];assert(items.count==1&&[items[0][@"restorable"]boolValue]);NSString*token=items[0][@"token"];
 assert([s restoreTrash:token error:&error]);assert([s.db[@"songs"]count]==1);assert([s.db[@"chapters"][0][@"songs"]containsObject:@"pm_a"]);assert([s trashItems].count==0);
 assert([s removeSongs:@[@"pm_a"] error:&error]);token=[s trashItems][0][@"token"];assert([s deleteTrash:token error:&error]);assert([s trashItems].count==0);
 assert(![s deleteTrash:@"../assets" error:&error]);assert([f fileExistsAtPath:[s.root stringByAppendingPathComponent:@"assets"]]);
 NSString*exportPath=[s.root stringByAppendingPathComponent:@"exports/a.zip"],*outside=[s.root stringByAppendingPathComponent:@"keep.zip"];
 [@"x" writeToFile:exportPath atomically:YES encoding:NSUTF8StringEncoding error:nil];[@"x" writeToFile:outside atomically:YES encoding:NSUTF8StringEncoding error:nil];
 [s cleanupExports:@[[NSURL fileURLWithPath:exportPath],[NSURL fileURLWithPath:outside]]];assert(![f fileExistsAtPath:exportPath]&&[f fileExistsAtPath:outside]);
 assert([f removeItemAtPath:s.root error:&error]);puts("PASS trash rollback/restore/permanent delete and scoped export cleanup");
}}

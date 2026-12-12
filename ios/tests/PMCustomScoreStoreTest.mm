#import "../PhiMod/Sources/PMCustomScoreStore.hpp"
#include <cassert>
int main(int argc,char**argv){@autoreleasepool{
 assert(argc==3);NSString *root=[NSString stringWithUTF8String:argv[1]];
 pmlocal::Store store(root);NSError *error=nil;NSUInteger count=0;
 NSString *path=[root stringByAppendingPathComponent:@"custom-scores.json"];
 auto row=[](NSString*song,NSString *level,int score,double acc,int fc){return @{@"id":song,@"level":level,@"s":@(score),@"a":@(acc),@"c":@(fc)};};
 if([@(argv[2]) isEqual:@"write"]){
  assert(!store.get(@"pm_a",@"AT",&error)&&!error);
  NSArray *batch=@[row(@"pm_a",@"AT",900000,84,1),row(@"pm_b",@"AT",700000,75,0)];
  assert(store.merge(batch,&count,&error)&&count==2);
  assert(store.merge(@[row(@"pm_a",@"AT",850000,91,0)],&count,&error)&&count==1);
  assert(store.merge(batch,&count,&error)&&count==0);
  NSData *before=[NSData dataWithContentsOfFile:path];
  NSArray *bad=@[row(@"pm_a",@"AT",950000,97,1),row(@"official",@"AT",1000000,100,1)];
  assert(!store.merge(bad,&count,&error)&&error&&[before isEqual:[NSData dataWithContentsOfFile:path]]);
 }else{
  assert([store.get(@"pm_a",@"AT",&error)isEqual:row(@"pm_a",@"AT",900000,91,1)]);
  assert(!store.get(@"pm_a",@"IN",&error));assert([store.get(@"pm_b",@"AT",&error)[@"s"]intValue]==700000);
  assert([@"bad data" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]);
  pmlocal::Store broken(root);assert(!broken.merge(@[row(@"pm_c",@"AT",700000,75,0)],&count,&error));
  assert([[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil]isEqual:@"bad data"]);
  assert([NSFileManager.defaultManager removeItemAtPath:path error:nil]);
  puts("PASS local chart records: restart, per-ID bests, invalid import rollback and corrupt file preservation");
 }
}}

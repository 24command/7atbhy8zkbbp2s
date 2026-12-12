#pragma once
#include <cmath>
#import <Foundation/Foundation.h>
// Same record schema as the existing chart backup. A key consists of the
// installed chart ID and the engine's difficulty (custom difficulties use AT).
namespace pmlocal {
inline bool numeric(id n,double max,bool integral){
 if(![n isKindOfClass:NSNumber.class]||CFGetTypeID((__bridge CFTypeRef)n)==CFBooleanGetTypeID())return false;
 double v=[n doubleValue];return std::isfinite(v)&&v>=0&&v<=max&&(!integral||std::floor(v)==v);
}
inline bool valid(NSDictionary *row){
 return [row isKindOfClass:NSDictionary.class]&&[row[@"id"] isKindOfClass:NSString.class]&&[row[@"id"] hasPrefix:@"pm_"]&&
        [row[@"level"] isKindOfClass:NSString.class]&&[row[@"level"] length]&&numeric(row[@"s"],1000000,true)&&numeric(row[@"a"],100,false)&&numeric(row[@"c"],1,true);
}
inline NSString *key(NSString *song,NSString *level){return [NSString stringWithFormat:@"%lu:%@%@",(unsigned long)song.length,song,level];}
inline NSDictionary *best(NSDictionary *a,NSDictionary *b){
 return @{@"id":b[@"id"],@"level":b[@"level"],@"s":@(MAX([a[@"s"] intValue],[b[@"s"] intValue])),
          @"a":@(MAX([a[@"a"] floatValue],[b[@"a"] floatValue])),@"c":@(MAX([a[@"c"] intValue],[b[@"c"] intValue]))};
}
inline NSError *invalid(){return [NSError errorWithDomain:@"PhiMod.LocalScores" code:1 userInfo:@{NSLocalizedDescriptionKey:@"自制谱成绩文件格式错误，已保留原文件。"}];}
class Store {
 NSString *path; NSDictionary *rows=nil;
 bool open(NSError **error){
  if(rows)return true;
  NSError *err=nil;NSData *data=[NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:&err];
  if(!data){if([err.domain isEqual:NSCocoaErrorDomain]&&err.code==NSFileReadNoSuchFileError){rows=@{};return true;}if(error)*error=err;return false;}
  id doc=[NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
  if(![doc isKindOfClass:NSDictionary.class]||![doc[@"format"]isEqual:@"PhiMod.custom-scores.v1"]||![doc[@"records"]isKindOfClass:NSArray.class]){if(error)*error=err?:invalid();return false;}
  NSMutableDictionary *parsed=[NSMutableDictionary new];for(NSDictionary *r in doc[@"records"]){
   if(!valid(r)){if(error)*error=invalid();return false;}
   NSString *k=key(r[@"id"],r[@"level"]);parsed[k]=best(parsed[k],r);
  }
  rows=[parsed copy];return true;
 }
public:
 explicit Store(NSString *root):path([root stringByAppendingPathComponent:@"custom-scores.json"]){}
 NSDictionary *get(NSString *song,NSString *level,NSError **error){@synchronized(path){return open(error)?rows[key(song,level)]:nil;}}
 bool merge(NSArray *input,NSUInteger *updated,NSError **error){@synchronized(path){
  if(updated)*updated=0;if(!open(error))return false;
  NSMutableDictionary *next=[rows mutableCopy];NSMutableSet *changes=[NSMutableSet new];
  for(NSDictionary *r in input){if(!valid(r)){if(error)*error=invalid();return false;}
   NSString *k=key(r[@"id"],r[@"level"]);NSDictionary *merged=best(next[k],r);
   if(![merged[@"s"] intValue]&&![merged[@"c"] intValue]&&![merged[@"a"] floatValue])continue;
   if(![merged isEqual:next[k]]){next[k]=merged;[changes addObject:k];}
  }
  if(!changes.count)return true;
  NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"format":@"PhiMod.custom-scores.v1",@"records":next.allValues} options:0 error:error];
  if(!data||![data writeToFile:path options:NSDataWritingAtomic error:error])return false;
  rows=[next copy];if(updated)*updated=changes.count;return true;
 }}
};
}

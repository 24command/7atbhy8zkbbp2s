#pragma once
#import <Foundation/Foundation.h>
#include <cstring>
#import "PMChapterArt.h"
#import "../Core/PMChapterVM.h"
static inline NSDictionary *PMOSTextPresentation(const PMOSPresentationText &text){
 NSString *mode=text.mode==PMOSPresentationCustom?@"custom":text.mode==PMOSPresentationScramble?@"scramble":text.mode==PMOSPresentationHidden?@"hidden":text.mode==PMOSPresentationQuestion?@"question":@"normal";
 NSMutableDictionary *d=[@{@"mode":mode} mutableCopy];
 if(text.hasText)d[@"text"]=@(text.text);
 if(text.hasCharacters)d[@"characters"]=@(text.characters);
 if(text.hasInterval)d[@"interval"]=@(text.interval);
 return [d copy];
}
// Worker-only conversion. Display overrides never mutate the actual song record.
static inline NSDictionary *PMOSSongPresentationConfig(const PMOSSongPresentation &spec,NSString *dir,NSError **error){
 if(error)*error=nil;
 NSMutableDictionary *d=[NSMutableDictionary dictionary];
 if(spec.hasCover){
  NSString *path=PMOSLocalMediaPath(dir,@(spec.cover),@[@"png"]);
  NSDictionary *attr=path?[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil]:nil;
  if(![attr[NSFileType] isEqual:NSFileTypeRegular] || [attr[NSFileSize] unsignedLongLongValue]>32ull*1024*1024){
   if(error)*error=[NSError errorWithDomain:@"PhiMod.ChapterOS" code:1 userInfo:@{NSLocalizedDescriptionKey:@"曲目显示封面不存在、类型不支持或超过32MiB"}];return nil;
  }
  NSData *data=[NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:error];
  const unsigned char signature[]={137,80,78,71,13,10,26,10};
  if(data.length<8 || memcmp(data.bytes,signature,8)){
   if(error)*error=[NSError errorWithDomain:@"PhiMod.ChapterOS" code:1 userInfo:@{NSLocalizedDescriptionKey:@"曲目显示封面不是有效PNG文件"}];return nil;
  }
  d[@"coverPath"]=path;d[@"coverData"]=data;
 }
 if(spec.hasTitle)d[@"title"]=PMOSTextPresentation(spec.title);
 if(spec.hasComposer)d[@"composer"]=PMOSTextPresentation(spec.composer);
 if(spec.hasCharter)d[@"charter"]=PMOSTextPresentation(spec.charter);
 if(spec.hasDifficultyText)d[@"difficultyText"]=@(spec.difficultyText);
 if(spec.hasShowAT)d[@"showAT"]=@(spec.showAT!=0);
 if(spec.hasGameplay){
  NSMutableDictionary *gameplay=[NSMutableDictionary dictionary];
  if(spec.gameplay.hasTitle)gameplay[@"title"]=PMOSTextPresentation(spec.gameplay.title);
  if(spec.gameplay.hasDifficulty)gameplay[@"difficulty"]=PMOSTextPresentation(spec.gameplay.difficulty);
  d[@"gameplay"]=[gameplay copy];
 }
 if(spec.hasTransition)d[@"transition"]=@{@"style":spec.transition.style==PMOSPresentationBlack?@"black":@"native",
    @"load":spec.transition.load==PMOSPresentationCovered?@"covered":@"before",@"waitReady":@(spec.transition.waitReady!=0)};
 return [d copy];
}

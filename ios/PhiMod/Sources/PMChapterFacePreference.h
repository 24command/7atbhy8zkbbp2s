#pragma once
#import <Foundation/Foundation.h>
#include "PMNativeOSNavigation.hpp"
namespace pmchapterface {
using pmnativeosnavigation::Face;
inline NSString *storageKey(NSString *chapter){
    return [chapter hasPrefix:@"pm_"] ? [@"phimod.ios.chapter.face.v1." stringByAppendingString:chapter] : nil;
}
inline Face read(NSUserDefaults *store, NSString *chapter){
    NSString *key=storageKey(chapter);id value=key?[store objectForKey:key]:nil;
    return [@"list" isEqual:value]?Face::List:[@"os" isEqual:value]?Face::OS:Face::Default;
}
inline void write(NSUserDefaults *store, NSString *chapter, Face face){
    NSString *key=storageKey(chapter);if(!key || face==Face::Default || read(store,chapter)==face)return;
    [store setObject:face==Face::OS?@"os":@"list" forKey:key];
}
}

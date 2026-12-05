#pragma once
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// One scheduled presentation belongs to this command buffer, not to the queue,
// current thread, or most recently acquired drawable. A buffer owns the drawable
// only until consumption/destruction; nothing here retains the command buffer.
inline const void *PMScheduledPresentKey(){ static char key;return &key; }
static inline void PMRememberScheduledPresent(id buffer,id drawable,unsigned generation){
    if(buffer && drawable)objc_setAssociatedObject(buffer,PMScheduledPresentKey(),
        @[@(generation),drawable],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static inline id PMConsumeScheduledPresent(id buffer,unsigned generation){
    NSArray *v=objc_getAssociatedObject(buffer,PMScheduledPresentKey());if(!v)return nil;
    id drawable=[v[0] unsignedIntValue]==generation?v[1]:nil;
    objc_setAssociatedObject(buffer,PMScheduledPresentKey(),nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return drawable;
}

#pragma once
#import <Foundation/Foundation.h>
void PMMetalShadersLoad(NSString*folder);
void PMMetalShadersTick(double time);
void PMMetalShadersClear(void);

// Read-only current-generation compilation gate; absent/cancelled work is not pending.
bool PMMetalShadersPreparing(void);
// Hold presentation only during an owned black launch; parsing still proceeds.
void PMMetalShadersSetPreloadHold(bool held);

#pragma once
#import <Foundation/Foundation.h>

// Volta / pause UI contract. Capture the opaque key for the pause host's own
// ProgressControl. A nil key means unavailable: disable controls, never fall
// back to a title, group, transport slot, last selection or global setting.
FOUNDATION_EXPORT NSString * _Nullable PMChartOffsetActiveKey(void * _Nullable progress);
FOUNDATION_EXPORT NSString * _Nullable PMChartOffsetKey(NSString * _Nullable songsID, NSString * _Nullable chartAddressableKey);
FOUNDATION_EXPORT NSString * _Nullable PMChartOffsetInstalledKey(NSString * _Nullable chartID);
FOUNDATION_EXPORT NSInteger PMChartOffsetMilliseconds(NSString * _Nullable key);
// Per-chart pause adjustment in whole milliseconds; +ms makes the chart later.
#import "PMChartOffsetLimits.h"
// Zero removes the override. Setters are main-thread only; NO on invalid input.
FOUNDATION_EXPORT BOOL PMSetChartOffsetMilliseconds(NSString * _Nullable key, NSInteger ms);
// Preferred for pause UI: rejects stale owner/key. A successful edit takes
// effect on resume, without seeking audio, restarting, or running ChangeOffset.
FOUNDATION_EXPORT BOOL PMSetActiveChartOffsetMilliseconds(void * _Nullable progress, NSString * _Nullable key, NSInteger ms);

#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <stdbool.h>
#include "PMChartOffsetLimits.h"

// A separate preference per canonical key: unrelated charts never participate
// in a read/modify/write of a shared dictionary. The domain is injectable for
// isolated fresh-process tests; the game uses its own application domain.
static inline int PMReadChartMS(CFStringRef domain, CFStringRef key) {
    if (!key) return 0;
    CFPropertyListRef value = CFPreferencesCopyAppValue(key, domain);
    if (!value) return 0;
    int ms = 0;
    if (CFGetTypeID(value) != CFNumberGetTypeID() || CFNumberIsFloatType((CFNumberRef)value) ||
        !CFNumberGetValue((CFNumberRef)value, kCFNumberIntType, &ms) ||
        ms < PMChartOffsetMinMS || ms > PMChartOffsetMaxMS) ms = 0;
    CFRelease(value);
    return ms;
}
static inline bool PMWriteChartMS(CFStringRef domain, CFStringRef key, int ms) {
    if (!key || ms < PMChartOffsetMinMS || ms > PMChartOffsetMaxMS) return false;
    CFNumberRef number = ms ? CFNumberCreate(NULL, kCFNumberIntType, &ms) : NULL;
    if (ms && !number) return false;
    CFPreferencesSetAppValue(key, number, domain);
    if (number) CFRelease(number);
    return CFPreferencesAppSynchronize(domain);
}

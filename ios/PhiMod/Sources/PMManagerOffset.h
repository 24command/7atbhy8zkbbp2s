#pragma once
#import <Foundation/Foundation.h>
#include <cmath>
#include <limits>

// Installed song metadata (ms), not the source chart offset (s) or pause delta.
// Older libraries and packages have no correction field.
static inline NSNumber *PMManagerOffsetMs(id raw) {
    if (!raw) return @0;
    double ms;
    if ([raw isKindOfClass:NSString.class]) {
        NSString *text = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSScanner *scanner = [NSScanner scannerWithString:text];
        scanner.charactersToBeSkipped = nil;
        if (![scanner scanDouble:&ms] || !scanner.isAtEnd) return nil;
    } else if ([raw isKindOfClass:NSNumber.class] &&
               CFGetTypeID((__bridge CFTypeRef)raw) != CFBooleanGetTypeID()) {
        ms = [raw doubleValue];
    } else return nil;
    if (!std::isfinite(ms) || std::fabs(ms / 1000.) > std::numeric_limits<float>::max()) return nil;
    return @(ms);
}

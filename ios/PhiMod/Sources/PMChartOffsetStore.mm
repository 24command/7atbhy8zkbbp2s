#import "PMChartOffset.h"
#import "PMChartOffsetPreference.h"

static NSString *const installed = @"phimod.chartOffset.v1.installed:";
static NSString *const stock = @"phimod.chartOffset.v1.stock:";

NSString *PMChartOffsetInstalledKey(NSString *chartID) {
    if (![chartID hasPrefix:@"pm_"] || chartID.length <= 3 || [chartID containsString:@"/"]) return nil;
    return [installed stringByAppendingString:chartID];
}
NSString *PMChartOffsetKey(NSString *songsID, NSString *address) {
    if (!songsID.length || !address.length || [songsID containsString:@"/"]) return nil;
    if ([address hasPrefix:@"PM/"]) {
        NSString *prefix = [NSString stringWithFormat:@"PM/%@/chart@", songsID];
        if (![address hasPrefix:prefix] || address.length == prefix.length) return nil;
        for (NSUInteger i = prefix.length; i < address.length; ++i) {
            unichar c = [address characterAtIndex:i];
            if (c < '0' || c > '9') return nil;
        }
        return PMChartOffsetInstalledKey(songsID); // asset revision is not an identity
    }
    NSString *prefix = [NSString stringWithFormat:@"Assets/Tracks/%@/Chart_", songsID];
    if (![address hasPrefix:prefix] || ![address hasSuffix:@".json"] || address.length <= prefix.length + 5 ||
        [[address substringFromIndex:prefix.length] containsString:@"/"]) return nil;
    return [stock stringByAppendingString:address]; // keep difficulty AND special chart suffixes
}
static bool scoped(NSString *key) {
    return ([key hasPrefix:installed] && key.length > installed.length) || ([key hasPrefix:stock] && key.length > stock.length);
}
NSInteger PMChartOffsetMilliseconds(NSString *key) {
    return scoped(key) ? PMReadChartMS(kCFPreferencesCurrentApplication, (__bridge CFStringRef)key) : 0;
}
BOOL PMChartOffsetStore(NSString *key, NSInteger ms) {
    return scoped(key) && ms >= PMChartOffsetMinMS && ms <= PMChartOffsetMaxMS &&
        PMWriteChartMS(kCFPreferencesCurrentApplication, (__bridge CFStringRef)key, (int)ms);
}

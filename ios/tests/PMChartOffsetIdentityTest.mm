#import "../PhiMod/Sources/PMChartOffset.h"
#import "../PhiMod/Sources/PMManagerOffset.h"
#include <cassert>
int main() { @autoreleasepool {
    assert([PMManagerOffsetMs(nil) isEqual:@0]);
    assert([PMManagerOffsetMs(@" +125.5 ") isEqual:@125.5]);
    assert([PMManagerOffsetMs(@(-675.25)) isEqual:@(-675.25)]);
    for (id invalid in @[@"", @"1ms", @"1 2", @"nan", @"inf", @"1e100", @YES, NSNull.null])
        assert(!PMManagerOffsetMs(invalid));
    NSString *a = PMChartOffsetKey(@"pm_extra_a",@"PM/pm_extra_a/chart@1");
    assert([a isEqual:PMChartOffsetInstalledKey(@"pm_extra_a")]);
    assert([a isEqual:PMChartOffsetKey(@"pm_extra_a",@"PM/pm_extra_a/chart@289")]);
    assert(![a isEqual:PMChartOffsetInstalledKey(@"pm_extra_b")]); // same label/AT transport
    assert(!PMChartOffsetKey(@"pm_group",@"PM/pm_extra_a/chart@1"));
    assert(!PMChartOffsetKey(@"pm_extra_a",@"PM/pm_extra_a/image@1"));
    assert(!PMChartOffsetKey(@"pm_extra_a",@"PM/pm_extra_a/chart@1junk"));
    NSString *in = PMChartOffsetKey(@"原曲.0",@"Assets/Tracks/原曲.0/Chart_IN.json");
    assert(in && ![in isEqual:PMChartOffsetKey(@"原曲.0",@"Assets/Tracks/原曲.0/Chart_AT.json")]);
    assert(![in isEqual:PMChartOffsetKey(@"原曲.0",@"Assets/Tracks/原曲.0/Chart_IN_Error.json")]);
    assert(!PMChartOffsetKey(@"原曲.0",nil) && !PMChartOffsetKey(nil,@"AT"));
    assert(!PMChartOffsetKey(@"other",@"Assets/Tracks/原曲.0/Chart_IN.json"));
    assert(!PMChartOffsetMilliseconds(@"offset")); // never look up global pref
} }

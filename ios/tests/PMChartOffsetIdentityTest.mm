#import "../PhiMod/Sources/PMChartOffset.h"
#include <cassert>
int main() { @autoreleasepool {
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

// Link against the platform's real CoreFoundation. Driver runs each phase
// in a new process against a unique test-only application preference domain.
#include "../PhiMod/Sources/PMChartOffsetPreference.h"
#include <assert.h>
#include <string.h>
static CFStringRef str(const char *s) { return CFStringCreateWithCString(NULL,s,kCFStringEncodingUTF8); }
int main(int argc, char **argv) {
    assert(argc == 3);
    CFStringRef domain = str(argv[1]), a = str("phimod.chartOffset.v1.installed:pm_custom_a"),
        b = str("phimod.chartOffset.v1.installed:pm_custom_b"), global = str("offset");
    if (!strcmp(argv[2],"write")) {
        assert(!PMReadChartMS(domain,a) && !PMReadChartMS(domain,b));
        int native = 37;
        CFNumberRef n = CFNumberCreate(NULL,kCFNumberIntType,&native);
        CFPreferencesSetAppValue(global,n,domain); CFRelease(n);
        assert(PMWriteChartMS(domain,a,PMChartOffsetMaxMS));
        assert(PMWriteChartMS(domain,b,PMChartOffsetMinMS));
    } else if (!strcmp(argv[2],"edit")) {
        assert(PMReadChartMS(domain,a) == 500 && PMReadChartMS(domain,b) == -500);
        assert(!PMWriteChartMS(domain,b,-501) && !PMWriteChartMS(domain,b,501));
        assert(PMReadChartMS(domain,b) == -500);
        assert(PMWriteChartMS(domain,a,0));
        assert(PMWriteChartMS(domain,b,11));
    } else {
        assert(!strcmp(argv[2],"verify"));
        assert(!CFPreferencesCopyAppValue(a,domain) && PMReadChartMS(domain,b) == 11);
        assert(PMReadChartMS(domain,global) == 37);
        int invalid = 501;
        CFNumberRef n = CFNumberCreate(NULL,kCFNumberIntType,&invalid);
        CFPreferencesSetAppValue(b,n,domain); CFRelease(n);
        assert(!PMReadChartMS(domain,b)); // out-of-range stored integers fail closed
        CFPreferencesSetAppValue(b,global,domain); // corrupt value fails closed
        assert(!PMReadChartMS(domain,b));
        CFPreferencesSetAppValue(global,NULL,domain);
        assert(PMWriteChartMS(domain,b,0));
    }
    CFRelease(domain); CFRelease(a); CFRelease(b); CFRelease(global);
}

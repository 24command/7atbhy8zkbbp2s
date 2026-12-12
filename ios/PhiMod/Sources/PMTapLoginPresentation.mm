#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <objc/runtime.h>
#include <string.h>

namespace {
// Phigros 4.0.4, UnityFramework arm64. Only the installed-client call in
// -[TapAuthManager requestTapTapPermissions:handler:] is eligible.
constexpr unsigned char imageUUID[] = {
    0xfb,0xcd,0x9b,0x6e,0xa0,0x28,0x3e,0xe6,0xbc,0xe2,0xca,0x48,0x34,0x92,0x72,0x96
};
constexpr unsigned char imageUUID405[]={0xb5,0xaa,0x81,0x5d,0x50,0xbf,0x33,0x59,0xa3,0x84,0xe6,0x2f,0x3e,0x39,0x63,0x0f};
constexpr uintptr_t appReturn = 0x1143390;
using App = void (*)(id, SEL, id, id);
using Web = void (*)(id, SEL, id, id, id, id);
using Getter = id (*)(id, SEL);
struct Route {
    Class auth, phone;
    Method app, web, shared, first, second;
    App original;
    uintptr_t caller;
};
static Route route;

static Method checked(Class cls, const char *name, const char *types, uintptr_t address) {
    Method method = class_getInstanceMethod(cls, sel_registerName(name));
    if (!method || reinterpret_cast<uintptr_t>(method_getImplementation(method)) != address)
        return nullptr;
    const char *actual = method_getTypeEncoding(method);
    return actual && strcmp(actual, types) == 0 ? method : nullptr;
}

static id get(id receiver, Method method) {
    return reinterpret_cast<Getter>(method_getImplementation(method))(receiver, method_getName(method));
}

static void preferWeb(id manager, SEL cmd, id permissions, id state) {
    const uintptr_t caller = reinterpret_cast<uintptr_t>(__builtin_return_address(0));
    if (caller == route.caller && object_getClass(manager) == route.auth &&
        cmd == method_getName(route.app) && [NSThread isMainThread]) {
        id phone = get(route.phone, route.shared);
        // Preserve both optional phone flows. The ordinary no-client branch
        // at 0x114360c forwards the SDK's original arguments with two nils.
        if (object_getClass(phone) == route.phone && !get(phone, route.first) &&
            !get(phone, route.second)) {
            auto present = reinterpret_cast<Web>(method_getImplementation(route.web));
            present(manager, method_getName(route.web), permissions, nil, nil, state);
            return;
        }
    }
    route.original(manager, cmd, permissions, state);
}

static void install(uintptr_t base) {
    id version = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"];
    if (![version isKindOfClass:NSString.class] || (![version isEqualToString:@"4.0.4"] && ![version isEqualToString:@"4.0.5"])) return;
    Class auth = objc_lookUpClass("TapAuthManager");
    Class phone = objc_lookUpClass("TapPhoneLoginManager");
    Class view = objc_lookUpClass("TTLoginWebView");
    if (!auth || !phone || !view || route.original) return;
    if (!checked(auth, "requestTapTapPermissions:handler:", "v32@0:8@16@?24", base + 0x114320c) ||
        !checked(view, "initWithPermissions:state:info:phoneVerifyToken:perferedLoginType:preapproved:",
                 "@60@0:8@16@24@32@40@48B56", base + 0x114bb44)) return;
    Method app = checked(auth, "requestTapTapPermissions:fromAppWithState:",
                         "v32@0:8@16@24", base + 0x1144470);
    Method web = checked(auth, "requestTapTapPermissions:phoneVerifyToken:perferedLoginType:fromWebWithState:",
                         "v48@0:8@16@24@32@40", base + 0x1144ac0);
    Method shared = checked(object_getClass(phone), "sharedInstance", "@16@0:8", base + 0x11499c4);
    Method first = checked(phone, "clientResultHandler", "@?16@0:8", base + 0x1149a34);
    Method second = checked(phone, "clientResultHandler2", "@?16@0:8", base + 0x1149a54);
    if (!app || !web || !shared || !first || !second) return;
    route = {auth, phone, app, web, shared, first, second,
             reinterpret_cast<App>(method_getImplementation(app)), base + appReturn};
    method_setImplementation(app, reinterpret_cast<IMP>(preferWeb));
}

// The framework can load before or after Unity. Defer Objective-C work until
// dyld has finished registering the matching image's classes.
static void imageAdded(const mach_header *header, intptr_t) {
    if (header->magic != MH_MAGIC_64 || header->cputype != CPU_TYPE_ARM64) return;
    auto p = reinterpret_cast<const unsigned char *>(header) + sizeof(mach_header_64);
    auto end = p + header->sizeofcmds;
    for (uint32_t i = 0; i < header->ncmds && end - p >= sizeof(load_command); ++i) {
        auto lc = reinterpret_cast<const load_command *>(p);
        if (lc->cmdsize < sizeof(load_command) || lc->cmdsize > end - p) return;
        if (lc->cmd == LC_UUID && lc->cmdsize == sizeof(uuid_command)) {
            auto uuid = reinterpret_cast<const uuid_command *>(p);
            if (memcmp(uuid->uuid, imageUUID, sizeof(imageUUID)) == 0 || memcmp(uuid->uuid, imageUUID405, sizeof(imageUUID405)) == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{ install(reinterpret_cast<uintptr_t>(header)); });
            }
            return;
        }
        p += lc->cmdsize;
    }
}

__attribute__((constructor)) static void registerTapPresentation() {
    _dyld_register_func_for_add_image(imageAdded);
}
} // namespace

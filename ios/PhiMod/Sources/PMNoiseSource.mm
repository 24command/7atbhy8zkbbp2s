#import "PMNoiseSource.h"
#include "../Core/PMNoiseDecode.hpp"
namespace {
using namespace pmnoise::decode;
struct View {
    id value = nil;
    Kind kind() const {
        if (!value)
            return Missing;
        if (value == NSNull.null)
            return Null;
        if ([value isKindOfClass:NSDictionary.class])
            return Object;
        if ([value isKindOfClass:NSArray.class])
            return Array;
        if ([value isKindOfClass:NSString.class])
            return String;
        if ([value isKindOfClass:NSNumber.class])
            return CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID() ? Bool : Number;
        throw std::invalid_argument("unknown JSON value");
    }
    View operator[](const char *key) const {
        return { kind() == Object ? [(NSDictionary *)value objectForKey:@(key)] : nil };
    }
    View at(size_t i) const { return {[(NSArray *)value objectAtIndex:i]}; }
    size_t size() const { return [(NSArray *)value count]; }
    bool boolean() const { return [value boolValue]; }
    double num() const { return [value doubleValue]; }
    std::string str() const {
        NSData *b = [(NSString *)value dataUsingEncoding:NSUTF8StringEncoding];
        return b.length ? std::string((const char *)b.bytes, b.length) : std::string();
    }
};
// Resolve symlinks before opening any relative resource. Do not scan neighbouring songs.
NSString *contained(NSString *root, NSString *relative) {
    pmnoise::ensureNoise(root.isAbsolutePath, "expected absolute resource root");
    NSString *base = root.stringByStandardizingPath.stringByResolvingSymlinksInPath;
    NSString *path =
        [base stringByAppendingPathComponent:relative].stringByStandardizingPath.stringByResolvingSymlinksInPath;
    pmnoise::ensureNoise([path hasPrefix:[base stringByAppendingString:@"/"]], "noise resource outside root");
    return path;
}
View json(NSString *path, NSUInteger limit) {
    NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if (![attrs[NSFileType] isEqual:NSFileTypeRegular] || [attrs[NSFileSize] unsignedLongLongValue] > limit)
        throw std::invalid_argument(std::string("missing, nonregular or oversized: ") + path.UTF8String);
    NSError *error = nil;
    NSData *bytes = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:&error];
    id value = bytes && bytes.length <= limit
                   ? [NSJSONSerialization JSONObjectWithData:bytes options:0 error:&error]
                   : nil;
    if (!value)
        throw std::invalid_argument(std::string("cannot read JSON: ") + path.UTF8String);
    return {value};
}
}
static std::unique_ptr<const pmnoise::Chart> load(NSString *songFolder, NSString *resourceRoot,
                                                  NSString *bundledRoot, NSError **error, bool gameplay) {
    try {
        @autoreleasepool {
            auto source = json(contained(songFolder, @"source.rpe.json"), 64u << 20);
            auto readConfig = [&](const std::string &skin) -> View {
                if (gameplay) return {};
                NSString *name = [NSString stringWithUTF8String:skin.c_str()];
                NSString *rel = [name stringByAppendingPathComponent:@"config.json"];
                auto *p = contained(resourceRoot ?: songFolder, rel);
                if ([NSFileManager.defaultManager fileExistsAtPath:p])
                    return json(p, 1u << 20);
                if (skin == "shader/NoiseField" || skin == "shader/Ocean") {
                    if (!bundledRoot)
                        throw std::invalid_argument("missing package and bundled config for " + skin);
                    return json(contained(bundledRoot,
                                          [name.lastPathComponent stringByAppendingPathComponent:@"config.json"]),
                                1u << 20);
                }
                return {}; // custom skin without config: default full-resolution mask
            };
            return std::make_unique<const pmnoise::Chart>(pmnoise::decode::chart(source, readConfig));
        }
    } catch (const std::exception &ex) {
        if (error)
            *error = [NSError errorWithDomain:@"PMNoiseSource"
                                         code:1
                                     userInfo:@{
                                         NSLocalizedDescriptionKey : [NSString stringWithUTF8String:ex.what()]
                                             ?: @"RPEN noise source error"
                                     }];
        return nullptr;
    }
}

std::unique_ptr<const pmnoise::Chart> PMNoiseLoad(NSString *folder, NSString *resources, NSString *bundle, NSError **error) {
    return load(folder, resources, bundle, error, false);
}
std::unique_ptr<const pmnoise::Chart> PMNoiseLoadGameplay(NSString *folder, NSError **error) {
    return load(folder, nil, nil, error, true);
}

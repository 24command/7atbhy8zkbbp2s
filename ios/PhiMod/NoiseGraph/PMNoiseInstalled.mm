#include "PMNoiseInstalled.hpp"
#import "../Sources/PMRPENSkinResource.h"
#include <cmath>
#include <fstream>
#include <stdexcept>
namespace pmnoise::gpu {
namespace {
using Error = std::runtime_error;
NSDictionary *dict(id x) {
    if (![x isKindOfClass:NSDictionary.class])
        throw Error("expected skin object");
    return x;
}
std::string text(id x) {
    if (![x isKindOfClass:NSString.class])
        throw Error("expected skin string");
    NSData *b = [x dataUsingEncoding:NSUTF8StringEncoding];
    if (!b || !b.length)
        return {};
    std::string s(static_cast<const char *>(b.bytes), b.length);
    if (s.find('\0') != s.npos)
        throw Error("NUL in skin string");
    return s;
}
double num(id x) {
    if (![x isKindOfClass:NSNumber.class] || !std::isfinite([x doubleValue]))
        throw Error("expected finite skin number");
    return [x doubleValue];
}
void values(id x, Values &out, bool layer) {
    if (x)
        for (id key in dict(x)) {
            id v = x[key];
            auto &a = out[text(key)];
            if ([v isKindOfClass:NSArray.class]) {
                NSUInteger n = [v count];
                if (!n || n > 4 || (layer && n != 2 && n != 4))
                    throw Error("bad parameter arity");
                for (id item in v)
                    a.push_back(num(item));
            } else
                a.push_back(num(v));
        }
}
Scale scale(NSDictionary *o) {
    return {o[@"scaleX"] ? num(o[@"scaleX"]) : 1., o[@"scaleY"] ? num(o[@"scaleY"]) : 1.};
}
std::vector<uint8_t> bytes(NSString *path, size_t limit) {
    if (!path)
        throw Error("missing skin resource");
    std::ifstream in(path.fileSystemRepresentation, std::ios::binary | std::ios::ate);
    auto n = in.tellg();
    if (n <= 0 || uint64_t(n) > limit)
        throw Error("empty, oversized, or unavailable skin resource: " + text(path.lastPathComponent));
    std::vector<uint8_t> out(static_cast<size_t>(n));
    in.seekg(0);
    if (!in.read(reinterpret_cast<char *>(out.data()), out.size()))
        throw Error("short skin resource");
    return out;
}
}
InstalledSkin loadInstalled(NSString *folder, NSDictionary *layer, const BundledFile &bundled) {
    NSString *skin = dict(layer)[@"skin"];
    auto key = text(skin);
    if (key.rfind("shader/", 0) != 0 || key.find('/', 7) != key.npos || key.size() <= 7 ||
        key.substr(7) == "." || key.substr(7) == ".." || key.find_first_of("\\:?#") != key.npos)
        throw Error("invalid skin root");
    auto resolve = [folder = [folder copy], skin = [skin copy],
                    bundled](const std::string &relative) -> NSString * {
        auto name = [NSString stringWithUTF8String:relative.c_str()];
        NSString *path = PMRPENSkinFile(folder, skin, name);
        if (!path && bundled && ([skin isEqual:@"shader/NoiseField"] || [skin isEqual:@"shader/Ocean"]))
            path = bundled(skin, name);
        return path;
    };
    Spec spec;
    auto cfg = resolve("config.json");
    if (!cfg) {
        if (key == "shader/NoiseField" || key == "shader/Ocean")
            throw Error("missing required installed or bundled config.json for " + key);
        spec.passes.push_back({"main.glsl", "$screen"});
    } else {
        auto data = bytes(cfg, 1 << 20);
        NSDictionary *o = dict([NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:data.data()
                                                                                      length:data.size()]
                                                               options:0
                                                                 error:nullptr]);
        if (num(o[@"version"]) != 1)
            throw Error("expected skin config version 1");
        if ([layer[@"channel"] isEqual:@"low"] && o[@"lowPerformance"] && o[@"lowPerformance"] != NSNull.null)
            o = dict(o[@"lowPerformance"]);
        if (o[@"blockMask"])
            spec.mask = scale(dict(o[@"blockMask"]));
        if (o[@"targets"])
            for (id k in dict(o[@"targets"])) {
                auto t = dict(o[@"targets"][k]);
                Target target;
                target.scale = scale(t);
                std::string fmt = text(t[@"format"] ?: @"rgba8");
                if (fmt == "r8")
                    target.format = Format::R8;
                else if (fmt == "rg8")
                    target.format = Format::RG8;
                else if (fmt != "rgba8")
                    throw Error("unsupported target format");
                target.noClear = t[@"noClear"] && num(t[@"noClear"]) != 0;
                target.linear = [t[@"filter"] isEqual:@"linear"];
                spec.targets[text(k)] = target;
            }
        NSArray *passes = o[@"passes"];
        if (![passes isKindOfClass:NSArray.class] || passes.count > 64)
            throw Error("invalid passes");
        for (id item in passes) {
            auto p = dict(item);
            Pass pass;
            pass.shader = text(p[@"shader"]);
            pass.output = text(p[@"output"]);
            if (p[@"inputs"])
                for (id k in dict(p[@"inputs"]))
                    pass.inputs[text(k)] = text(p[@"inputs"][k]);
            values(p[@"constants"], pass.constants, false);
            spec.passes.push_back(std::move(pass));
        }
    }
    values(layer[@"parameters"], spec.parameters, true);
    return {compileGraph(spec,
                         [&](const std::string &name) {
                             auto b = bytes(resolve(name), 1 << 20);
                             return std::string(b.begin(), b.end());
                         }),
            [resolve](const std::string &name) { return bytes(resolve(name), 32 << 20); }};
}
}

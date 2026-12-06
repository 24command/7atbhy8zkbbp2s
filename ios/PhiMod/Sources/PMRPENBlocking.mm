#include "PMRPENBlocking.hpp"
#include <string_view>
#import "PMContentStore.h"
#import "PMDiagnostics.h"
#import "PMNoiseSource.h"
#include "PMContentRuntime.hpp"
#include "../Core/PMNoiseTouch.hpp"

namespace pmrpen {
using pmbridge::Runtime;
using pmbridge::P;
namespace {
struct Vec3 { float x, y, z; };
struct Rect { float x, y, w, h; };
std::unique_ptr<const pmnoise::Chart> geometry;
uint32_t levelRoot, previousList, carrierList;
bool mirror, sampled, warned;
float aspect;
pmnoise::TouchPlane plane;
std::vector<std::vector<pmnoise::Zone>> zones;
P target(Runtime &r, uint32_t root) { return root ? r.gchandle_get_target(root) : nullptr; }

// Older installs lack the importer hint. Map their source once per file revision and
// only enter the JSON decoder for a possible nonempty interval. Escaped JSON keys
// take the conservative decoder path. False positives cannot activate the carrier.
NSCache<NSString *, NSArray *> *legacyHints() {
    static NSCache<NSString *, NSArray *> *cache = [] {
        NSCache *c = [NSCache new];
        c.countLimit = 128;
        return c;
    }();
    return cache;
}
bool mayHaveIntervals(NSString *folder, NSString *path, NSArray *__strong &stamp) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *meta = [folder stringByAppendingPathComponent:@"conversion.json"];
    if ([[files attributesOfItemAtPath:meta error:nil] fileSize] <= (1u << 20)) {
        NSData *data = [NSData dataWithContentsOfFile:meta];
        id info = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        id hint = [info isKindOfClass:NSDictionary.class] ? info[@"rpenNoiseGameplay"] : nil;
        if ([hint isKindOfClass:NSNumber.class]) return [hint boolValue];
    }
    NSDictionary *attrs = [files attributesOfItemAtPath:path error:nil];
    if (!attrs || attrs.fileSize > (64u << 20)) return false;
    auto cache = legacyHints();
    stamp = @[attrs.fileModificationDate ?: NSNull.null, @(attrs.fileSize), attrs[NSFileSystemFileNumber] ?: @0];
    NSArray *previous = [cache objectForKey:path];
    if ([previous.firstObject isEqual:stamp]) return [previous.lastObject boolValue];
    NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (!data.length) return false;
    std::string_view bytes(static_cast<const char *>(data.bytes),data.length);
    bool maybe = bytes.find("\\u") != bytes.npos;
    const std::string_view key = "\"activeIntervals\"";
    size_t pos = 0;
    while (!maybe && (pos = bytes.find(key,pos)) != bytes.npos) {
        pos += key.size();
        auto colon = bytes.find_first_not_of(" \t\r\n",pos);
        if (colon == bytes.npos || bytes[colon] != ':') continue;
        auto open = bytes.find_first_not_of(" \t\r\n",colon+1);
        if (open == bytes.npos || bytes[open] != '[') continue;
        auto first = bytes.find_first_not_of(" \t\r\n",open+1);
        maybe = first != bytes.npos && bytes[first] == '{';
    }
    [cache setObject:@[stamp,@(maybe)] forKey:path];
    return maybe;
}

void sampleFrame(Runtime &r, P judge) {
    P camera = r.get<P>(judge, "mainCamera");
    if (!r.alive(camera)) throw std::runtime_error("RPEN judge camera unavailable");
    P preview = r.get<P>(judge, "previewElementUpdateControl");
    P viewCamera = preview ? r.get<P>(preview, "previewCam") : nullptr;
    if (!r.alive(viewCamera)) viewCamera = camera;
    Rect rect = r.unbox<Rect>(r.call(viewCamera, "get_pixelRect"));
    float cameraAspect = r.unbox<float>(r.call(viewCamera, "get_aspect"));
    if (!(rect.w > 0 && rect.h > 0 && cameraAspect > 0)) throw std::runtime_error("empty chart viewport");
    float width = rect.w * std::min(1.f, (16.f/9.f) / cameraAspect);
    float left = rect.x + (rect.w - width) * .5f;
    auto world = [&](float x, float y) -> pmnoise::Point {
        Vec3 screen{x,y,0};
        auto p = r.unbox<Vec3>(r.call(camera,"ScreenToWorldPoint",{"UnityEngine.Vector3"},{&screen}));
        return {p.x,p.y};
    };
    plane = {world(left,rect.y), world(left+width,rect.y), world(left,rect.y+rect.h)};
    aspect = width / rect.h;
    double seconds = r.get<float>(judge,"nowTime"); // stock writes it before CheckBlocks
    for (size_t i=0; i<zones.size(); ++i) pmnoise::sample(geometry->layers[i],seconds,aspect,zones[i]);
    sampled = true;
}
}
void clear(Runtime &r) {
    geometry.reset(); zones.clear(); sampled = warned = false;
    try {
        if (carrierList) {
            P chart = r.get<P>(target(r,levelRoot),"chart");
            if (chart && r.get<P>(chart,"blockAreaList") == target(r,carrierList))
                r.put(chart,"blockAreaList",target(r,previousList));
        }
    } catch (const std::exception &e) { PMDiagnosticsWrite(e.what()); }
    for (auto root : {&levelRoot,&previousList,&carrierList}) {
        if (*root) r.gchandle_free(*root);
        *root = 0;
    }
}
void install(Runtime &r, P level) {
    clear(r);
    NSString *idString = pmcontent::gameplayChartID(r);
    if (!idString.length) return;
    NSString *folder = [PMContentStore.shared asset:idString];
    NSString *path = [folder stringByAppendingPathComponent:@"source.rpe.json"];
    NSArray *legacyStamp = nil;
    if (!folder.length || !mayHaveIntervals(folder,path,legacyStamp)) return;
    NSError *error = nil;
    auto chart = PMNoiseLoadGameplay(folder,&error);
    if (!chart) { PMDiagnosticsWrite(error.localizedDescription.UTF8String); return; }
    bool active = false;
    for (auto &layer : chart->layers) for (auto &area : layer.areas) active |= !area.intervals.empty();
    if (!active) {
        if (legacyStamp) [legacyHints() setObject:@[legacyStamp,@NO] forKey:path];
        return; // e.g. all 1108 Con::neC Next areas are visual-only
    }
    if (chart->needsProjection) { PMDiagnosticsWrite("RPEN blocking skipped: spatial camera projection unavailable"); return; }
    P start = r.get<P>(r.mainGame(),"levelStartInfo");
    mirror = start && r.get<bool>(start,"<mirror>k__BackingField");
    P native = r.get<P>(level,"chart"), old = r.get<P>(native,"blockAreaList");
    levelRoot = r.gchandle_new(level,false);
    if (!r.count(old)) {
        // Level.Start constructs HasBlocks, BlockRender and preview controls from the list AFTER
        // SetInformation returns. Give it one expired offscreen block. Preserve the original list.
        P temp = r.object_new(r.klass("Chart"));
        uint32_t keep = r.gchandle_new(temp,false);
        try {
            const char *json = R"({"blockAreaList":[{"bottomLeftPercentage":{"x":-10,"y":-10},"topRightPercentage":{"x":-9,"y":-9},"appearTime":-4,"enableTime":-3,"disableTime":-2,"disappearTime":-1,"rotateEvents":[],"moveEvents":[],"scaleEvents":[]}]})";
            r.stat(r.type("UnityEngine","JsonUtility"),"FromJsonOverwrite",{"System.String","System.Object"},{r.string_new(json),temp});
            P list = r.get<P>(temp,"blockAreaList");
            if (r.count(list)!=1) throw std::runtime_error("RPEN carrier did not deserialize");
            previousList = old ? r.gchandle_new(old,false) : 0;
            carrierList = r.gchandle_new(list,false);
            r.put(native,"blockAreaList",list);
        } catch (...) { r.gchandle_free(keep); clear(r); throw; }
        r.gchandle_free(keep);
    }
    zones.resize(chart->layers.size()); geometry = std::move(chart);
    PMDiagnosticsWrite("RPEN judgment geometry installed for stock CheckBlocks");
}
void beginJudge() { sampled = false; }
bool blocking(Runtime &r, P judge, float x, float y, P *out) {
    if (!geometry || !out) return false;
    try {
        if (judge != r.get<P>(target(r,levelRoot),"judgeControl")) return false;
        if (!sampled) sampleFrame(r,judge);
        auto point = plane.chartPoint({x,y},aspect,mirror);
        if (!point) return false;
        for (const auto &layer : zones) if (pmnoise::blocks(layer,*point,aspect)) {
            P preview = r.get<P>(judge,"previewElementUpdateControl");
            P list = preview ? r.get<P>(preview,"previewBlocks") : nullptr;
            P block = r.count(list) ? r.at(list,0) : nullptr;
            if (!r.alive(block)) return false;
            *out = block;
            return true;
        }
    } catch (const std::exception &e) {
        if (!warned) { PMDiagnosticsWrite(e.what()); warned = true; }
    }
    return false;
}
}

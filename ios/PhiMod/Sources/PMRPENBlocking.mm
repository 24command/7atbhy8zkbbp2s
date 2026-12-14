#include "PMRPENBlocking.hpp"
#include <string_view>
#include "../Core/PMStockMarker.hpp"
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

struct Color {
    float r, g, b, a;
};
struct MaterialTint {
    struct Property {
        const char *key;
        Color color;
    };
    uint32_t root = 0;
    std::vector<Property> saved;
    std::optional<std::array<uint8_t, 3>> applied;
    void reset(Runtime &r) {
        if (!root)
            return;
        try {
            P mat = target(r, root);
            if (r.alive(mat))
                for (auto &p : saved)
                    r.call(mat, "SetColor", {"System.String", "UnityEngine.Color"},
                           {r.string_new(p.key), &p.color});
        } catch (const std::exception &e) {
            PMDiagnosticsWrite(e.what());
        }
        r.gchandle_free(root);
        root = 0;
        saved.clear();
        applied.reset();
    }
    void update(Runtime &r, P mat, const std::array<uint8_t, 3> &rgb) {
        if (mat != target(r, root)) {
            reset(r);
            if (!r.alive(mat))
                return;
            root = r.gchandle_new(mat, false);
            for (auto key : {"_FillColor", "_EdgeColor", "_OutlineColor", "_TouchGlowColor", "_GlowColor", "_NoiseTint"}) {
                if (!r.unbox<bool>(r.call(mat, "HasProperty", {"System.String"}, {r.string_new(key)})))
                    continue;
                saved.push_back(
                    {key, r.unbox<Color>(r.call(mat, "GetColor", {"System.String"}, {r.string_new(key)}))});
            }
        }
        if (!root || applied == rgb)
            return;
        for (auto &p : saved) {
            Color c{rgb[0] / 255.f, rgb[1] / 255.f, rgb[2] / 255.f, p.color.a};
            r.call(mat, "SetColor", {"System.String", "UnityEngine.Color"}, {r.string_new(p.key), &c});
        }
        applied = rgb;
    }
};
MaterialTint tints[4];
const std::vector<pmnoise::Marker> *markers = nullptr;
const std::vector<pmnoise::Area> *plainAreas = nullptr;
std::vector<uint8_t> visible;

// Older installs lack the importer hint. Map their source once per file revision and
// also recognize visual-only areas with empty intervals. Escaped JSON keys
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
        if ([hint isKindOfClass:NSNumber.class] && [hint boolValue]) return true;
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
    maybe |= bytes.find("\"bottomLeft\"") != bytes.npos;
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
    // A preview RenderTexture may have different pixel dimensions from the actual
    // display. Use the same normalized viewport as PMNoiseUnityInput.
    Rect rect = r.unbox<Rect>(r.call(viewCamera, "get_rect"));
    P screenType=r.type("UnityEngine","Screen");
    int sw=r.unbox<int>(r.stat(screenType,"get_width")),sh=r.unbox<int>(r.stat(screenType,"get_height"));
    rect.x*=sw;rect.w*=sw;rect.y*=sh;rect.h*=sh;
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
    markers=nullptr; plainAreas=nullptr; visible.clear();
    for(auto &t:tints)t.reset(r);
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
    if (!folder.length || (!mayHaveIntervals(folder,path,legacyStamp) && !pmcontent::hasLegacyMarkers(idString))) return;
    NSError *error = nil;
    auto chart = PMNoiseLoadGameplay(folder,&error);
    if (!chart) { PMDiagnosticsWrite(error.localizedDescription.UTF8String); return; }
    const auto *source = chart->layers.empty() || chart->layers.back().markers.empty()
        ? nullptr : &chart->layers.back().markers;
    // Skinless RPEN uses the same native block controls as texture markers.
    // Leave skinned layers on Metal and never tint plain blocks from marker RGB.
    const auto *plain = chart->layers.size()==1 && chart->layers.front().skin.empty() &&
        !source && !chart->layers.front().areas.empty() ? &chart->layers.front().areas : nullptr;
    bool active = source || plain;
    for (auto &layer : chart->layers) for (auto &area : layer.areas) active |= !area.intervals.empty();
    if (!active) {
        if (legacyStamp) [legacyHints() setObject:@[legacyStamp,@NO] forKey:path];
        return; // e.g. all 1108 Con::neC Next areas are visual-only
    }
    if (plain && plain->size() > 1024) {
        PMDiagnosticsWrite("RPEN native block budget exceeded; keeping judgment only");
        plain = nullptr;
    }
    if (chart->needsProjection) { PMDiagnosticsWrite("RPEN blocking skipped: spatial camera projection unavailable"); return; }
    P start = r.get<P>(r.mainGame(),"levelStartInfo");
    mirror = start && r.get<bool>(start,"<mirror>k__BackingField");
    P native = r.get<P>(level,"chart"), old = r.get<P>(native,"blockAreaList");
    if (r.count(old)) plain = nullptr;
    if (source && r.count(old)) throw std::runtime_error("Cannot replace existing native blocks with custom regions");
    levelRoot = r.gchandle_new(level,false);
    if (!r.count(old)) {
        // Level.Start constructs HasBlocks, BlockRender and preview controls from the list AFTER
        // SetInformation returns. Next keeps an offscreen carrier active for the stock touch and audio path. Markers use real stock controls.
        P temp = r.object_new(r.klass("Chart"));
        uint32_t keep = r.gchandle_new(temp,false);
        try {
            std::string json = source ? pmnoise::stockList(*source) : plain ? pmnoise::stockList(*plain) : R"({"blockAreaList":[{"bottomLeftPercentage":{"x":-10,"y":-10},"topRightPercentage":{"x":-9,"y":-9},"appearTime":-100,"enableTime":-100,"disableTime":1000000,"disappearTime":1000001,"rotateEvents":[],"moveEvents":[],"scaleEvents":[]}]})";
            r.stat(r.type("UnityEngine","JsonUtility"),"FromJsonOverwrite",{"System.String","System.Object"},{r.string_new(json.c_str()),temp});
            P list = r.get<P>(temp,"blockAreaList");
            if (r.count(list)!=(source ? int(source->size()) : plain ? int(plain->size()) : 1)) throw std::runtime_error("RPEN carrier did not deserialize");
            previousList = old ? r.gchandle_new(old,false) : 0;
            carrierList = r.gchandle_new(list,false);
            r.put(native,"blockAreaList",list);
        } catch (...) { r.gchandle_free(keep); clear(r); throw; }
        r.gchandle_free(keep);
    }
    zones.resize(chart->layers.size()); geometry = std::move(chart); markers=source; plainAreas=plain;
    if (plain) visible.assign(plain->size(),0);
    PMDiagnosticsWrite("RPEN judgment geometry installed for stock CheckBlocks");
}
bool ownsCarrierTouches(Runtime &r, P judge) {
    if (!carrierList || !judge) return false;
    try { return judge == r.get<P>(target(r, levelRoot), "judgeControl"); }
    catch (const std::exception &e) {
        if (!warned) { PMDiagnosticsWrite(e.what()); warned = true; }
        return false;
    }
}
void markerFrame(Runtime &r, P progress) {
    if ((!markers && !plainAreas) || !progress)
        return;
    try {
        P judge = r.get<P>(progress, "judgeControl");
        if (!ownsCarrierTouches(r, judge))
            return;
        P preview = r.get<P>(judge, "previewElementUpdateControl");
        if (!r.alive(preview))
            return;
        P list = r.get<P>(preview, "previewBlocks");
        size_t count = markers ? markers->size() : plainAreas->size();
        if (!list || size_t(r.count(list)) != count)
            return;
        float width = r.get<float>(preview, "screenWidth"), height = r.get<float>(preview, "screenHeight");
        if (!(width > 0 && height > 0))
            return;
        float now = r.get<float>(progress, "nowTime");
        std::optional<std::array<uint8_t, 3>> palette[3];
        for (size_t i = 0; i < count; ++i) {
            auto b = markers ? pmnoise::stockMarker((*markers)[i], now, width / height, mirror)
                             : pmnoise::stockArea((*plainAreas)[i], now, width / height, mirror);
            if (plainAreas && !b.zone && !visible[i]) continue;
            P block = r.at(list, int(i));
            if (!r.alive(block))
                continue;
            P info = r.get<P>(block, "blockInfo");
            const char *keys[] = {"appearTime", "enableTime", "disableTime", "disappearTime"};
            for (int j = 0; j < 4; ++j)
                r.put(info, keys[j], b.times[j]);
            r.put(info, "bottomLeftPercentage", b.low);
            r.put(info, "topRightPercentage", b.high);
            r.call(block, "UpdateBlocksTransform");
            r.call(block, "UpdateBlockActivation");
            if (plainAreas) visible[i] = b.zone.has_value();
            if (!b.zone)
                continue;
            Vec3 angles{0, 0, b.degrees};
            r.call(r.call(block, "get_transform"), "set_localEulerAngles", {"UnityEngine.Vector3"},
                   {&angles});
            if (plainAreas) continue;
            // Stock materials are shared by phase. Last z-order wins within each phase.
            palette[b.zone->state == pmnoise::Active ? 0 : 1] = b.zone->tint;
            if (b.zone->state == pmnoise::Ready)
                palette[2] = b.zone->tint;
        }
        if (plainAreas) return;
        P render = r.get<P>(preview, "<BlockRender>k__BackingField");
        if (!r.alive(render))
            return;
        const char *names[] = {"activeBlockMaterial", "disabledBlockMaterial", "blockReadyMaterial"};
        for (int j = 0; j < 3; ++j)
            if (palette[j])
                tints[j].update(r, r.get<P>(render, names[j]), *palette[j]);
        if (palette[0])
            tints[3].update(r, r.get<P>(render, "touchEffectMaterial"), *palette[0]);
    } catch (const std::exception &e) {
        if (!warned) {
            PMDiagnosticsWrite(e.what());
            warned = true;
        }
    }
}
void beginJudge() { sampled = false; }
bool blocking(Runtime &r, P judge, float x, float y, P *out) {
    if (!geometry || !out) return false;
    if (carrierList) *out = nullptr;
    try {
        if (judge != r.get<P>(target(r,levelRoot),"judgeControl")) return false;
        if (!sampled) sampleFrame(r,judge);
        auto point = plane.chartPoint({x,y},aspect,mirror);
        if (!point) return false;
        for (const auto &layer : zones) if (pmnoise::blocks(layer,*point,aspect)) {
            P preview = r.get<P>(judge,"previewElementUpdateControl");
            P list = preview ? r.get<P>(preview,"previewBlocks") : nullptr;
            int index=0;
            if (plainAreas) {
                for (const auto &z : layer) if (z.state == pmnoise::Active && pmnoise::blocks({z},*point,aspect)) {
                    auto it = std::lower_bound(plainAreas->begin(), plainAreas->end(), z.areaIndex,
                        [](const auto &a, size_t id){ return a.index < id; });
                    if (it != plainAreas->end()) index = int(it - plainAreas->begin());
                    break;
                }
            }
            if(markers && !layer.empty() && layer.front().marker) {
                for(const auto &z:layer)if(z.state==pmnoise::Active && pmnoise::blocks({z},*point,aspect)) {
                    auto it=std::find_if(markers->begin(),markers->end(),[&](const auto &m){return m.index==z.areaIndex;});
                    if(it!=markers->end())index=int(it-markers->begin());
                    break;
                }
            }
            P block = r.count(list)>index ? r.at(list,index) : nullptr;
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

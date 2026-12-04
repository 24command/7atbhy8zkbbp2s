#include "PMNoisePresenter.hpp"
#include "../Core/PMNoiseMask.hpp"
#include <mutex>
#include <atomic>
#include <stdexcept>

namespace pmnoise::gpu {
namespace {
using Error = std::runtime_error;

MTLPixelFormat byteFormat(MTLPixelFormat f) {
    switch (f) {
    case MTLPixelFormatRGBA8Unorm:
    case MTLPixelFormatRGBA8Unorm_sRGB: return MTLPixelFormatRGBA8Unorm;
    case MTLPixelFormatBGRA8Unorm:
    case MTLPixelFormatBGRA8Unorm_sRGB: return MTLPixelFormatBGRA8Unorm;
    default: throw Error("RPEN presenter requires RGBA8 or BGRA8 (unorm or sRGB)");
    }
}

// Nominal GPU texture + upload payload, not driver allocation or process RSS. Count graph
// scratch and decoded images as well as our own rect-sized copies and masks.
struct TextureBudget {
    uint64_t remaining = 256ull << 20;
    void charge(uint64_t n) {
        if (n > remaining) throw Error("RPEN presenter exceeds 256 MiB resource budget");
        remaining -= n;
    }
    void charge(Size d, unsigned bpp) { charge(uint64_t(d.first) * d.second * bpp); }
};

id<MTLTexture> makeTexture(id<MTLDevice> device, Size size, MTLPixelFormat format,
                           MTLTextureUsage usage) {
    auto desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:size.first
                                                                  height:size.second mipmapped:NO];
    desc.usage = usage;
    // Device allocations (not heap aliases): classic Metal tracks their GPU hazards.
    desc.storageMode = MTLStorageModePrivate;
    auto t = [device newTextureWithDescriptor:desc];
    if (!t) throw Error("could not allocate RPEN presenter texture");
    return t;
}

// Read texel centers by integer address (no sampling, filtering or edge loss).
// Both endpoints use this flip: Metal top row <-> graph row zero (Phira v=0).
constexpr char flipMSL[] = R"MSL(
#include <metal_stdlib>
using namespace metal;
vertex float4 presenterVertex(uint i [[vertex_id]]) {
    return float4(i == 1 ? 3.0 : -1.0, i == 2 ? 3.0 : -1.0, 0.0, 1.0);
}
fragment float4 presenterFlip(float4 p [[position]], texture2d<float, access::read> src [[texture(0)]]) {
    return src.read(uint2(uint(p.x), src.get_height() - 1u - uint(p.y)));
}
)MSL";

id<MTLRenderPipelineState> flipPipeline(id<MTLDevice> device, id<MTLLibrary> lib, MTLPixelFormat format) {
    auto d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [lib newFunctionWithName:@"presenterVertex"];
    d.fragmentFunction = [lib newFunctionWithName:@"presenterFlip"];
    d.colorAttachments[0].pixelFormat = format;
    NSError *error = nil;
    auto p = [device newRenderPipelineStateWithDescriptor:d error:&error];
    if (!p) throw Error(error.localizedDescription.UTF8String ?: "RPEN flip pipeline unavailable");
    return p;
}

void flip(id<MTLCommandBuffer> cb, id<MTLRenderPipelineState> pipeline, id<MTLTexture> src, id<MTLTexture> dst) {
    auto pass = [MTLRenderPassDescriptor renderPassDescriptor];
    auto color = pass.colorAttachments[0];
    color.texture = dst;
    color.loadAction = MTLLoadActionDontCare;
    color.storeAction = MTLStoreActionStore;
    auto enc = [cb renderCommandEncoderWithDescriptor:pass];
    if (!enc) throw Error("RPEN flip encoder unavailable");
    [enc setRenderPipelineState:pipeline];
    [enc setFragmentTexture:src atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
}

void copyRect(id<MTLCommandBuffer> cb, id<MTLTexture> src, MTLOrigin from, id<MTLTexture> dst,
              MTLOrigin to, MTLSize extent) {
    auto enc = [cb blitCommandEncoder];
    if (!enc) throw Error("RPEN rectangle blit encoder unavailable");
    [enc copyFromTexture:src sourceSlice:0 sourceLevel:0 sourceOrigin:from sourceSize:extent
               toTexture:dst destinationSlice:0 destinationLevel:0 destinationOrigin:to];
    [enc endEncoding];
}
} // namespace

struct Presenter {
    id<MTLDevice> device;
    Size viewport;
    MTLPixelFormat format;
    // raw is a view of snapshot (or the same object), never a drawable view.
    id<MTLTexture> snapshot, raw, chart;
    id<MTLRenderPipelineState> ingress, egress;
    struct Layer { OrderedSlot slot; id<MTLTexture> mask; NSUInteger offset, pitch; };
    struct Upload {
        id<MTLBuffer> buffer;
        // Non-owning CB identity. A strong reference here would create a cycle.
        std::atomic<const void *> owner{nullptr};
    };
    std::array<Upload, 3> uploads;
    std::mutex encoding;  // covers CPU encoder creation and initial queue binding only
    id<MTLCommandQueue> queue;
    std::vector<Layer> layers;
};

PresenterSession preparePresenter(id<MTLDevice> device, Size vp, MTLPixelFormat fmt,
                                  const std::vector<InstalledSkin> &skins) {
    if (!device || skins.empty() || skins.size() > 32) throw Error("expected a device and 1..32 RPEN layers");
    auto rawFmt = byteFormat(fmt);
    Scale{}.dims(vp);
    TextureBudget budget;
    budget.charge(vp, 8); // snapshot + chart, not a full drawable
    NSUInteger uploadBytes = 0;
    auto pitchFor = [](Size d) -> NSUInteger { return (d.first + 255u) & ~255u; };
    for (const auto &skin : skins) {
        validateSize(skin.graph, vp);
        budget.charge(vp, 8); // two prepareMetal screen ping-pong textures
        auto mask = skin.graph.mask.dims(vp);
        budget.charge(mask, 1); // protocol samples (packedRed, 0, 0, 1)
        uploadBytes += pitchFor(mask) * mask.second;
        for (const auto &kv : skin.graph.targets) {
            const auto &t = kv.second;
            budget.charge(t.scale.dims(vp), t.format == Format::R8 ? 1 : t.format == Format::RG8 ? 2 : 4);
        }
    }
    auto s = std::make_shared<Presenter>();
    budget.charge(s->uploads.size() * uint64_t(uploadBytes));
    for (auto &u : s->uploads) {
        u.buffer = [device newBufferWithLength:uploadBytes options:MTLResourceStorageModeShared];
        if (!u.buffer) throw Error("could not allocate RPEN upload ring");
    }
    s->device = device;
    s->viewport = vp;
    s->format = fmt;
    MTLTextureUsage rw = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    s->snapshot = makeTexture(device, vp, fmt, rawFmt == fmt ? rw : rw | MTLTextureUsagePixelFormatView);
    // RPEN $screen and graph intermediates are unorm display code values. Blit
    // same-format bytes; bypass sRGB decode AND encode on the private copy.
    // BGRA channel mapping is handled by typed Metal reads/writes, not a swizzle.
    s->raw = rawFmt == fmt ? s->snapshot : [s->snapshot newTextureViewWithPixelFormat:rawFmt];
    if (!s->raw) throw Error("RPEN drawable format has no compatible private unorm view");
    s->chart = makeTexture(device, vp, MTLPixelFormatRGBA8Unorm, rw);
    NSError *error = nil;
    auto lib = [device newLibraryWithSource:[NSString stringWithUTF8String:flipMSL] options:nil error:&error];
    if (!lib) throw Error(error.localizedDescription.UTF8String ?: "RPEN flip shader unavailable");
    s->ingress = flipPipeline(device, lib, MTLPixelFormatRGBA8Unorm);
    s->egress = rawFmt == MTLPixelFormatRGBA8Unorm ? s->ingress : flipPipeline(device, lib, rawFmt);
    NSUInteger offset = 0;
    for (const auto &skin : skins) {
        // prepareMetal calls readImage once per distinct GPU asset, before PNG
        // decoding. Charge the RGBA payload here; decodeImage validates the PNG.
        auto read = [&](const std::string &path) {
            auto png = skin.readImage(path);
            if (png.size() < 24) throw Error("truncated RPEN asset header");
            auto word = [&](size_t i) { return (uint32_t(png[i]) << 24) | (uint32_t(png[i+1]) << 16) |
                                              (uint32_t(png[i+2]) << 8) | png[i+3]; };
            budget.charge(Scale{}.dims({word(16), word(20)}), 4);
            return png;
        };
        auto slot = prepareOrderedMetal(device, skin.graph, vp, read);
        auto d = skin.graph.mask.dims(vp);
        auto mask = makeTexture(device, d, MTLPixelFormatR8Unorm, MTLTextureUsageShaderRead);
        s->layers.push_back({std::move(slot), mask, offset, pitchFor(d)});
        offset += pitchFor(d) * d.second;
    }
    return s;
}

namespace {
// Own exactly the objects referenced by the unretained CB, never the CB itself.
// Uncommitted CB destruction drops its completion block and returns the claim.
struct Flight {
    PresenterSession session;
    id<MTLTexture> drawable;
    Presenter::Upload *upload; // owned by session
    void release() {
        if (!session) return;
        drawable = nil;
        upload->owner.store(nullptr, std::memory_order_release);
        session.reset();
    }
    ~Flight() { release(); }
};
} // namespace

bool encodePresenter(const PresenterSession &s, id<MTLCommandBuffer> cb, id<MTLTexture> drawable,
                     PresenterRect rect, const std::vector<PresenterLayerFrame> &frames) {
    if (!s || !cb.commandQueue || cb.device != s->device || cb.status > MTLCommandBufferStatusEnqueued ||
        !drawable || drawable.device != s->device || drawable.pixelFormat != s->format ||
        drawable.textureType != MTLTextureType2D || drawable.sampleCount != 1 || drawable.framebufferOnly ||
        drawable.storageMode == MTLStorageModeMemoryless)
        throw Error("RPEN requires a stored, resolved, blit-capable drawable on the presenting device/CB");
    if (Size{rect.width, rect.height} != s->viewport || rect.x > drawable.width || rect.y > drawable.height ||
        rect.width > drawable.width - rect.x || rect.height > drawable.height - rect.y)
        throw Error("RPEN chart rectangle does not match prepared viewport or drawable bounds");
    if (frames.size() != s->layers.size()) throw Error("RPEN presenter layer count mismatch");
    for (size_t i = 0; i < frames.size(); ++i) {
        const auto &f = frames[i];
        auto tex = s->layers[i].mask;
        if (!f.frame || !f.mask || f.mask->width != int(tex.width) || f.mask->height != int(tex.height) ||
            f.mask->rgba.size() != 4 * tex.width * tex.height || !std::isfinite(f.frame->time) ||
            f.frame->touches.size() > 32)
            throw Error("RPEN mask dimensions, payload or frame invalid");
        for (const auto &touch : f.frame->touches)
            for (auto n : touch)
                if (!std::isfinite(n)) throw Error("RPEN touch contains a non-finite value");
    }
    std::unique_lock<std::mutex> lock(s->encoding, std::try_to_lock);
    if (!lock) return false;
    if (s->queue && s->queue != cb.commandQueue) throw Error("RPEN presenter command queue changed");
    const void *identity = (__bridge const void *)cb;
    Presenter::Upload *upload = nullptr;
    for (auto &u : s->uploads) {
        auto owner = u.owner.load(std::memory_order_acquire);
        if (owner == identity) return false; // don't replay the graph on one drawable submission
        if (!owner && !upload) upload = &u;
    }
    if (!upload) return false;
    auto flight = std::make_shared<Flight>();
    flight->upload = upload;
    flight->session = s;
    flight->drawable = drawable;
    upload->owner.store(identity);
    s->queue = cb.commandQueue;
    // Register before the first encoder; even a partially encoded CB owns this
    // exact staging region and drawable until completion or uncommitted teardown.
    [cb addCompletedHandler:^(id<MTLCommandBuffer>) { flight->release(); }];

    // The sole CPU-written GPU input is this submission's upload buffer. Pack
    // the mask's red byte (R8 reads as r,0,0,1), keeping Phira row order intact.
    // Each layer has its own 256-aligned rows and disjoint range within the CB.
    auto dst = static_cast<uint8_t *>(upload->buffer.contents);
    for (size_t i = 0; i < frames.size(); ++i) {
        const auto &l = s->layers[i];
        const auto &m = *frames[i].mask;
        for (int y = 0; y < m.height; ++y) {
            auto in = m.rgba.data() + size_t(y) * m.width * 4;
            auto row = dst + l.offset + size_t(y) * l.pitch;
            for (int x = 0; x < m.width; ++x) row[x] = in[4*x];
        }
    }
    auto blit = [cb blitCommandEncoder];
    if (!blit) throw Error("RPEN mask blit encoder unavailable");
    for (const auto &l : s->layers) {
        [blit copyFromBuffer:upload->buffer sourceOffset:l.offset sourceBytesPerRow:l.pitch
             sourceBytesPerImage:l.pitch * l.mask.height sourceSize:MTLSizeMake(l.mask.width, l.mask.height, 1)
                       toTexture:l.mask destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
    }
    [blit endEncoding];

    const auto origin = MTLOriginMake(rect.x, rect.y, 0), zero = MTLOriginMake(0, 0, 0);
    const auto extent = MTLSizeMake(rect.width, rect.height, 1);
    copyRect(cb, drawable, origin, s->snapshot, zero, extent);
    flip(cb, s->ingress, s->raw, s->chart);
    id<MTLTexture> current = s->chart;
    for (size_t i = 0; i < frames.size(); ++i) {
        const auto &layer = s->layers[i];
        current = encodeOrdered(layer.slot, cb, current, layer.mask, *frames[i].frame);
    }
    flip(cb, s->egress, current, s->raw);
    // Sole drawable write. Same format, identical extent and original origin:
    // no second alpha blend and no load/clear or color transform of letterbox.
    copyRect(cb, s->snapshot, zero, drawable, origin, extent);
    return true;
}
} // namespace pmnoise::gpu

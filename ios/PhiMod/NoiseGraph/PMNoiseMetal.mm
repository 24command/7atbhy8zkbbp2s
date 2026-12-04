#include "PMNoiseMetal.hpp"
#include <atomic>
#include <mutex>
#include <stdexcept>
#include <tuple>
namespace pmnoise::gpu {
namespace {
using Error = std::runtime_error;
MTLPixelFormat format(Format f) {
    return f == Format::RG8  ? MTLPixelFormatRG8Unorm
           : f == Format::R8 ? MTLPixelFormatR8Unorm
                             : MTLPixelFormatRGBA8Unorm;
}
MTLColorWriteMask channels(char c) {
    switch (c) {
    case 'r':
        return MTLColorWriteMaskRed;
    case 'g':
        return MTLColorWriteMaskGreen;
    case 'b':
        return MTLColorWriteMaskBlue;
    case 'a':
        return MTLColorWriteMaskAlpha;
    default:
        return MTLColorWriteMaskAll;
    }
}
Size shape(id<MTLTexture> t) { return {unsigned(t.width), unsigned(t.height)}; }
id<MTLTexture> texture(id<MTLDevice> device, Size d, Format f, bool asset = false) {
    auto desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format(f)
                                                                   width:d.first
                                                                  height:d.second
                                                               mipmapped:NO];
    desc.usage =
        asset ? MTLTextureUsageShaderRead : (MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget);
    if (!asset)
        desc.storageMode = MTLStorageModePrivate;
    auto t = [device newTextureWithDescriptor:desc];
    if (!t)
        throw Error("could not allocate skin texture");
    return t;
}
struct Material {
    std::vector<uint8_t> baseline;
    id<MTLRenderPipelineState> pso;
    std::vector<id<MTLSamplerState>> samplers;
    std::vector<id<MTLTexture>> resources;
};
}
struct MetalSlot {
    Graph graph;
    Size viewport;
    id<MTLDevice> device;
    id<MTLTexture> screen[2];
    std::map<std::string, id<MTLTexture>> targets;
    std::vector<Material> materials;
    std::atomic<bool> busy{false};
};
Slot prepareMetal(id<MTLDevice> device, Graph graph, Size vp, const ReadBytes &readImage) {
    if (!device)
        throw Error("missing Metal device");
    validateSize(graph, vp);
    auto s = std::make_shared<MetalSlot>();
    s->device = device;
    s->viewport = vp;
    s->graph = std::move(graph);
    for (auto &t : s->screen)
        t = texture(device, vp, Format::RGBA8);
    for (auto &kv : s->graph.targets)
        s->targets[kv.first] = texture(device, kv.second.scale.dims(vp), kv.second.format);
    std::map<const Fragment *, id<MTLLibrary>> libraries;
    std::map<std::tuple<const Fragment *, MTLPixelFormat, char>, id<MTLRenderPipelineState>> psos;
    std::map<std::pair<Wrap, bool>, id<MTLSamplerState>> samplers;
    std::map<std::tuple<std::string, bool, bool>, id<MTLTexture>> assets;
    uint64_t assetBytes = 0;
    for (auto &d : s->graph.draws) {
        auto &lib = libraries[d.shader.get()];
        NSError *error = nil;
        if (!lib) {
            auto src = [NSString stringWithUTF8String:d.shader->program.msl.c_str()];
            lib = [device newLibraryWithSource:src options:nil error:&error];
            if (!lib)
                throw Error(error.localizedDescription.UTF8String ?: "Metal library compilation failed");
        }
        auto fmt = d.target == "$screen" ? MTLPixelFormatRGBA8Unorm : s->targets.at(d.target).pixelFormat;
        auto &pipeline = psos[{d.shader.get(), fmt, d.component}];
        if (!pipeline) {
            auto desc = [MTLRenderPipelineDescriptor new];
            desc.vertexFunction = [lib newFunctionWithName:@"pmSkinVertex"];
            desc.fragmentFunction = [lib newFunctionWithName:@"pmSkinFragment"];
            auto color = desc.colorAttachments[0];
            color.pixelFormat = fmt;
            color.blendingEnabled = NO;
            color.writeMask = channels(d.component);
            pipeline = [device newRenderPipelineStateWithDescriptor:desc error:&error];
            if (!pipeline)
                throw Error(error.localizedDescription.UTF8String ?: "Metal pipeline creation failed");
        }
        Material m{};
        m.pso = pipeline;
        for (auto &b : d.bindings) {
            auto k = std::make_pair(b.sampling.wrap, b.sampling.linear);
            auto &sampler = samplers[k];
            if (!sampler) {
                auto sd = [MTLSamplerDescriptor new];
                sd.minFilter = sd.magFilter =
                    k.second ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest;
                sd.sAddressMode = sd.tAddressMode =
                    k.first == Wrap::Mirror   ? MTLSamplerAddressModeMirrorRepeat
                    : k.first == Wrap::Repeat ? MTLSamplerAddressModeRepeat
                                              : MTLSamplerAddressModeClampToEdge;
                sampler = [device newSamplerStateWithDescriptor:sd];
                if (!sampler)
                    throw Error("Metal sampler allocation failed");
            }
            m.samplers.push_back(sampler);
            id<MTLTexture> t = nil;
            if (b.kind == Binding::Named)
                t = s->targets.at(b.name);
            if (b.kind == Binding::Asset) {
                auto &a = assets[{b.image.path, b.image.srgb, b.image.premultiply}];
                if (!a) {
                    auto img = decodeImage(readImage(b.image.path), b.image);
                    assetBytes += img.rgba.size();
                    if (assetBytes > 64u << 20)
                        throw Error("skin images exceed budget");
                    a = texture(device, img.size, Format::RGBA8, true);
                    [a replaceRegion:MTLRegionMake2D(0, 0, img.size.first, img.size.second)
                         mipmapLevel:0
                           withBytes:img.rgba.data()
                         bytesPerRow:4 * img.size.first];
                }
                t = a;
            }
            m.resources.push_back(t);
        }
        // Bind static values once. Each frame only replaces time and touch records.
        std::vector<Size> dims;
        auto maskSize = s->graph.mask.dims(vp);
        for (size_t i = 0; i < d.bindings.size(); ++i) {
            auto k = d.bindings[i].kind;
            dims.push_back(k == Binding::Screen ? vp : k == Binding::Mask ? maskSize : shape(m.resources[i]));
        }
        m.baseline = uniforms(s->graph, d, Frame{}, vp,
                              d.target == "$screen" ? vp : shape(s->targets.at(d.target)), maskSize, dims);
        s->materials.push_back(std::move(m));
    }
    return s;
}
static id<MTLTexture> encodeGraph(bool exclusive, const Slot &s, id<MTLCommandBuffer> cb,
                                  id<MTLTexture> chart, id<MTLTexture> mask, const Frame &frame) {
    if (!s || !cb || cb.device != s->device || cb.status > MTLCommandBufferStatusEnqueued)
        throw Error("invalid frame command buffer");
    for (id<MTLTexture> t : {chart, mask})
        if (!t || t.device != s->device || t.framebufferOnly || t.textureType != MTLTextureType2D ||
            t.sampleCount != 1 || (t.usage && !(t.usage & MTLTextureUsageShaderRead)) ||
            t.storageMode == MTLStorageModeMemoryless)
            throw Error("input must be a readable resolved offscreen texture");
    if (chart.pixelFormat != MTLPixelFormatRGBA8Unorm && chart.pixelFormat != MTLPixelFormatBGRA8Unorm)
        throw Error("expected unorm chart color");
    if (mask.pixelFormat != MTLPixelFormatR8Unorm && mask.pixelFormat != MTLPixelFormatRGBA8Unorm)
        throw Error("expected packed mask in unorm red");
    if (shape(chart) != s->viewport || shape(mask) != s->graph.mask.dims(s->viewport) || chart == mask)
        throw Error("input viewport/mask mismatch");
    for (auto t : s->screen)
        if (chart == t || mask == t)
            throw Error("slot input aliases scratch");
    // Preflight all CPU-side data before emitting any GPU work. The slot is
    // immutable except for the GPU contents of its private targets.
    struct Work {
        id<MTLTexture> out;
        std::vector<id<MTLTexture>> inputs;
        std::vector<uint8_t> bytes;
    };
    std::vector<Work> work;
    id<MTLTexture> current = chart;
    unsigned next = 0;
    for (size_t i = 0; i < s->graph.draws.size(); ++i) {
        auto &d = s->graph.draws[i];
        Work w{};
        w.inputs = s->materials[i].resources;
        for (size_t j = 0; j < w.inputs.size(); ++j) {
            auto kind = d.bindings[j].kind;
            if (kind == Binding::Screen)
                w.inputs[j] = current;
            else if (kind == Binding::Mask)
                w.inputs[j] = mask;
        }
        if (d.target == "$screen") {
            w.out = s->screen[next];
            next ^= 1;
            current = w.out;
        } else
            w.out = s->targets.at(d.target);
        w.bytes = s->materials[i].baseline;
        applyFrame(w.bytes, d, frame);
        work.push_back(std::move(w));
    }
    struct Lease {
        Slot slot;
        id<MTLTexture> chart, mask;
        bool claimed = false;
        void release() {
            if (claimed) {
                claimed = false;
                slot->busy.store(false);
            }
            chart = mask = nil;
            slot.reset();
        }
        ~Lease() { release(); }
    };
    // A dropped, never-committed buffer must also release its claim. Unretained
    // command buffers still need to keep both external inputs and this slot.
    auto pin = std::make_shared<Lease>();
    pin->slot = s;
    pin->chart = chart;
    pin->mask = mask;
    if (exclusive) {
        if (s->busy.exchange(true)) throw Error("skin frame slot still in flight");
        pin->claimed = true;
    }
    [cb addCompletedHandler:^(id<MTLCommandBuffer>) { pin->release(); }];
    for (size_t i = 0; i < work.size(); ++i) {
        auto &w = work[i];
        auto &d = s->graph.draws[i];
        auto &m = s->materials[i];
        auto rp = [MTLRenderPassDescriptor renderPassDescriptor];
        auto a = rp.colorAttachments[0];
        a.texture = w.out;
        a.loadAction = d.load ? MTLLoadActionLoad : d.component ? MTLLoadActionClear : MTLLoadActionDontCare;
        a.clearColor = MTLClearColorMake(0, 0, 0, 0);
        a.storeAction = MTLStoreActionStore;
        auto enc = [cb renderCommandEncoderWithDescriptor:rp];
        if (!enc)
            throw Error("skin render encoder unavailable");
        [enc setRenderPipelineState:m.pso];
        if (!w.bytes.empty())
            [enc setFragmentBytes:w.bytes.data() length:w.bytes.size() atIndex:0];
        for (size_t j = 0; j < w.inputs.size(); ++j) {
            [enc setFragmentTexture:w.inputs[j] atIndex:j];
            [enc setFragmentSamplerState:m.samplers[j] atIndex:j];
        }
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [enc endEncoding];
    }
    return current;
}

id<MTLTexture> encode(const Slot &s, id<MTLCommandBuffer> cb, id<MTLTexture> chart, id<MTLTexture> mask,
                      const Frame &frame) {
    return encodeGraph(true, s, cb, chart, mask, frame);
}

// The inner Slot is never exposed as an offline slot. No CPU writes to any
// shared target or per-frame uniform buffer: uniforms are inline encoder bytes.
struct OrderedMetalSlot {
    Slot graph;
    std::mutex encoding;
    id<MTLCommandQueue> queue;
};
OrderedSlot prepareOrderedMetal(id<MTLDevice> device, Graph graph, Size vp, const ReadBytes &read) {
    auto s = std::make_shared<OrderedMetalSlot>();
    s->graph = prepareMetal(device, std::move(graph), vp, read);
    return s;
}
id<MTLTexture> encodeOrdered(const OrderedSlot &s, id<MTLCommandBuffer> cb, id<MTLTexture> chart,
                             id<MTLTexture> mask, const Frame &frame) {
    if (!s || !cb.commandQueue || cb.device != s->graph->device || cb.status > MTLCommandBufferStatusEnqueued)
        throw Error("invalid ordered graph command buffer");
    std::unique_lock<std::mutex> lock(s->encoding, std::try_to_lock);
    if (!lock) throw Error("concurrent CPU encoding on one ordered graph");
    if (s->queue && s->queue != cb.commandQueue) throw Error("ordered graph command queue changed");
    s->queue = cb.commandQueue;
    return encodeGraph(false, s->graph, cb, chart, mask, frame);
}
} // namespace pmnoise::gpu

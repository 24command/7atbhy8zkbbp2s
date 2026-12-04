#pragma once
#include "PMNoisePresenter.hpp"
#include "../../PhiMod/Core/PMNoiseMask.hpp"

// Three unretained CBs, all encoded before ANY commit. Modify the same CPU mask
// and frame each time, and drop all drawable/session ownership before execution.
inline void runPipelinedPresenterTest(id<MTLDevice> device) {
    namespace gpu = pmnoise::gpu;
    constexpr unsigned w = 9, h = 4, pitch = 256;
    constexpr auto format = MTLPixelFormatRGBA8Unorm;
    gpu::Spec spec;
    spec.passes.push_back({"main.glsl", "$screen"});
    auto graph = gpu::compileGraph(spec, [](const std::string &) -> std::string {
        return R"(
varying vec2 uv;
uniform sampler2D screenTexture;
uniform sampler2D blockMask;
uniform float time;
void main() {
    gl_FragColor = vec4(texture2D(blockMask, uv).r, texture2D(screenTexture, uv).g, time/255.0, 1.0);
}
)";
    });
    auto session = gpu::preparePresenter(device, {w,h}, format, {{std::move(graph), {}}});
    auto queue = [device newCommandQueue];
    auto desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:w height:h mipmapped:NO];
    desc.usage = MTLTextureUsageRenderTarget;
    desc.storageMode = MTLStorageModePrivate;
    auto result = [device newBufferWithLength:3*h*pitch options:MTLResourceStorageModeShared];
    if (!queue || !result) throw std::runtime_error("pipeline fixture allocation failed");
    std::array<id<MTLCommandBuffer>,3> buffers{};
    pmnoise::Mask mask{int(w),int(h),std::vector<uint8_t>(4*w*h)};
    gpu::Frame frame;
    auto value = [](unsigned i, unsigned x, unsigned v) { return uint8_t(1 + 16*i + x + 2*v); };
    for (unsigned i = 0; i < 3; ++i) { @autoreleasepool {
        auto cb = buffers[i] = [queue commandBufferWithUnretainedReferences];
        auto drawable = [device newTextureWithDescriptor:desc];
        if (!cb || !drawable) throw std::runtime_error("pipeline fixture frame unavailable");
        auto rp = [MTLRenderPassDescriptor renderPassDescriptor];
        auto a = rp.colorAttachments[0];
        a.texture = drawable;
        a.loadAction = MTLLoadActionClear;
        a.storeAction = MTLStoreActionStore;
        a.clearColor = MTLClearColorMake(0, (20+i)/255., 0, 1);
        auto clear = [cb renderCommandEncoderWithDescriptor:rp];
        if (!clear) throw std::runtime_error("pipeline fixture clear unavailable");
        [clear endEncoding];
        for (unsigned v = 0; v < h; ++v) for (unsigned x = 0; x < w; ++x)
            mask.rgba[4*(v*w+x)] = value(i,x,v);
        frame.time = 60+i;
        auto draw = [&](id<MTLCommandBuffer> b) {
            return gpu::encodePresenter(session,b,drawable,{0,0,w,h},{{&frame,&mask}});
        };
        if (!draw(cb)) throw std::runtime_error("pipelined presenter skipped a frame before the ring was full");
        if (i == 0) {
            auto foreign = [[device newCommandQueue] commandBuffer];
            if (!foreign) throw std::runtime_error("could not create foreign queue buffer");
            bool rejected = false;
            try { draw(foreign); } catch (const std::runtime_error &) { rejected = true; }
            if (!rejected) throw std::runtime_error("presenter failed to reject foreign queue");
        }
        if (i == 2 && draw([queue commandBuffer])) throw std::runtime_error("presenter reused a live upload");
        auto blit = [cb blitCommandEncoder];
        if (!blit) throw std::runtime_error("pipeline fixture readback unavailable");
        [blit copyFromTexture:drawable sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                   sourceSize:MTLSizeMake(w,h,1) toBuffer:result destinationOffset:i*h*pitch
       destinationBytesPerRow:pitch destinationBytesPerImage:h*pitch];
        [blit endEncoding];
    } }
    session.reset();
    mask.rgba.clear();
    for (id<MTLCommandBuffer> cb : buffers) [cb commit];
    for (id<MTLCommandBuffer> cb : buffers) {
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted)
            throw std::runtime_error(cb.error.localizedDescription.UTF8String ?: "pipeline GPU error");
    }
    auto base = static_cast<const uint8_t *>(result.contents);
    for (unsigned i = 0; i < 3; ++i) for (unsigned y = 0; y < h; ++y) for (unsigned x = 0; x < w; ++x) {
        auto p = base + (i*h+y)*pitch + 4*x;
        if (p[0] != value(i,x,h-1-y) || p[1] != 20+i || p[2] != 60+i || p[3] != 255)
            throw std::runtime_error("overlapping submissions mixed up their masks, charts or uniforms");
    }
}

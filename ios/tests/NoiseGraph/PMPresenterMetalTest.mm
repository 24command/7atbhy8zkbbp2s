#import "PMNoiseFrameFeed.hpp"
#import "PMNoisePresenter.hpp"
#include "PMPresenterSmoke.hpp"
#include "PMPresenterPipelineTest.hpp"
#include <chrono>
#include <cstdlib>
#include <cstring>

using namespace smoke;
namespace gpu = pmnoise::gpu;
using pmnoise::FrameFeed;

template <class Predicate> static void pumpUntil(Predicate ready, const char *why) {
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(20);
    while (!ready()) {
        if (std::chrono::steady_clock::now() >= deadline)
            throw std::runtime_error(why);
        @autoreleasepool {
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.005]];
        }
    }
}

using Snapshots = std::array<std::shared_ptr<const pmnoise::FeedSnapshot>, frames>;

static void runGPU(id<MTLDevice> device, MTLPixelFormat format, const FrameFeed &feed,
                   const Snapshots &snapshots) {
    bool bgra = format == MTLPixelFormatBGRA8Unorm || format == MTLPixelFormatBGRA8Unorm_sRGB;
    auto pack = [bgra](Pixel c) {
        if (bgra)
            std::swap(c[0], c[2]);
        return c;
    };
    constexpr unsigned pitch = 256, plane = H * pitch;
    auto presenter = gpu::preparePresenter(device, {w, h}, format, feed.skins());
    auto desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
                                                                   width:W
                                                                  height:H
                                                               mipmapped:NO];
    desc.storageMode = MTLStorageModePrivate;
    desc.usage = MTLTextureUsageRenderTarget; // no PixelFormatView requirement on Unity's drawable
    auto drawable = [device newTextureWithDescriptor:desc];
    auto queue = [device newCommandQueue];
    std::array<id<MTLCommandBuffer>, frames> buffers{};
    constexpr unsigned stride = plane + pitch; // separate HUD upload / predecessor sample per frame
    auto upload = [device newBufferWithLength:frames * stride options:MTLResourceStorageModeShared];
    auto readback = [device newBufferWithLength:frames * stride options:MTLResourceStorageModeShared];
    if (!drawable || !queue || !upload || !readback)
        throw std::runtime_error("Metal allocation failed");
    for (unsigned n = 0; n < frames; ++n) {
        auto cb = buffers[n] = [queue commandBuffer];
        if (!cb)
            throw std::runtime_error("no command buffer");
        [cb enqueue];
        const unsigned offset = n * stride;
        auto bytes = static_cast<uint8_t *>(upload.contents) + offset;
        for (unsigned y = 0; y < H; ++y)
            for (unsigned x = 0; x < W; ++x) {
                auto c = pack(scene(n, x, y));
                std::memcpy(bytes + y * pitch + 4 * x, c.data(), 4);
            }
        auto marker = pack(hud(n));
        std::memcpy(bytes + plane, marker.data(), 4);
        // Two ordered writes to ONE drawable: the second models Unity's final HUD draw.
        // No host wait or snapshot between scene, HUD, presenter, and consuming blit.
        auto blit = [cb blitCommandEncoder];
        if (!blit)
            throw std::runtime_error("no upload encoder");
        if (n) {
            // Read the predecessor's composited HUD before overwriting this drawable.
            [blit copyFromTexture:drawable
                             sourceSlice:0
                             sourceLevel:0
                            sourceOrigin:MTLOriginMake(hudX, hudY, 0)
                              sourceSize:MTLSizeMake(1, 1, 1)
                                toBuffer:readback
                       destinationOffset:offset + plane
                  destinationBytesPerRow:pitch
                destinationBytesPerImage:pitch];
        }
        [blit copyFromBuffer:upload
                   sourceOffset:offset
              sourceBytesPerRow:pitch
            sourceBytesPerImage:plane
                     sourceSize:MTLSizeMake(W, H, 1)
                      toTexture:drawable
               destinationSlice:0
               destinationLevel:0
              destinationOrigin:MTLOriginMake(0, 0, 0)];
        [blit copyFromBuffer:upload
                   sourceOffset:offset + plane
              sourceBytesPerRow:pitch
            sourceBytesPerImage:pitch
                     sourceSize:MTLSizeMake(1, 1, 1)
                      toTexture:drawable
               destinationSlice:0
               destinationLevel:0
              destinationOrigin:MTLOriginMake(hudX, hudY, 0)];
        [blit endEncoding];
        if (!gpu::encodePresenter(presenter, cb, drawable, {X, Y, w, h}, snapshots[n]->presenterFrames))
            throw std::runtime_error("presenter skipped queued frame " + std::to_string(n));
        blit = [cb blitCommandEncoder];
        if (!blit)
            throw std::runtime_error("no readback encoder");
        [blit copyFromTexture:drawable
                         sourceSlice:0
                         sourceLevel:0
                        sourceOrigin:MTLOriginMake(0, 0, 0)
                          sourceSize:MTLSizeMake(W, H, 1)
                            toBuffer:readback
                   destinationOffset:offset
              destinationBytesPerRow:pitch
            destinationBytesPerImage:plane];
        [blit endEncoding];
    }
    // Deliberately no commits until the last encode: completion cannot hide a
    // single-flight skip or race a CPU replaceRegion of the previous frame's mask.
    for (auto cb : buffers)
        [cb commit];
    for (unsigned n = 0; n < frames; ++n) {
        auto cb = buffers[n];
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted)
            throw std::runtime_error(cb.error.localizedDescription.UTF8String ?: "GPU failure");
        auto bytes = static_cast<uint8_t *>(readback.contents) + n * stride;
        if (n) {
            Pixel prior;
            std::memcpy(prior.data(), bytes + plane, 4);
            check(n - 1, hudX, hudY, pack(prior));
        }
        for (unsigned y = 0; y < H; ++y)
            for (unsigned x = 0; x < W; ++x) {
                Pixel p;
                std::memcpy(p.data(), bytes + y * pitch + 4 * x, 4);
                check(n, x, y, pack(p));
            }
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        try {
            if (argc != 2)
                throw std::runtime_error("expected absolute fixture folder");
            struct Result {
                FrameFeed::Ptr feed;
                std::string error;
                bool done = false;
            };
            auto result = std::make_shared<Result>();
            FrameFeed::preload([NSString stringWithUTF8String:argv[1]], nil,
                               [result](FrameFeed::Ptr feed, NSError *error) {
                                   result->feed = std::move(feed);
                                   if (error)
                                       result->error = error.localizedDescription.UTF8String;
                                   result->done = true;
                               });
            pumpUntil([&] { return result->done; }, "timed out preloading chart");
            if (!result->feed || !result->error.empty())
                throw std::runtime_error("preload failed: " + result->error);
            auto &feed = *result->feed;
            if (feed.skins().size() != 2)
                throw std::runtime_error("expected both installed tones");
            Snapshots snapshots;
            for (unsigned n = 0; n < frames; ++n) {
                const double t = clock(n);
                feed.tick(t, w, h, {{17, touchU(n), .25}, {8, .75, .75}}); // blocked, then unblocked
                auto &snapshot = snapshots[n];
                pumpUntil(
                    [&] {
                        snapshot = feed.latest();
                        return snapshot && snapshot->chartSeconds == t;
                    },
                    "timed out waiting for masks");
                if (snapshot->layers.size() != 2 || snapshot->viewport != gpu::Size{w, h})
                    throw std::runtime_error("incorrect published frame");
                for (size_t i = 0; i < 2; ++i) {
                    const auto &layer = snapshot->layers[i];
                    if (layer.skinIndex != i || layer.frame.time != t + .125 ||
                        layer.frame.touches.size() != 1 ||
                        layer.frame.touches[0] != std::array<double, 4>{touchU(n), .25, n * .5, 1})
                        throw std::runtime_error("layer/clock/touch mismatch");
                }
            }
            auto device = MTLCreateSystemDefaultDevice();
            if (!device) {
                std::fprintf(stderr,
                             "Fixture/feed passed; presenter GPU readback NOT run: no Metal device\n");
                auto required = std::getenv("PMNOISE_REQUIRE_METAL");
                return required && !std::strcmp(required, "1") ? 1 : 77;
            }
            for (auto format :
                 {MTLPixelFormatRGBA8Unorm, MTLPixelFormatBGRA8Unorm, MTLPixelFormatBGRA8Unorm_sRGB}) {
                @autoreleasepool {
                    runGPU(device, format, feed, snapshots);
                }
            }
            runPipelinedPresenterTest(device);
            feed.teardown();
            std::puts("PASS installed final-drawable presenter: three queued frames, ordered HUD readbacks, "
                      "code values and all border pixels");
            return 0;
        } catch (const std::exception &e) {
            std::fprintf(stderr, "%s\n", e.what());
            return 1;
        }
    }
}

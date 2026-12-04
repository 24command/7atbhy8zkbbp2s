#import "PMNoiseInstalled.hpp"
#include <array>
#include <cassert>
#include <cstdlib>
#include <iostream>
#include <fstream>
#include <set>
#include <stdexcept>
using namespace pmnoise::gpu;
int main(int argc, char **argv) {
    @autoreleasepool {
        try {
            if (argc != 2 && argc != 3)
                throw std::runtime_error("expected mini chart directory [MSL output directory]");
            NSString *folder = [NSString stringWithUTF8String:argv[1]];
            auto skin = loadInstalled(
                folder,
                @{@"skin" : @"shader/Check",
                  @"parameters" : @{@"factor" : @0.25}});
            for (NSString *builtIn in @[ @"shader/NoiseField", @"shader/Ocean" ]) {
                bool rejected = false;
                try {
                    loadInstalled(folder, @{@"skin" : builtIn});
                } catch (const std::runtime_error &e) {
                    rejected = std::string(e.what()).find("config.json") != std::string::npos;
                }
                assert(rejected);
            }
            if (argc == 3) {
                std::set<const Fragment *> seen;
                for (auto &d : skin.graph.draws)
                    if (seen.insert(d.shader.get()).second) {
                        std::ofstream out(std::string(argv[2]) + "/mini-" + std::to_string(seen.size()) +
                                          ".metal");
                        out << d.shader->program.msl;
                        out.close();
                        if (!out)
                            throw std::runtime_error("could not export MSL");
                    }
                return 0;
            }
            auto device = MTLCreateSystemDefaultDevice();
            if (!device) {
                std::cerr << "Metal pixel check not executed: no Metal device\n";
                return std::getenv("PMNOISE_REQUIRE_METAL") &&
                               std::string(std::getenv("PMNOISE_REQUIRE_METAL")) == "1"
                           ? 1
                           : 77;
            }
            auto queue = [device newCommandQueue];
            auto slot = prepareMetal(device, std::move(skin.graph), {8, 4}, skin.readImage);
            auto input = [&](unsigned w, unsigned h, MTLPixelFormat fmt, const uint8_t *data,
                             unsigned pitch) {
                auto d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt
                                                                            width:w
                                                                           height:h
                                                                        mipmapped:NO];
                d.usage = MTLTextureUsageShaderRead;
                auto t = [device newTextureWithDescriptor:d];
                [t replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:data bytesPerRow:pitch];
                return t;
            };
            std::array<uint8_t, 8 * 4 * 4> rgba{};
            for (unsigned i = 0; i < 32; ++i) {
                rgba[4 * i + 2] = 20 + 3 * i;
                rgba[4 * i + 3] = 255;
            }
            const std::array<uint8_t, 8> packed = {1, 2, 4, 8, 16, 32, 63, 0};
            auto chart = input(8, 4, MTLPixelFormatRGBA8Unorm, rgba.data(), 32);
            auto mask = input(4, 2, MTLPixelFormatR8Unorm, packed.data(), 4);
            for (int frame = 0; frame < 2; ++frame) {
                auto buffer = [queue commandBufferWithUnretainedReferences];
                Frame f{};
                if (!frame)
                    f.touches = {{.1, .2, .3, 1}, {.5, .6, .7, 0}};
                auto out = encode(slot, buffer, chart, mask, f);
                assert(out != chart && out != mask);
                bool busy = false;
                try {
                    encode(slot, buffer, chart, mask, f);
                } catch (const std::runtime_error &) {
                    busy = true;
                }
                assert(busy);
                constexpr unsigned pitch = 256;
                auto readback = [device newBufferWithLength:2 * 4 * pitch
                                                    options:MTLResourceStorageModeShared];
                auto blit = [buffer blitCommandEncoder];
                unsigned index = 0;
                for (id<MTLTexture> t : {out, chart}) {
                    [blit copyFromTexture:t
                                     sourceSlice:0
                                     sourceLevel:0
                                    sourceOrigin:MTLOriginMake(0, 0, 0)
                                      sourceSize:MTLSizeMake(8, 4, 1)
                                        toBuffer:readback
                               destinationOffset:index++ * 4 * pitch
                          destinationBytesPerRow:pitch
                        destinationBytesPerImage:4 * pitch];
                }
                [blit endEncoding];
                [buffer commit];
                [buffer waitUntilCompleted];
                if (buffer.status != MTLCommandBufferStatusCompleted)
                    throw std::runtime_error(buffer.error.localizedDescription.UTF8String ?: "GPU failure");
                auto bytes = static_cast<uint8_t *>(readback.contents);
                for (unsigned y = 0; y < 4; ++y)
                    for (unsigned x = 0; x < 8; ++x) {
                        unsigned i = y * 8 + x;
                        auto p = bytes + pitch * y + 4 * x;
                        assert(p[0] == rgba[4 * i + 2] + 1 && p[1] == packed[(y / 2) * 4 + x / 2] &&
                               p[2] == (frame ? 0 : 64) && p[3] == 255);
                        for (unsigned k = 0; k < 4; ++k)
                            assert(p[4 * pitch + k] == rgba[4 * i + k]);
                    }
            }
            std::cout << "PASS two offscreen Metal frames, RG channel load, screen snapshots, touch stride, "
                         "original chart unchanged\n";
            return 0;
        } catch (const std::exception &e) {
            std::cerr << e.what() << '\n';
            return 1;
        }
    }
}

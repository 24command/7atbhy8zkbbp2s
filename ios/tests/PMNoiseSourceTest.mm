// On macOS: xcrun clang++ -std=c++17 -fobjc-arc -framework Foundation \
//     PMNoiseSourceTest.mm ../PhiMod/Sources/PMNoiseSource.mm -o /tmp/noise-source-test
#import "../PhiMod/Sources/PMNoiseSource.h"
#include <iostream>
namespace {
void expectNoise(bool ok, const char *what) {
    if (!ok)
        throw std::runtime_error(what);
}
void put(NSString *path, NSString *text) {
    auto fm = NSFileManager.defaultManager;
    expectNoise([fm createDirectoryAtPath:path.stringByDeletingLastPathComponent
                    withIntermediateDirectories:YES
                                     attributes:nil
                                          error:nil],
                "create fixture folder");
    expectNoise([text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil], "write fixture");
}
}
int main() {
    @autoreleasepool {
        auto *root = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        auto *assets = [root stringByAppendingPathComponent:@"package"];
        auto *source = [root stringByAppendingPathComponent:@"source.rpe.json"];
        auto *config = [assets stringByAppendingPathComponent:@"shader/NoiseField/config.json"];
        int status = 0;
        try {
            put(source, @"{\"noiseAreaLayers\":[{\"id\":\"default\",\"skin\":\"shader/"
                        @"NoiseField\"}],\"BPMList\":[{\"bpm\":120,\"startTime\":[0,0,1]}],\"blockAreaList\":[{"
                        @"\"bottomLeft\":{\"x\":-675,\"y\":-450},\"topRight\":{\"x\":675,\"y\":450},"
                        @"\"appearTime\":[0,0,1],\"disappearTime\":[2,0,1],\"isInvert\":true}]}");
            put([root stringByAppendingPathComponent:@"chart.json"], @"intentionally not JSON");
            NSString *cfg = @"{\"version\":1,\"blockMask\":{\"scaleX\":0.125,\"scaleY\":0.25}}";
            put(config, cfg);
            auto *bytes = [NSData dataWithContentsOfFile:source];
            NSError *error = nil;
            auto c = PMNoiseLoad(root, assets, nil, &error);
            expectNoise(c && c->layers.size() == 1 && !error, "load saved source and explicit package root");
            pmnoise::Frame f;
            pmnoise::frame(*c, 0, 0, 128, 64, f);
            expectNoise(f.mask.width == 16 && f.mask.height == 16 && f.mask.rgba[0] == 8,
                        "Foundation -> CPU mask");
            expectNoise(!PMNoiseLoad(root, nil, nil, &error) && error,
                        "missing built-in config is not a made-up scale");
            auto *bundled = [root stringByAppendingPathComponent:@"noise-skins"];
            put([bundled stringByAppendingPathComponent:@"NoiseField/config.json"], cfg);
            expectNoise(bool(PMNoiseLoad(root, nil, bundled, nullptr)), "bundled config");
            expectNoise([bytes isEqualToData:[NSData dataWithContentsOfFile:source]], "preserve source bytes");
        } catch (const std::exception &ex) {
            std::cerr << ex.what() << '\n';
            status = 1;
        }
        [NSFileManager.defaultManager removeItemAtPath:root error:nil];
        return status;
    }
}

#pragma once
#import <Foundation/Foundation.h>
#include "PMNoiseMetal.hpp"
namespace pmnoise::gpu {
struct InstalledSkin {
    Graph graph;
    ReadBytes readImage;
};
// layer is one noiseAreaLayers[] object. Resolve every file independently. An
// optional built-in provider is tried only for NoiseField/Ocean, only on miss;
// return nil on miss (never silently replace a malformed installed file).
using BundledFile = std::function<NSString *(NSString *skin, NSString *relative)>;
InstalledSkin loadInstalled(NSString *installedSongFolder, NSDictionary *layer,
                            const BundledFile &bundled = {});
} // namespace pmnoise::gpu

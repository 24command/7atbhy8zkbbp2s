#pragma once
// Objective-C++17 API. Load once off the render thread. Does not modify any file,
// install a hook, compile GLSL, enumerate extra.json, or change touch judgment.
#import <Foundation/Foundation.h>
#include "../Core/PMNoiseMask.hpp"
#include <memory>
// songFolder/source.rpe.json is authoritative. resourceRoot is the package/chart
// resource directory containing shader/ (nil = songFolder). Optional bundledRoot
// directly contains NoiseField/ and Ocean/ (reference noise-skins layout).
std::unique_ptr<const pmnoise::Chart> PMNoiseLoad(NSString *songFolder, NSString *resourceRoot,
                                                  NSString *bundledRoot, NSError **error);

// On success iterate chart->layers in declaration order. For each layer with a skin,
// retain a pmnoise::Frame and call pmnoise::frame(*chart, index, chartSeconds, vpW,
// vpH, frame[, &currentProjection]); vpW/vpH are CHART viewport pixels. No history
// or offset adjustment is needed on seek. frame.zones are pre-camera geometry.
// frame.mask.rgba is tightly packed RGBA8 (4*width bytes/row), first row at v=0
// in chart/GL UV. Use nearest sampling and apply any Metal UV flip exactly once.
// A bad viewport, missing required camera, or invalid resource raises a C++
// exception during frame(); do not upload partial output on error. PMNoiseLoad
// instead returns nullptr + NSError. frame buffers live until the next mutation;
// copy them into renderer-owned staging storage before asynchronous use.

// Decode only judgment geometry from the installed song root, independent of skin files.
std::unique_ptr<const pmnoise::Chart> PMNoiseLoadGameplay(NSString *songFolder, NSError **error);

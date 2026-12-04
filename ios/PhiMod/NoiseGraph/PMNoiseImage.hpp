#pragma once
#include "PMNoiseGraph.hpp"
namespace pmnoise::gpu {
struct Pixels {
    Size size;
    std::vector<uint8_t> rgba;
};
// Scope: lossless raw RGB8/RGBA8 non-interlaced PNG, as used by NoiseField.
// Reject unknown critical chunks/transparency keys rather than altering colors.
Pixels decodeImage(const std::vector<uint8_t> &png, const Image &);
} // namespace pmnoise::gpu

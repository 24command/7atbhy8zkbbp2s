#include "PMNoiseImage.hpp"
#include "../Vendor/miniz/miniz.h"
#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <stdexcept>
namespace pmnoise::gpu {
namespace {
void require(bool ok, const char *why) {
    if (!ok)
        throw std::runtime_error(why);
}
uint32_t word(const uint8_t *p) {
    return (uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) | (uint32_t(p[2]) << 8) | p[3];
}
int paeth(int a, int b, int c) {
    int p = a + b - c, da = std::abs(p - a), db = std::abs(p - b), dc = std::abs(p - c);
    return da <= db && da <= dc ? a : db <= dc ? b : c;
}
} // namespace
Pixels decodeImage(const std::vector<uint8_t> &src, const Image &spec) {
    require(src.size() >= 33 && src.size() <= 32u << 20 && !std::memcmp(src.data(), "\x89PNG\r\n\x1a\n", 8),
            "invalid PNG");
    Pixels out;
    unsigned channels = 0;
    bool end = false;
    std::vector<uint8_t> compressed;
    for (size_t i = 8; i < src.size();) {
        require(src.size() - i >= 12, "truncated PNG");
        size_t n = word(src.data() + i);
        require(n <= src.size() - i - 12, "bad chunk length");
        auto tag = src.data() + i + 4, data = tag + 4;
        require(mz_crc32(0, tag, n + 4) == word(data + n), "PNG checksum mismatch");
        auto is = [&](const char *k) { return std::memcmp(tag, k, 4) == 0; };
        if (is("IHDR")) {
            require(i == 8 && n == 13 && data[8] == 8 && (data[9] == 2 || data[9] == 6) && !data[10] &&
                        !data[11] && !data[12],
                    "unsupported PNG header");
            out.size = {word(data), word(data + 4)};
            Scale{}.dims(out.size);
            channels = data[9] == 2 ? 3 : 4;
        } else if (is("IDAT")) {
            require(channels != 0, "missing IHDR");
            compressed.insert(compressed.end(), data, data + n);
        } else if (is("IEND")) {
            require(!n && i + 12 == src.size(), "bad PNG end");
            end = true;
        } else
            require(channels && !is("tRNS") && (is("PLTE") || (tag[0] & 32)), "unsupported PNG chunk");
        i += 12 + n;
    }
    require(end && !compressed.empty() && channels, "incomplete PNG");
    auto [w, h] = out.size;
    size_t row = size_t(w) * channels;
    std::vector<uint8_t> scan((row + 1) * h);
    require(tinfl_decompress_mem_to_mem(scan.data(), scan.size(), compressed.data(), compressed.size(),
                                        TINFL_FLAG_PARSE_ZLIB_HEADER) == scan.size(),
            "bad PNG stream");
    out.rgba.resize(size_t(w) * h * 4);
    for (unsigned y = 0; y < h; ++y) {
        auto start = scan.data() + (row + 1) * y;
        auto bytes = start + 1;
        unsigned filter = *start;
        require(filter <= 4, "unknown PNG row filter");
        for (size_t i = 0; i < row; ++i) {
            int a = i >= channels ? bytes[i - channels] : 0, b = y ? *(bytes + i - (row + 1)) : 0,
                c = y && i >= channels ? *(bytes + i - (row + 1) - channels) : 0;
            bytes[i] += filter == 0   ? 0
                        : filter == 1 ? a
                        : filter == 2 ? b
                        : filter == 3 ? (a + b) / 2
                                      : paeth(a, b, c);
        }
        for (unsigned x = 0; x < w; ++x) {
            auto dst = out.rgba.data() + 4 * (size_t(y) * w + x);
            std::memcpy(dst, bytes + x * channels, channels);
            if (channels == 3)
                dst[3] = 255;
        }
    }
    prepareImage(out.rgba, out.size, spec);
    return out;
}
} // namespace pmnoise::gpu

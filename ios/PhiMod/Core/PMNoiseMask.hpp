#pragma once
#include "PMNoiseGeometry.hpp"
// Raster convention: Phira-Pro prpr/src/core/block_mask.rs::raster_rows and
// block_shader.rs::skin_mask. This is not the native hit-test/XOR mask.
namespace pmnoise {
// Row-major chart-world homography. Supply only for an actual RPEN spatial camera:
// its projected pixel-edge rule differs from the unprojected rectangle rule.
using Projection = std::array<float, 9>;
struct Mask {
    int width = 0, height = 0;
    std::vector<uint8_t> rgba;
}; // y=0 at bottom; nearest, unorm, not sRGB
namespace mask_detail {
struct Vertex {
    float x, y, z;
};
inline int bound(float p, int n) {
    ensureNoise(std::isfinite(p), "non-finite raster coordinate");
    return int(std::clamp(p, 0.f, float(n)));
}
struct Raster {
    Zone zone;
    float s, c;
    int first, last;
    std::array<Vertex, 8> poly{};
    int count = 0;
    Raster(Zone z, float aspect, int w, int h, const Projection *m)
        : zone(z), s(std::sin(z.angle)), c(std::cos(z.angle)) {
        ensureNoise(std::isfinite(z.x) && std::isfinite(z.y) && std::isfinite(z.hx) && std::isfinite(z.hy) &&
                        std::isfinite(z.yScale) && std::isfinite(s) && std::isfinite(c),
                    "non-finite sampled rectangle");
        if (!m) {
            float dy = (std::abs(s) * z.hx + std::abs(c) * z.hy) * z.yScale;
            first = bound(std::ceil(((z.y - dy) * aspect + 1) * h * .5f - .5f), h);
            last = bound(std::floor(((z.y + dy) * aspect + 1) * h * .5f - .5f) + 1, h);
            return;
        }
        for (auto xy : std::array<std::array<int, 2>, 4>{{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}}) {
            float dx = xy[0] * z.hx, dy = xy[1] * z.hy, x = z.x + c * dx - s * dy,
                  y = z.y + (s * dx + c * dy) * z.yScale;
            auto &a = *m;
            poly[count++] = {a[0] * x + a[1] * y + a[2], a[3] * x + a[4] * y + a[5], a[6] * x + a[7] * y + a[8]};
        }
        for (float plane : {.001f, 150.f}) {
            auto prev = poly;
            int n = count;
            count = 0;
            for (int i = 0; i < n; ++i) {
                auto a = prev[i], b = prev[(i + 1) % n];
                float sign = plane == 150 ? -1.f : 1.f, da = (a.z - plane) * sign, db = (b.z - plane) * sign;
                if (da >= 0)
                    poly[count++] = a;
                if ((da >= 0) != (db >= 0)) {
                    float t = da / (da - db);
                    poly[count++] = {a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t};
                }
            }
        }
        first = h;
        last = 0;
        for (int i = 0; i < count; ++i) {
            auto &p = poly[i];
            p.x = (p.x / p.z + 1) * w / 2;
            p.y = (p.y / p.z * aspect + 1) * h / 2;
            int y = bound(std::ceil(p.y), h);
            first = std::min(first, y);
            last = std::max(last, y);
        }
        if (count < 3)
            last = 0;
    }
    std::pair<int, int> span(int y, float aspect, int w, int h) const {
        if (count) {
            float lo = float(w), hi = 0, py = y + .5f;
            for (int i = 0; i < count; ++i) {
                auto a = poly[i], b = poly[(i + 1) % count];
                if ((a.y <= py && b.y > py) || (b.y <= py && a.y > py)) {
                    float x = a.x + (b.x - a.x) * (py - a.y) / (b.y - a.y);
                    lo = std::min(lo, x);
                    hi = std::max(hi, x);
                }
            }
            return {bound(std::ceil(lo - .5f), w), bound(std::ceil(hi - .5f), w)};
        }
        auto &z = zone;
        float dy = (((y + .5f) * 2 / h - 1) / aspect - z.y) / z.yScale, lo = -1, hi = 1;
        auto clip = [&](float a, float b, float half) {
            if (std::abs(a) < 1e-7f) {
                if (std::abs(b) > half)
                    hi = lo - 1;
            } else {
                float a0 = (-half - b) / a + z.x, a1 = (half - b) / a + z.x;
                lo = std::max(lo, std::min(a0, a1));
                hi = std::min(hi, std::max(a0, a1));
            }
        };
        clip(c, s * dy, z.hx);
        clip(-s, c * dy, z.hy);
        return {bound(std::ceil((lo + 1) * w * .5f - .5f), w), bound(std::floor((hi + 1) * w * .5f - .5f) + 1, w)};
    }
};
} // namespace mask_detail
struct MaskScratch {
    std::vector<mask_detail::Raster> raster;
    std::vector<std::array<int, 6>> diff;
};
// R bits: active normal/inverse, disabled normal/inverse, ready normal/inverse.
// Ready ALSO contributes to disabled. Inverse means exactly one, not XOR/parity.
inline void rasterize(const std::vector<Zone> &zones, float aspect, int w, int h, const Projection *projection,
                      MaskScratch &scratch, Mask &out) {
    ensureNoise(w >= 1 && h >= 1 && w <= 4096 && h <= 4096 && aspect > 0 && std::isfinite(aspect),
                "invalid mask viewport");
    scratch.raster.clear();
    for (auto z : zones)
        scratch.raster.emplace_back(z, aspect, w, h, projection);
    out.width = w;
    out.height = h;
    out.rgba.resize(size_t(w) * h * 4);
    scratch.diff.resize(w + 1);
    for (int y = 0; y < h; ++y) {
        std::fill(scratch.diff.begin(), scratch.diff.end(), std::array<int, 6>{});
        for (const auto &r : scratch.raster) {
            if (y < r.first || y >= r.last)
                continue;
            auto ab = r.span(y, aspect, w, h);
            if (ab.first >= ab.second)
                continue;
            auto add = [&](int bit) {
                ++scratch.diff[ab.first][bit];
                --scratch.diff[ab.second][bit];
            };
            int inv = int(r.zone.invert);
            add((r.zone.state == Active ? 0 : 2) + inv);
            if (r.zone.state == Ready)
                add(4 + inv);
        }
        std::array<int, 6> count{};
        auto *p = out.rgba.data() + size_t(y) * w * 4;
        for (int x = 0; x < w; ++x, p += 4) {
            uint8_t bits = 0;
            for (int b = 0; b < 6; ++b) {
                count[b] += scratch.diff[x][b];
                if ((b & 1) ? count[b] == 1 : count[b] > 0)
                    bits |= uint8_t(1 << b);
            }
            p[0] = bits;
            p[1] = p[2] = 0;
            p[3] = 255;
        }
    }
}
struct Frame {
    std::vector<Zone> zones;
    Mask mask;
    MaskScratch scratch;
}; // caller-owned; reuse per layer/thread
inline void frame(const Chart &chart, size_t layer, double chartSeconds, int viewportWidth, int viewportHeight,
                  Frame &out, const Projection *projection = nullptr) {
    ensureNoise(!chart.needsProjection || projection, "RPEN camera requires current chart-world projection");
    auto &l = chart.layers.at(layer);
    int w = maskDimension(viewportWidth, l.maskScaleX), h = maskDimension(viewportHeight, l.maskScaleY);
    float aspect = float(viewportWidth) / viewportHeight;
    sample(l, chartSeconds, aspect, out.zones);
    rasterize(out.zones, aspect, w, h, projection, out.scratch, out.mask);
}
} // namespace pmnoise

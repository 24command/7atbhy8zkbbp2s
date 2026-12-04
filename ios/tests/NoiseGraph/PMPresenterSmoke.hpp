#pragma once
#include <array>
#include <cstdint>
#include <cstdio>
#include <stdexcept>

namespace smoke {
using Pixel = std::array<uint8_t, 4>; // logical RGBA; drawable addressing is top-first
constexpr unsigned W = 15, H = 9, X = 3, Y = 2, w = 8, h = 4;
constexpr unsigned hudX = X + 1, hudY = Y + 2;
constexpr unsigned frames = 3;
inline double clock(unsigned n) { return .25 + .5 * n; }
inline double touchU(unsigned n) { return .25 + n / 16.; }
inline Pixel hud(unsigned n) { return {uint8_t(41 + 3 * n), 107, uint8_t(183 - n), 227}; }
inline bool inside(unsigned x, unsigned y) { return x >= X && x < X + w && y >= Y && y < Y + h; }
inline Pixel scene(unsigned n, unsigned x, unsigned y) {
    if (!inside(x, y))
        return {uint8_t(7 + x + n), uint8_t(11 + y), uint8_t(x + 3 * y), uint8_t(85 + y)};
    return (x - X) % 2 ? Pixel{151, uint8_t(53 + n), 17, 249} : Pixel{uint8_t(29 + n), 71, 197, 193};
}
// Direct per-pixel oracle in drawable coordinates. Never consult the graph, masks,
// or the presenter's address/flip helpers. All four quadrants have different answers.
inline Pixel expected(unsigned n, unsigned x, unsigned y) {
    Pixel c = x == hudX && y == hudY ? hud(n) : scene(n, x, y);
    if (!inside(x, y))
        return c;
    bool lower = n != 1 && y >= Y + h / 2, left = n != 2 && x < X + w / 2;
    // The fixture adds one clock tick and one quantized touch step per frame.
    const unsigned delta = 11 + 2 * n;
    if (lower && left)
        return {c[1], uint8_t(c[2] + delta), c[0], c[3]};
    if (lower)
        return {uint8_t(c[2] + delta), c[1], c[0], c[3]};
    if (left)
        return {c[1], c[0], uint8_t(c[2] + 2 * n), c[3]};
    return c;
}
inline void check(unsigned n, unsigned x, unsigned y, Pixel got) {
    auto want = expected(n, x, y);
    if (got == want)
        return;
    std::fprintf(stderr, "frame %u %s (%u,%u): got %u,%u,%u,%u expected %u,%u,%u,%u\n", n,
                 x == hudX && y == hudY ? "HUD"
                 : inside(x, y)         ? "chart"
                                        : "outside viewport",
                 x, y, got[0], got[1], got[2], got[3], want[0], want[1], want[2], want[3]);
    throw std::runtime_error("final drawable mismatch");
}
} // namespace smoke

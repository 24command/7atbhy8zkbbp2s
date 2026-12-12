#pragma once
#include "PMNoiseGeometry.hpp"

namespace pmnoise {
// rpe_next_block::blocked: exact-one inversion (not parity), per layer,
// both regular AND touch-inset coverage. Ready/disabled never capture a touch.
inline bool blocks(const std::vector<Zone> &zones, Point p, float aspect) {
    bool normal[2]{};
    unsigned inversions[2]{};
    for (const auto &z : zones) {
        if (z.state != Active)
            continue;
        float c = std::cos(z.angle), s = std::sin(z.angle);
        float dx = float(p.x) - z.x, dy = (float(p.y) - z.y) / z.yScale;
        float x = std::abs(c * dx + s * dy), y = std::abs(c * dy - s * dx);
        float inset = .1f / aspect, sign = z.invert ? 1.f : -1.f;
        float ix = std::min(inset / std::hypot(c, s * z.yScale), z.hx * .5f);
        float iy = std::min(inset / std::hypot(s, c * z.yScale), z.hy * .5f);
        for (int i = 0; i < 2; ++i)
            if (x <= z.hx + i * sign * ix && y <= z.hy + i * sign * iy) {
                if (z.invert)
                    ++inversions[i];
                else
                    normal[i] = true;
            }
    }
    // Texture markers use odd parity, separately from RPEN Next layers.
    if (!zones.empty() && zones.front().marker)
        return (normal[0] != bool(inversions[0] & 1)) && (normal[1] != bool(inversions[1] & 1));
    return (normal[0] != (inversions[0] == 1)) && (normal[1] != (inversions[1] == 1));
}
// Invert the XY map used by the native camera's ScreenToWorldPoint(x,y,0).
struct TouchPlane {
    Point origin, right, top;
    std::optional<Point> chartPoint(Point world, double aspect, bool mirror) const {
        double ax = right.x-origin.x, ay = right.y-origin.y;
        double bx = top.x-origin.x, by = top.y-origin.y;
        double det = ax*by-ay*bx;
        if (!std::isfinite(det) || det == 0 || !(aspect > 0)) return {};
        double dx = world.x-origin.x, dy = world.y-origin.y;
        double u = (dx*by-dy*bx)/det, v = (dy*ax-dx*ay)/det;
        if (!(u >= 0 && u <= 1 && v >= 0 && v <= 1)) return {};
        return Point{(2*u-1)*(mirror ? -1 : 1), (2*v-1)/aspect};
    }
};
} // namespace pmnoise

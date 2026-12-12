#pragma once
// Timing/transform reference: Phira-Pro prpr/src/core/rpe_next_block.rs.
// RPEN geometry and skin mask only; chart time is seconds AFTER audio offset handling.
// Coordinates are Phira chart-world units (+Y up), not Unity or drawable pixels.
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <optional>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace pmnoise {
constexpr double pi = 3.14159265358979323846, eps = 1e-9, unit = 2. / 1350.;
inline void ensureNoise(bool ok, const char *why) {
    if (!ok)
        throw std::invalid_argument(why);
}
struct Point {
    double x = 0, y = 0;
};
struct Affine {
    double a = 1, b = 0, c = 0, d = 1, x = 0, y = 0;
    Point apply(Point p) const { return {a * p.x + b * p.y + x, c * p.x + d * p.y + y}; }
    Affine operator*(const Affine &q) const {
        auto t = apply({q.x, q.y});
        return {a * q.a + b * q.c, a * q.b + b * q.d, c * q.a + d * q.c, c * q.b + d * q.d, t.x, t.y};
    }
};
enum Axis { MoveX, MoveY, Rotation, ScaleX, ScaleY };
inline Affine relative(Axis axis, double from, double to, Point anchor) {
    Affine m;
    if (axis == Rotation) {
        double ang = (to - from) * pi / 180.;
        m.a = m.d = std::cos(ang);
        m.b = std::sin(ang);
        m.c = -m.b;
    } else if (axis == ScaleX || axis == ScaleY) {
        double k = from == 0 ? 1 : to / from;
        (axis == ScaleX ? m.a : m.d) = std::isfinite(k) ? k : 1.;
    }
    auto p = m.apply(anchor);
    m.x = anchor.x - p.x;
    m.y = anchor.y - p.y;
    return m;
}
// This is the Next-area easing table, not the judge-line tween table.
inline double curve(int id, double p) {
    static constexpr int family[] = {0, 0, 1, 1, 2, 2, 1, 2, 3, 3, 4, 4,  3,  4,  5,
                                     5, 6, 6, 7, 7, 8, 8, 7, 8, 9, 9, 10, 10, 10, 9};
    static constexpr int dir[] = {0, 0, 1, 0, 1, 0, 2, 2, 1, 0, 1, 0, 2, 2, 1,
                                  0, 1, 0, 1, 0, 1, 0, 2, 2, 1, 0, 1, 0, 2, 2};
    ensureNoise(id >= 1 && id <= 29, "invalid easingType");
    int f = family[id];
    auto inside = [f](double x) {
        switch (f) {
        case 0:
            return x;
        case 1:
            return 1 - std::cos(x * pi / 2);
        case 2:
        case 3:
        case 4:
        case 5:
            return std::pow(x, f);
        case 6:
            return x == 0 ? 0. : std::exp2(10 * (x - 1));
        case 7:
            return 1 - std::sqrt(std::abs(1 - x * x));
        case 8:
            return x * x * (2.70158 * x - 1.70158);
        case 9:
            return x == 0 || x == 1 ? x : -std::exp2(10 * x - 10) * std::sin((10 * x - 10.75) * 2 * pi / 3);
        default: {
            double y = 1 - x, off = 0;
            if (y >= 10. / 11) {
                y -= 21. / 22;
                off = .984375;
            } else if (y >= 8. / 11) {
                y -= 9. / 11;
                off = .9375;
            } else if (y >= 4. / 11) {
                y -= 6. / 11;
                off = .75;
            }
            return 1 - (121. / 16 * y * y + off);
        }
        }
    };
    if (dir[id] == 0)
        return inside(p);
    if (dir[id] == 1)
        return 1 - inside(1 - p);
    if (f == 8) {
        double k = 1.70158 * 1.525, x = p < .5 ? 2 * p : 2 * p - 2;
        return p < .5 ? x * x * ((k + 1) * x - k) / 2 : (x * x * ((k + 1) * x + k) + 2) / 2;
    }
    if (f == 9) {
        if (p == 0 || p == 1)
            return p;
        double w = std::sin((20 * p - 11.125) * 2 * pi / 4.5) / 2;
        return p < .5 ? -std::exp2(20 * p - 10) * w : std::exp2(10 - 20 * p) * w + 1;
    }
    return p < .5 ? inside(2 * p) / 2 : 1 - inside(2 - 2 * p) / 2;
}
struct Event {
    double s, e, a, b, left = 0, right = 1;
    int easing = 1;
    bool bezier = false, step = false;
    std::array<double, 4> cp{0, 0, 1, 1};
    Point anchor;
    double from, to;
    Affine prefix;
    double value(double t) const {
        if (a == b)
            return a;
        double p = e == s ? 1 : std::clamp((t - s) / (e - s), 0., 1.);
        if (bezier) {
            auto cubic = [](double t, double a, double b) {
                return 3 * t * (1 - t) * (1 - t) * a + 3 * t * t * (1 - t) * b + t * t * t;
            };
            double lo = 0, hi = 1;
            for (int i = 0; i < 40; ++i) {
                double m = (lo + hi) / 2;
                if (cubic(m, cp[0], cp[2]) < p)
                    lo = m;
                else
                    hi = m;
            }
            p = cubic((lo + hi) / 2, cp[1], cp[3]);
        } else {
            double l = curve(easing, left), span = curve(easing, right) - l;
            if (std::abs(span) >= 1e-12)
                p = (curve(easing, left + (right - left) * p) - l) / span;
        }
        return a + (b - a) * p;
    }
};
struct Track {
    std::vector<Event> events;
    void finish(Axis axis) {
        std::stable_sort(events.begin(), events.end(), [](auto &a, auto &b) { return a.s < b.s; });
        for (size_t i = 1; i < events.size(); ++i) {
            auto &p = events[i - 1];
            auto &n = events[i];
            ensureNoise(n.s >= p.e && (n.s != p.s || (axis >= Rotation && p.s == p.e && p.step)),
                        "overlapping area track events");
            if (axis >= Rotation)
                n.prefix =
                    relative(axis, p.to, n.from, p.anchor) * relative(axis, p.from, p.to, p.anchor) * p.prefix;
        }
    }
    const Event *at(double t) const {
        auto it = std::upper_bound(events.begin(), events.end(), t + eps,
                                   [](double t, const Event &e) { return t < e.s; });
        return it == events.begin() ? nullptr : &*--it;
    }
};
struct Interval {
    double s, e, ready;
};
enum State { Disabled, Ready, Active };
struct Zone {
    size_t areaIndex;
    float x, y, hx, hy, angle, yScale;
    State state;
    float mix;
    bool invert;
    bool marker = false;
    std::array<uint8_t,3> tint{};
};
struct Area {
    size_t index;
    Point center, half;
    double appear, disappear;
    bool invert;
    std::vector<Interval> intervals;
    std::array<Track, 5> tracks;
    std::optional<Zone> sample(double t, float aspect) const {
        if (t + eps < appear || t + eps >= disappear)
            return {};
        auto next = std::upper_bound(intervals.begin(), intervals.end(), t + eps,
                                     [](double t, const Interval &i) { return t < i.s; });
        State st = Disabled;
        float mix = 0;
        if (next != intervals.begin() && t + eps < (next - 1)->e) {
            st = Active;
            mix = 1;
        } else if (next != intervals.end() && next->ready > 0 && t + eps >= next->s - next->ready) {
            st = Ready;
            mix =
                float((1 + std::cos(std::clamp((t - next->s + next->ready) / next->ready, 0., 1.) * pi * 6)) / 2);
        }
        double v[] = {center.x, center.y, 0., 1., 1.};
        Point p = center;
        for (Axis a : {ScaleX, ScaleY, Rotation, MoveX, MoveY})
            if (auto *e = tracks[a].at(t)) {
                v[a] = e->value(t);
                if (a >= Rotation)
                    p = relative(a, e->from, v[a], e->anchor).apply(e->prefix.apply(p));
            }
        p.x += v[MoveX] - center.x;
        p.y += v[MoveY] - center.y;
        float hx = float(std::abs(half.x * v[ScaleX])) * float(unit),
              hy = float(std::abs(half.y * v[ScaleY])) * float(unit);
        if (hx == 0 || hy == 0)
            return {};
        return Zone{index,
                    float(p.x * unit),
                    float(p.y * unit * 1.5 / aspect),
                    hx,
                    hy,
                    float(-v[Rotation] * pi / 180.),
                    1.5f / aspect,
                    st,
                    mix,
                    invert};
    }
};
// Phira core/rpe_block.rs. Recorder codes are starts, never speed ramps.
struct MarkerLine {
    std::array<std::vector<Track>, 4> channels;
    bool inherit = false;
    double value(int channel, double t) const {
        double result = 0;
        for (const auto &track : channels[channel]) {
            auto e = track.at(t);
            result += e ? e->value(t) : track.events.front().a;
        }
        return result;
    }
};
struct Marker {
    size_t index;
    bool invert;
    double order;
    Point anchor{.5, .5}, pixels{900, 900};
    std::vector<MarkerLine> chain; // root to leaf
    std::array<Track, 5> extended; // scale X/Y and RGB
    struct Span {
        double start;
        int code;
        std::array<float, 4> times{1000000, 1000000, 1000000, 1000000};
    };
    std::vector<Span> spans;
    void finish() {
        auto sort = [](auto &v) {
            std::stable_sort(v.begin(), v.end(), [](auto a, auto b) { return a.start < b.start; });
        };
        if (!spans.empty()) {
            sort(spans);
            // A repeated or decreasing speed code starts a new lifecycle.
            for (size_t i = 0; i < spans.size();) {
                size_t end = i + 1;
                while (end < spans.size() && spans[end].code > spans[end - 1].code && spans[end].code != 4)
                    ++end;
                auto times = spans[i].times;
                times[0] = float(spans[i].start);
                if (end < spans.size())
                    times[3] = float(spans[end].start);
                for (size_t k = i; k < end; ++k)
                    times[spans[k].code - 1] = float(spans[k].start);
                for (size_t k = i; k < end; ++k)
                    spans[k].times = times;
                i = end;
            }
            return;
        }
        const auto &line = chain.back();
        std::vector<double> knots{0};
        for (const auto &track : line.channels[3])
            for (const auto &e : track.events) {
                knots.push_back(e.s);
                knots.push_back(e.e);
            }
        auto alpha = [&](double t) { return line.channels[3].empty() ? 255. : line.value(3, t); };
        std::sort(knots.begin(), knots.end());
        knots.erase(std::unique(knots.begin(), knots.end()), knots.end());
        auto cuts = knots;
        for (size_t i = 1; i < knots.size(); ++i)
            for (double threshold : {0., 128.}) {
                double lo = knots[i - 1], hi = knots[i] - std::min(1e-8, (knots[i] - lo) * 1e-8);
                bool left = alpha(lo) > threshold;
                if (left == (alpha(hi) > threshold))
                    continue;
                for (int k = 0; k < 40; ++k) {
                    double mid = (lo + hi) / 2;
                    if ((alpha(mid) > threshold) == left)
                        lo = mid;
                    else
                        hi = mid;
                }
                cuts.push_back(hi);
            }
        std::sort(cuts.begin(), cuts.end());
        for (size_t i = 0; i < cuts.size(); ++i) {
            double a = alpha(i + 1 == cuts.size() ? cuts[i] : (cuts[i] + cuts[i + 1]) / 2);
            int code = a <= 0 ? 4 : a <= 128 ? 1 : 2;
            if (spans.empty() || spans.back().code != code)
                spans.push_back({cuts[i], code});
        }
        for (size_t i = 0; i < spans.size(); ++i) {
            auto &s = spans[i];
            if (s.code == 4)
                continue;
            bool following = i + 1 < spans.size();
            float end = following ? float(spans[i + 1].start) : 1000000;
            float enable = s.code == 2 ? float(s.start) : following && spans[i + 1].code == 2 ? end : 1000000;
            s.times = {float(s.start), enable, s.code == 2 ? end : 1000000, end};
        }
    }
    const Span *at(double t) const {
        auto next = std::upper_bound(spans.begin(), spans.end(), t,
                                     [](double t, const Span &s) { return t < s.start; });
        return next == spans.begin() || (next - 1)->code == 4 ? nullptr : &*--next;
    }
    std::optional<Zone> sample(double t, float aspect) const {
        auto span = at(t);
        if (!span)
            return {};
        int code = span->code;
        bool ready = code == 1 && span->times[1] <= t + .5;
        double x = 0, y = 0, r = 0;
        for (const auto &line : chain) {
            double dx = line.value(0, t), dy = line.value(1, t);
            x += cos(r) * dx - sin(r) * dy;
            y += sin(r) * dx + cos(r) * dy;
            r = (line.inherit ? r : 0) - line.value(2, t) * pi / 180;
        }
        auto get = [&](int k, double fallback) {
            auto e = extended[k].at(t);
            return e ? e->value(t) : fallback;
        };
        double w = pixels.x * get(0, 1), h = pixels.y * get(1, 1);
        if (std::abs(w * unit) < 1e-6 || std::abs(h * unit) < 1e-6)
            return {};
        double dx = (.5 - anchor.x) * w, dy = (.5 - anchor.y) * h;
        x += cos(r) * dx - sin(r) * dy;
        y += sin(r) * dx + cos(r) * dy;
        Zone z{index,
               float(x * unit),
               float(y * unit * 1.5 / aspect),
               float(std::abs(w) / 1350),
               float(std::abs(h) / 1350),
               float(r),
               1.5f / aspect,
               code == 2 ? Active
               : ready   ? Ready
                         : Disabled,
               1,
               invert};
        z.marker = true;
        for (int k = 0; k < 3; ++k)
            z.tint[k] = uint8_t(std::round(std::clamp(get(2 + k, k ? 84 : 255), 0., 255.)));
        return z;
    }
};
struct Layer {
    std::string id, skin, channel;
    double maskScaleX = 1, maskScaleY = 1;
    std::vector<Area> areas;
    std::vector<Marker> markers;
};
struct Chart {
    std::vector<Layer> layers;
    bool needsProjection = false;
};
inline void sample(const Layer &layer, double chartSeconds, float aspect, std::vector<Zone> &out) {
    ensureNoise(std::isfinite(chartSeconds) && std::isfinite(aspect) && aspect > 0, "invalid chart clock/aspect");
    out.clear();
    for (const auto &m : layer.markers)
        if (auto z = m.sample(chartSeconds, aspect)) out.push_back(*z);
    for (auto &a : layer.areas)
        if (auto z = a.sample(chartSeconds, aspect))
            out.push_back(*z);
}
inline int maskDimension(int viewport, double scale) {
    double n = std::floor(viewport * scale);
    ensureNoise(n >= 1 && n <= 4096, "invalid blockMask dimension");
    return int(n);
}
} // namespace pmnoise

#pragma once
#include "PMNoiseGeometry.hpp"

namespace pmnoise {
// A persistent PreviewBlockControl per marker. Hidden and zero-scale frames
// park it outside the viewport, retaining its index for replay and seeks.
struct StockMarker {
    struct XY {
        float x, y;
    } low{-10, -10}, high{-9, -9};
    float degrees = 0;
    std::array<float, 4> times{1000000, 1000000, 1000000, 1000000};
    std::optional<Zone> zone;
};
inline StockMarker stockMarker(const Marker &m, double seconds, float aspect, bool mirror) {
    StockMarker out;
    auto span = m.at(seconds);
    if (!span)
        return out;
    out.times = span->times;
    out.zone = m.sample(seconds, aspect);
    if (!out.zone)
        return out;
    const auto &z = *out.zone;
    float x = .5f + (mirror ? -.5f : .5f) * z.x, y = .5f + .5f * aspect * z.y;
    float dx = .5f * z.hx, dy = .5f * aspect * z.yScale * z.hy;
    out.low = {x - dx, y - dy};
    out.high = {x + dx, y + dy};
    out.degrees = float(z.angle * 180 / pi) * (mirror ? -1 : 1);
    return out;
}
inline std::string stockList(const std::vector<Marker> &markers) {
    std::string json = R"({"blockAreaList":[)";
    for (const auto &m : markers) {
        if (json.back() != '[')
            json += ',';
        json +=
            R"({"bottomLeftPercentage":{"x":-10,"y":-10},"topRightPercentage":{"x":-9,"y":-9},"appearTime":1000000,"enableTime":1000000,"disableTime":1000000,"disappearTime":1000000,"rotateEvents":[],"moveEvents":[],"scaleEvents":[],"isSubtract":)";
        json += m.invert ? "true}" : "false}";
    }
    return json + "]}";
}
} // namespace pmnoise

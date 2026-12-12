#pragma once
#include "PMNoiseGeometry.hpp"
#include <map>
#include "PMMarkerName.hpp"
namespace pmnoise::decode {
// Read-only JSON view shared by Foundation and host fixture tests. Missing != JSON null.
enum Kind { Missing, Null, Object, Array, String, Number, Bool };
template <class J> size_t list(J j, size_t cap, bool optional = true) {
    if (optional && j.kind() == Missing)
        return 0;
    ensureNoise(j.kind() == Array && j.size() <= cap, "invalid/oversized array");
    return j.size();
}
template <class J> double num(J j) {
    ensureNoise(j.kind() == Number && std::isfinite(j.num()), "expected finite number");
    return j.num();
}
template <class J> double num(J j, double def) { return j.kind() == Missing ? def : num(j); }
template <class J> bool flag(J j, bool allowNumber = false) {
    if (j.kind() == Missing)
        return false;
    if (j.kind() == Bool)
        return j.boolean();
    ensureNoise(allowNumber && j.kind() == Number && (j.num() == 0 || j.num() == 1), "expected boolean flag");
    return j.num() == 1;
}
template <class J> std::string str(J j) {
    ensureNoise(j.kind() == String, "expected string");
    return j.str();
}
template <class J> double beat(J j) {
    ensureNoise(list(j, 3, false) == 3, "invalid beat tuple");
    double v[3];
    for (int i = 0; i < 3; ++i) {
        v[i] = num(j.at(i));
        ensureNoise(std::trunc(v[i]) == v[i] && std::abs(v[i]) <= 9007199254740991., "invalid beat integer");
    }
    ensureNoise(v[2] > 0, "invalid beat divisor");
    return v[0] + v[1] / v[2];
}
template <class J> Point pos(J j) { return {num(j["x"]), num(j["y"])}; }
struct Tempo {
    struct B {
        double b, bpm, sec;
    };
    std::vector<B> v;
    template <class J> explicit Tempo(J j) {
        auto n = list(j, 100000, false);
        ensureNoise(n > 0, "empty BPMList");
        for (size_t i = 0; i < n; ++i) {
            auto e = j.at(i);
            auto bpm = num(e["bpm"]);
            ensureNoise(bpm > 0, "nonpositive BPM");
            v.push_back({beat(e["startTime"]), bpm, 0});
        }
        std::stable_sort(v.begin(), v.end(), [](auto &a, auto &b) { return a.b < b.b; });
        v[0].sec = v[0].b * 60 / v[0].bpm;
        for (size_t i = 1; i < n; ++i)
            v[i].sec = v[i - 1].sec + (v[i].b - v[i - 1].b) * 60 / v[i - 1].bpm;
    }
    template <class J> double time(J j) const {
        double b = beat(j);
        auto it = std::upper_bound(v.begin(), v.end(), b, [](double b, const B &e) { return b < e.b; });
        if (it != v.begin())
            --it;
        double s = it->sec + (b - it->b) * 60 / it->bpm;
        ensureNoise(std::isfinite(s), "invalid tempo conversion");
        return s;
    }
};
template <class J> Event event(J j, Axis axis, const Tempo &tempo, int component = -1) {
    Event e{};
    e.s = tempo.time(j["startTime"]);
    e.e = tempo.time(j["endTime"]);
    ensureNoise(e.s <= e.e, "negative event duration");
    auto scalar = [&](J value) {
        if (component < 0) return num(value);
        ensureNoise(list(value, 4, false) >= 3, "invalid marker color");
        return num(value.at(component));
    };
    e.a = scalar(j["start"]);
    e.b = scalar(j["end"]);
    double id = num(j["easingType"], 1);
    ensureNoise(id == std::floor(id) && id >= 1 && id <= 29, "invalid easingType");
    e.easing = int(id);
    e.left = num(j["easingLeft"], 0);
    e.right = num(j["easingRight"], 1);
    ensureNoise(e.left >= 0 && e.left < e.right && e.right <= 1, "invalid easing range");
    ensureNoise(!flag(j["inst"], true) || e.a == e.b, "invalid inst event");
    e.bezier = flag(j["bezier"], true);
    auto cp = j["bezierPoints"];
    if (cp.kind() != Missing) {
        ensureNoise(list(cp, 4, false) == 4, "invalid bezierPoints");
        for (int i = 0; i < 4; ++i)
            e.cp[i] = num(cp.at(i));
    }
    ensureNoise(!e.bezier || (e.cp[0] >= 0 && e.cp[0] <= 1 && e.cp[2] >= 0 && e.cp[2] <= 1), "invalid bezier x");
    auto from = j["transformStart"], to = j["transformEnd"];
    bool hasFrom = from.kind() != Missing && from.kind() != Null,
         hasTo = to.kind() != Missing && to.kind() != Null;
    e.from = hasFrom ? num(from) : e.a;
    e.to = hasTo ? num(to) : e.b;
    e.step = flag(j["transformStep"]);
    ensureNoise(!e.step || e.s == e.e, "transformStep requires zero duration");
    if (axis >= Rotation)
        e.anchor = pos(j["anchor"]);
    else
        ensureNoise(!hasFrom && !hasTo && !e.step, "transform metadata on move");
    return e;
}
template <class J> Area area(J j, size_t index, const Tempo &tempo, size_t &budget) {
    Area a{};
    a.index = index;
    auto bl = pos(j["bottomLeft"]), tr = pos(j["topRight"]);
    a.center = {(bl.x + tr.x) / 2, (bl.y + tr.y) / 2};
    a.half = {std::abs(tr.x - bl.x) / 2, std::abs(tr.y - bl.y) / 2};
    ensureNoise(std::isfinite(a.center.x) && std::isfinite(a.center.y) && std::isfinite(a.half.x) &&
                    std::isfinite(a.half.y),
                "invalid rectangle");
    a.appear = tempo.time(j["appearTime"]);
    a.disappear = tempo.time(j["disappearTime"]);
    ensureNoise(a.appear <= a.disappear, "negative area lifetime");
    a.invert = flag(j["isInvert"]);
    auto intervals = j["activeIntervals"];
    size_t n = list(intervals, budget);
    budget -= n;
    for (size_t i = 0; i < n; ++i) {
        auto v = intervals.at(i), r = v["readyFlash"];
        double s = tempo.time(v["startTime"]), end = tempo.time(v["endTime"]);
        ensureNoise(s <= end, "negative active interval");
        double flash = r.kind() == Missing ? .5
                       : r.kind() == Bool  ? (r.boolean() ? .5 : 0)
                                           : std::round(1000 * std::max(0., num(r))) / 1000;
        if (s < end)
            a.intervals.push_back({s, end, flash});
    }
    std::stable_sort(a.intervals.begin(), a.intervals.end(), [](auto &x, auto &y) { return x.s < y.s; });
    for (size_t i = 1; i < a.intervals.size(); ++i)
        ensureNoise(a.intervals[i - 1].e <= a.intervals[i].s, "overlapping active intervals");
    for (auto &i : a.intervals) {
        i.s = std::max(i.s, a.appear);
        i.e = std::min(i.e, a.disappear);
    }
    a.intervals.erase(std::remove_if(a.intervals.begin(), a.intervals.end(), [](auto &i) { return i.s >= i.e; }),
                      a.intervals.end());
    constexpr const char *names[] = {"moveXEvents", "moveYEvents", "rotateEvents", "scaleXEvents", "scaleYEvents"};
    for (int k = 0; k < 5; ++k) {
        auto track = j[names[k]];
        n = list(track, budget);
        budget -= n;
        auto &dest = a.tracks[k];
        dest.events.reserve(n);
        for (size_t i = 0; i < n; ++i)
            dest.events.push_back(event(track.at(i), Axis(k), tempo));
        dest.finish(Axis(k));
    }
    return a;
}
inline bool validSkin(const std::string &skin) {
    if (skin.rfind("shader/", 0) != 0)
        return false;
    auto name = skin.substr(7);
    return !name.empty() && name != "." && name != ".." && name.find_first_of("/\\:?#") == name.npos &&
           name.find('\0') == name.npos;
}
template <class J> void markers(J root, Chart &chart, size_t &budget) {
    auto lines = root["judgeLineList"];
    if (lines.kind() != Array)
        return;
    std::optional<Tempo> tempo;
    Layer layer;
    layer.id = "texture-markers";
    for (size_t i = 0; i < lines.size(); ++i) {
        auto leaf = lines.at(i), name = leaf["Texture"];
        int kind = name.kind() == String ? markerKind(name.str()) : -1;
        if (kind < 0)
            continue;
        ensureNoise(lines.size() <= 2048, "too many marker lines");
        if (!tempo)
            tempo.emplace(root["BPMList"]);
        Marker m{};
        m.index = i;
        m.invert = kind == 1;
        m.order = num(leaf["zOrder"], 0);
        auto anchor = leaf["anchor"];
        if (anchor.kind() == Array && list(anchor, 2) == 2)
            m.anchor = {num(anchor.at(0)), num(anchor.at(1))};
        size_t id = i;
        for (;;) {
            ensureNoise(m.chain.size() < lines.size() && m.chain.size() < 128, "invalid marker ancestry");
            auto line = lines.at(id);
            double factor = num(line["bpmfactor"], 1);
            ensureNoise(factor > 0, "invalid marker bpmfactor");
            MarkerLine pose;
            pose.inherit = flag(line["rotateWithFather"], true);
            auto count = [&](J events) {
                size_t n = events.kind() == Null ? 0 : list(events, budget);
                budget -= n;
                return n;
            };
            auto track = [&](J events, int component = -1) {
                Track tr;
                size_t n = count(events);
                for (size_t j = 0; j < n; ++j) {
                    auto e = event(events.at(j), MoveX, *tempo, component);
                    e.s *= factor;
                    e.e *= factor;
                    tr.events.push_back(e);
                }
                std::stable_sort(tr.events.begin(), tr.events.end(),
                                 [](const Event &a, const Event &b) { return a.s < b.s; });
                return tr;
            };
            auto layers = line["eventLayers"];
            size_t n = layers.kind() == Null ? 0 : list(layers, 64);
            for (size_t j = 0; j < n; ++j) {
                auto l = layers.at(j);
                if (l.kind() == Null)
                    continue;
                const char *keys[] = {"moveXEvents", "moveYEvents", "rotateEvents", "alphaEvents"};
                for (int k = 0; k < (id == i ? 4 : 3); ++k) {
                    auto tr = track(l[keys[k]]);
                    if (!tr.events.empty())
                        pose.channels[k].push_back(std::move(tr));
                }
                if (id != i)
                    continue;
                auto speeds = l["speedEvents"];
                size_t ns = count(speeds);
                for (size_t k = 0; k < ns; ++k) {
                    auto e = speeds.at(k);
                    double code = num(e["start"]);
                    if (code >= 1 && code <= 4 && code == std::floor(code))
                        m.spans.push_back({tempo->time(e["startTime"]) * factor, int(code)});
                }
            }
            if (id == i) {
                auto ext = line["extended"];
                m.extended[0] = track(ext["scaleXEvents"]);
                m.extended[1] = track(ext["scaleYEvents"]);
                for (int k = 0; k < 3; ++k)
                    m.extended[k + 2] = track(ext["colorEvents"], k);
            }
            m.chain.push_back(std::move(pose));
            double parent = num(line["father"], -1);
            if (parent < 0)
                break;
            ensureNoise(parent < lines.size() && parent == std::floor(parent), "invalid marker parent");
            id = size_t(parent);
        }
        std::reverse(m.chain.begin(), m.chain.end());
        m.finish();
        layer.markers.push_back(std::move(m));
    }
    if (!layer.markers.empty()) {
        std::stable_sort(layer.markers.begin(), layer.markers.end(),
                         [](const Marker &a, const Marker &b) { return a.order < b.order; });
        chart.layers.push_back(std::move(layer));
    }
}
// readConfig(skin) returns an empty/missing view for a genuine single-pass default.
template <class J, class ReadConfig> Chart chart(J root, ReadConfig readConfig) {
    ensureNoise(root.kind() == Object, "expected RPE source object");
    Chart c;
    auto types = root["globalEvents"]["types"];
    for (auto k : {"spatial-camera/position", "spatial-camera/rotation", "spatial-camera/lens"})
        if (types[k].kind() != Missing)
            c.needsProjection = true;
    auto layers = root["noiseAreaLayers"];
    size_t n = list(layers, 32);
    std::map<std::string, size_t> ids;
    if (layers.kind() != Missing)
        ensureNoise(n > 0, "empty noiseAreaLayers");
    for (size_t i = 0; i < n; ++i) {
        auto v = layers.at(i);
        Layer l;
        l.id = str(v["id"]);
        ensureNoise(ids.emplace(l.id, i).second, "duplicate noise layer ID");
        if (v["channel"].kind() == String)
            l.channel = str(v["channel"]);
        if (v["skin"].kind() == String)
            l.skin = str(v["skin"]);
        if (!l.skin.empty()) {
            ensureNoise(validSkin(l.skin), "invalid skin root");
            auto cfg = readConfig(l.skin);
            if (cfg.kind() != Missing) {
                ensureNoise(num(cfg["version"]) == 1, "invalid skin config version");
                auto low = cfg["lowPerformance"];
                auto mask =
                    (l.channel == "low" && low.kind() != Missing && low.kind() != Null ? low : cfg)["blockMask"];
                l.maskScaleX = num(mask["scaleX"], 1);
                l.maskScaleY = num(mask["scaleY"], 1);
                ensureNoise(l.maskScaleX > 0 && l.maskScaleY > 0, "invalid mask scale");
            }
        }
        c.layers.push_back(std::move(l));
    }
    auto areas = root["blockAreaList"];
    size_t count = list(areas, 100000), budget = 1000000;
    std::optional<Tempo> tempo;
    for (size_t i = 0; i < count; ++i) {
        try {
            auto v = areas.at(i);
            bool next = v["bottomLeft"].kind() != Missing || v["topRight"].kind() != Missing;
            bool native = v["bottomLeftPercentage"].kind() != Missing || v["topRightPercentage"].kind() != Missing;
            ensureNoise(next != native, "ambiguous or unknown block schema");
            if (!next)
                continue;
            if (!tempo)
                tempo.emplace(root["BPMList"]);
            if (c.layers.empty()) {
                Layer l;
                l.id = "default";
                c.layers.push_back(std::move(l));
            }
            size_t layer = 0;
            if (n) {
                auto id = v["layerId"];
                auto it = ids.find(id.kind() == String ? str(id) : "default");
                ensureNoise(it != ids.end(), "unknown layerId");
                layer = it->second;
            }
            c.layers[layer].areas.push_back(area(v, i, *tempo, budget));
        } catch (const std::invalid_argument &ex) {
            throw std::invalid_argument("blockAreaList[" + std::to_string(i) + "]: " + ex.what());
        }
    }
    markers(root, c, budget);
    return c;
}
} // namespace pmnoise::decode

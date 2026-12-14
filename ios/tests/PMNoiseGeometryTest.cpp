// Host-only JSON backend (nlohmann_json headers); no dependency in the iOS target.
// Build: c++ -std=c++17 -O2 -I<directory containing nlohmann/json.hpp> PMNoiseGeometryTest.cpp -o noise-test
// Usage: noise-test [rpe-next fixture directory [unpacked ConneC song folder]]
#include "../PhiMod/Core/PMNoiseDecode.hpp"
#include "../PhiMod/Core/PMNoiseMask.hpp"
#include "../PhiMod/Core/PMNoiseTouch.hpp"
#include "../PhiMod/Core/PMStockMarker.hpp"
#include <nlohmann/json.hpp>
#include <fstream>
#include <iostream>
using namespace pmnoise;
using namespace pmnoise::decode;
using Json = nlohmann::json;
struct View {
    const Json *j = nullptr;
    Kind kind() const {
        return !j                ? Missing
               : j->is_object()  ? Object
               : j->is_array()   ? Array
               : j->is_string()  ? String
               : j->is_boolean() ? Bool
               : j->is_number()  ? Number
                                 : Null;
    }
    View operator[](const char *key) const {
        return kind() == Object && j->contains(key) ? View{&j->at(key)} : View{};
    }
    size_t size() const { return j->size(); }
    View at(size_t i) const { return {&j->at(i)}; }
    double num() const { return j->get<double>(); }
    std::string str() const { return j->get<std::string>(); }
    bool boolean() const { return j->get<bool>(); }
};
Json read(const std::string &path) {
    std::ifstream f(path);
    return Json::parse(f);
}
Chart load(const Json &source, const Json *config = nullptr) {
    return chart(View{&source}, [&](auto &) { return View{config}; });
}
void check(bool v, const char *msg) {
    if (!v)
        throw std::runtime_error(msg);
}
template <class F> void rejects(F f) {
    try {
        f();
    } catch (const std::invalid_argument &) {
        return;
    }
    throw std::runtime_error("expected rejection");
}
void judgment() {
    Area area{};
    area.half = {270,270}; area.appear = 0; area.disappear = 10;
    auto hit = [&](double time, Point p) {
        auto z = area.sample(time, 1.5f);
        return z && blocks({*z}, p, 1.5f);
    };
    check(!hit(2, {}), "visible with empty activeIntervals");
    area.intervals.push_back({2,4,.5});
    check(!hit(1.75, {}) && hit(2, {}) && !hit(4, {}) && hit(3, {}), "ready/start/end/backward seek");
    check(!hit(3,{.39,0}), "inset margin");
    auto z = *area.sample(2,1.5f), inv = z;
    inv.invert = true;
    check(blocks({inv},{},1.5f) && !blocks({z,inv},{},1.5f) && !blocks({inv,inv,inv},{},1.5f), "RPEN same-layer inversion");
    TouchPlane plane{{4,1},{4,5},{2,1}};
    auto p = plane.chartPoint({3,4},2,true);
    check(p && p->x == -.5 && p->y == 0, "rotated native XY and mirrored input");
    check(!plane.chartPoint({1,4},2,false) && !TouchPlane{}.chartPoint({},2,false), "letterbox/singular viewport");
}
void masks() {
    MaskScratch scratch;
    Mask out;
    Zone z{0, 0, 0, 1, 1, 0, 1, Active, 1, false};
    std::vector<Zone> v;
    auto pixel = [&](int expected) {
        rasterize(v, 1, 4, 4, nullptr, scratch, out);
        for (size_t i = 0; i < out.rgba.size(); i += 4) {
            check(out.rgba[i] == expected && out.rgba[i + 1] == 0 && out.rgba[i + 2] == 0 &&
                      out.rgba[i + 3] == 255,
                  "six bit mask");
        }
    };
    pixel(0);
    v.push_back(z);
    pixel(1);
    z.invert = true;
    v.push_back(z);
    pixel(3);
    v.push_back(z);
    pixel(1);
    v.push_back(z);
    pixel(1);
    z.state = Ready;
    v = {z};
    pixel(40);
    z.invert = false;
    v.push_back(z);
    pixel(60);
    z.state = Active;
    v.push_back(z);
    pixel(61);
    z.invert = true;
    v.push_back(z);
    pixel(63);
    z = {0, -.5f, -.5f, .25f, .25f, 0, 1, Disabled, 0, false};
    v = {z};
    rasterize(v, 1, 4, 4, nullptr, scratch, out);
    for (int i = 0; i < 16; ++i)
        check(out.rgba[4 * i] == (i % 4 < 2 && i / 4 < 2 ? 4 : 0),
              "pixel-center inclusive edge / row orientation");
    v[0].hx = v[0].hy = .5f;
    Projection m = {1, 0, .5f, 0, 1, .5f, 0, 0, 1};
    rasterize(v, 1, 4, 4, &m, scratch, out);
    check(out.rgba[(2 * 4 + 1) * 4] == 4 && out.rgba[0] == 0, "projected scanline");
    for (float depth : {0.f, 151.f}) {
        m[8] = depth;
        rasterize(v, 1, 4, 4, &m, scratch, out);
        for (int i = 0; i < 16; ++i)
            check(out.rgba[i * 4] == 0, "depth clipping");
    }
    check(maskDimension(1919, .125) == 239, "floor mask dimensions");
    rejects([] { maskDimension(4, .125); });
}
void parsing() {
    Json j = Json::parse(
        R"({"noiseAreaLayers":[{"id":"default","skin":"shader/Test","channel":"low"},{"id":"second"}],"BPMList":[{"startTime":[0,0,1],"bpm":60},{"startTime":[2,0,1],"bpm":120}],"blockAreaList":[{"bottomLeftPercentage":{}},{"bottomLeft":{"x":-300,"y":-200},"topRight":{"x":300,"y":200},"appearTime":[-1,0,1],"disappearTime":[4,0,1],"activeIntervals":[{"startTime":[3,0,1],"endTime":[6,0,1]}]}]})");
    Json cfg = Json::parse(
        R"({"version":1,"blockMask":{"scaleX":0.5},"lowPerformance":{"blockMask":{"scaleX":0.125,"scaleY":0.25}}})");
    auto c = load(j, &cfg);
    Frame f;
    frame(c, 0, 2, 80, 40, f);
    check(f.mask.width == 10 && f.mask.height == 10 && f.zones.size() == 1 && f.zones[0].areaIndex == 1 &&
              f.zones[0].state == Ready,
          "ready/default owner/index");
    frame(c, 0, 2.5, 80, 40, f);
    check(f.zones[0].state == Active, "tempo change");
    frame(c, 0, 3, 80, 40, f);
    check(f.zones.empty(), "disappear exclusive");
    frame(c, 0, -1, 80, 40, f);
    check(f.zones[0].state == Disabled, "negative beat");
    frame(c, 1, 2.5, 80, 40, f);
    check(f.zones.empty(), "layer isolation");
    j["globalEvents"]["types"]["spatial-camera/position"] = Json::object();
    auto camera = load(j, &cfg);
    rejects([&] { frame(camera, 0, 0, 80, 40, f); });
    auto bad = j;
    bad["blockAreaList"][1]["layerId"] = "none";
    rejects([&] { load(bad); });
    bad = j;
    bad["blockAreaList"][1]["appearTime"][2] = 0;
    rejects([&] { load(bad); });
    bad = j;
    bad["noiseAreaLayers"][0]["skin"] = "shader/..";
    rejects([&] { load(bad); });
}
void oracle(const std::string &dir) {
    auto c = load(read(dir + "/chart.json"));
    auto samples = read(dir + "/samples.json").at("samples");
    for (float aspect : {1.f, 4.f / 3, 1.5f, 16.f / 9, 19.5f / 9, 22.f / 9})
        for (auto it = samples.rbegin(); it != samples.rend(); ++it) {
            auto &row = *it;
            auto &a = c.layers.at(0).areas.at(row["id"].get<size_t>());
            auto z = a.sample(row["time"], aspect);
            std::string st = row["state"];
            auto &p = row["points"];
            if (st.find("hidden") == 0) {
                check(!z, "hidden golden sample");
                continue;
            }
            auto point = [](const Json &p) { return Point{p["x"], p["y"]}; };
            auto distance = [](Point a, Point b) { return std::hypot(a.x - b.x, a.y - b.y); };
            if (!z) {
                check(std::min(distance(point(p[0]), point(p[1])), distance(point(p[1]), point(p[2]))) < .0001,
                      "non-degenerate missing");
                continue;
            }
            check(z->state == (st == "active"  ? Active
                               : st == "ready" ? Ready
                                               : Disabled) &&
                      std::abs(z->mix - row["mix"].get<double>()) < 1e-6,
                  "golden interval state");
            Point center{z->x / unit, z->y / (unit * 1.5 / aspect)};
            check(distance(center, point(row["center"])) < .005, "golden center");
            for (auto &expected : p) {
                double closest = 1e20;
                for (int i : {-1, 1})
                    for (int j : {-1, 1}) {
                        double dx = i * z->hx / unit, dy = j * z->hy / unit;
                        closest = std::min(
                            closest, distance(point(expected),
                                              {center.x + dx * std::cos(z->angle) - dy * std::sin(z->angle),
                                               center.y + dx * std::sin(z->angle) + dy * std::cos(z->angle)}));
                    }
                check(closest < .01, "golden rotated corner");
            }
        }
    std::cout << samples.size() << " reference samples x 6 aspects OK\n";
}
void connec(const std::string &dir) {
    auto cfg = read(dir + "/shader/NoiseField/config.json");
    auto c = load(read(dir + "/source.rpe.json"), &cfg);
    check(c.layers.size() == 1 && c.layers[0].areas.size() == 1108, "sample layer");
    for (auto &a : c.layers[0].areas) check(a.intervals.empty(), "ConneC has no interval capable of capturing a finger");
    Frame f;
    frame(c, 0, 2, 1920, 1080, f);
    auto original = f.mask.rgba;
    int normals = 0, inverses = 0;
    for (size_t i = 0; i < original.size(); i += 4) {
        check(!(original[i] & ~12), "unexpected active/ready");
        normals += !!(original[i] & 4);
        inverses += !!(original[i] & 8);
    }
    check(f.mask.width == 240 && f.mask.height == 135 && normals == 5828 && inverses == 0 && f.zones.size() == 10,
          "sample mask");
    std::cout << "ConneC t=2: " << f.zones.size() << " zones, " << normals << " normal, " << inverses
              << " inverse pixels\n";
    // Independent point-in-rotated-rect oracle for the real sample, not scanline spans.
    frame(c, 0, 8.2, 1920, 1080, f);
    int inversePixels = 0;
    float aspect = 1920.f / 1080;
    for (int y = 0; y < f.mask.height; ++y)
        for (int x = 0; x < f.mask.width; ++x) {
            float px = (x + .5f) * 2 / f.mask.width - 1, py = ((y + .5f) * 2 / f.mask.height - 1) / aspect;
            int normal = 0, inverse = 0;
            bool onEdge = false;
            for (auto z : f.zones) {
                float dx = px - z.x, dy = (py - z.y) / z.yScale, s = std::sin(z.angle), c = std::cos(z.angle);
                float ex = std::abs(c * dx + s * dy) - z.hx, ey = std::abs(-s * dx + c * dy) - z.hy;
                if (std::abs(ex) < 1e-6f || std::abs(ey) < 1e-6f)
                    onEdge = true;
                if (ex <= 0 && ey <= 0)
                    (z.invert ? inverse : normal)++;
            }
            int expected = (normal ? 4 : 0) | (inverse == 1 ? 8 : 0);
            if (!onEdge)
                check(f.mask.rgba[(size_t(y) * f.mask.width + x) * 4] == expected, "sample per-pixel oracle");
            inversePixels += inverse == 1;
        }
    check(inversePixels > 0, "sample inverted coverage");
    std::cout << "ConneC t=8.2: " << inversePixels << " inverse pixels (point oracle)\n";
    frame(c, 0, 0, 1920, 1080, f);
    check(f.zones.empty(), "sample intro");
    frame(c, 0, 2, 1920, 1080, f);
    check(original == f.mask.rgba, "seek mask determinism");
}
// Feed real host-side decoded geometry to the optional stock ARM64 pathway test.
int stockFixture() {
    auto chart = load(Json::parse(R"({"META":{"RPEVersion":230},"BPMList":[{"bpm":60,"startTime":[0,0,1]}],"blockAreaList":[{"bottomLeft":{"x":-180,"y":-180},"topRight":{"x":180,"y":180},"appearTime":[0,0,1],"disappearTime":[4,0,1],"activeIntervals":[{"startTime":[1,0,1],"endTime":[2,0,1]}]}]})"));
    TouchPlane plane{{0,0},{1,0},{0,1}};
    std::vector<Zone> zones;
    double time, x, y;
    while (std::cin >> time >> x >> y) {
        sample(chart.layers.at(0),time,1,zones);
        auto p = plane.chartPoint({x,y},1,false);
        std::cout << (p && blocks(zones,*p,1)) << std::endl;
    }
    return 0;
}
void markerTests() {
    Area area{};
    area.half = {150, 100};
    area.appear = 0;
    area.disappear = 8;
    area.intervals = {{1, 2, 0}, {2, 3, 0}, {5, 6, .25}};
    auto late = stockArea(area, 4.9, 1.5f, false);
    check(late.zone && late.zone->state == Ready && late.times[1] == 5, "plain ready window");
    auto early = stockArea(area, 2, 1.5f, false);
    check(early.zone && early.times[1] == 2 && early.times[2] == 3, "plain interval after seek");
    check(!stockArea(area, 8, 1.5f, false).zone, "plain disappear");
    area.intervals.clear();
    auto disabled = stockArea(area, 2, 1.5f, false);
    check(disabled.zone && disabled.zone->state == Disabled, "visible inactive plain area");
    check(markerKind("guide/ISSUBTRACT0.PNG") == 0 && markerKind("guide\\isSubtract1.png") == 1,
          "marker basenames");
    check(markerKind("isSubtract1.png.backup") == -1 && markerKind("myisSubtract0.png") == -1,
          "ordinary textures");
    check(load(Json::parse(R"({"judgeLineList":[{"Texture":"poster.png"},{"Texture":"line.png"}]})"))
              .layers.empty(),
          "ordinary lines");
    auto source = Json::parse(
        R"({"BPMList":[{"bpm":60,"startTime":[0,0,1]}],"judgeLineList":[{"Texture":"guide/isSubtract1.png","anchor":[0,0.5],"bpmfactor":2,"eventLayers":[null,{"speedEvents":[{"startTime":[0,0,1],"start":10},{"startTime":[1,0,1],"start":1},{"startTime":[2,0,1],"start":2},{"startTime":[3,0,1],"start":3},{"startTime":[4,0,1],"start":4}]}],"extended":{"scaleXEvents":[{"startTime":[0,0,1],"endTime":[1,0,1],"start":-1,"end":-1}],"colorEvents":[{"startTime":[0,0,1],"endTime":[4,0,1],"start":[255,0,0],"end":[0,0,255]}]}}]})");
    auto chart = load(source);
    auto &m = chart.layers.front().markers.front();
    check(!m.at(1) && m.at(2)->times == std::array<float, 4>{2, 4, 6, 8} && !m.at(8), "recorder lifecycle");
    check(m.sample(3.6, 1.5)->state == Ready && m.sample(4, 1.5)->state == Active &&
              m.sample(6, 1.5)->state == Disabled,
          "transition boundaries");
    auto b = stockMarker(m, 4, 1.5, true);
    check(b.zone && b.zone->tint == std::array<uint8_t, 3>{128, 0, 128} && std::abs(b.low.x - .5) < 1e-5,
          "signed anchor, mirror and tint");
    check(blocks({*b.zone, *b.zone, *b.zone}, {-.66, 0}, 1.5), "marker inverse parity");
    auto &events = source["judgeLineList"][0]["eventLayers"][1];
    events.erase("speedEvents");
    events["alphaEvents"] = Json::parse(R"([{"startTime":[0,0,1],"endTime":[1,0,1],"start":0,"end":255}])");
    auto fallback = load(source);
    auto &a = fallback.layers.front().markers.front();
    check(a.sample(.25, 1.5)->state == Disabled && a.sample(1.1, 1.5)->state == Active, "alpha fallback");
}
int main(int argc, char **argv) {
    try {
        if (argc == 2 && std::string(argv[1]) == "--stock-fixture")
            return stockFixture();
        if (argc == 3 && std::string(argv[1]) == "--markers") {
            auto c = load(read(argv[2]));
            check(c.layers.size() == 1 && c.layers.front().markers.size() == 6,
                  "expected six DEINOS markers");
            std::vector<Zone> zones;
            const auto &layer = c.layers.front();
            check(std::count_if(layer.markers.begin(), layer.markers.end(),
                                [](const Marker &m) { return m.invert; }) == 2,
                  "two subtract markers");
            auto stock = Json::parse(stockList(layer.markers)).at("blockAreaList");
            check(stock.size() == 6 && stock[2]["isSubtract"] && stock[3]["isSubtract"] &&
                      !stock[0]["isSubtract"],
                  "stock flags");
            auto &preview = layer.markers[1];
            check(preview.at(4. * 60 / 190)->code == 1 && preview.at(8. * 60 / 190)->code == 2,
                  "beat 4 and 8 codes");
            for (float aspect : {1.5f, 16.f / 9, 4.f / 3}) {
                auto at = [&](double beat) { sample(layer, beat * 60 / 190, aspect, zones); };
                auto blocked = [&](double x, double y) {
                    return blocks(zones, {x / 675, y / 450 / aspect}, aspect);
                };
                at(4);
                check(zones.empty(), "zero scale at preview start");
                at(6);
                check(zones.size() == 3 && zones.front().state == Disabled && !blocked(600, 0), "preview");
                at(7);
                check(zones.size() == 3 && zones.front().state == Ready && !blocked(600, 0), "ready");
                at(8);
                check(zones.empty(), "zero scale at activation");
                at(8.5);
                check(zones.size() == 3 && zones.front().state == Active && blocked(600, 0), "active");
                at(39);
                check(zones.size() == 3 && blocked(0, 0) && !blocked(0, 300) && !blocked(0, -280),
                      "beat 39 touch");
                std::cout << "beat 39 aspect " << aspect << " center=" << blocked(0, 0)
                          << " upper=" << blocked(0, 300) << " lower=" << blocked(0, -280) << std::endl;
                auto full = stockMarker(layer.markers[0], 39. * 60 / 190, aspect, false);
                check(full.zone && full.zone->tint == std::array<uint8_t, 3>{255, 0, 255} &&
                          std::abs(full.low.x) < 1e-5 && std::abs(full.high.y - 1) < 1e-5,
                      "stock full area and magenta");
                for (int i : {2, 3}) {
                    auto hole = stockMarker(layer.markers[i], 39. * 60 / 190, aspect, false);
                    float y = .5f + (i == 2 ? 300.f : -280.f) / 900;
                    check(hole.zone && hole.zone->invert && hole.low.y < y && hole.high.y > y &&
                              hole.low.x < .5 && hole.high.x > .5,
                          "stock hole");
                }
                at(7);
                check(!blocked(600, 0), "seek to preview");
            }
            // Sweep the complete PEZ, including repeated recorder codes and rotating strips.
            unsigned visible = 0, rotated = 0;
            for (int frame = 0; frame < 168.254 * 60; ++frame) {
                double time = frame / 60.;
                for (const auto &m : layer.markers) {
                    auto block = stockMarker(m, time, 16.f / 9, false);
                    if (!block.zone) continue;
                    ++visible;
                    if (std::abs(block.degrees) > .01) ++rotated;
                    check(std::isfinite(block.degrees) && block.low.x < block.high.x &&
                              block.low.y < block.high.y, "stock transform");
                    check((block.times[1] <= time && time < block.times[2]) ==
                              (block.zone->state == Active), "stock activation");
                }
            }
            check(rotated > 0, "rotated stock blocks");
            std::cout << visible << " visible marker samples, " << rotated << " rotated\n";
            return 0;
        }
        markerTests();
        judgment();
        masks();
        parsing();
        if (argc > 1)
            oracle(argv[1]);
        if (argc > 2)
            connec(argv[2]);
        std::cout << "noise geometry OK\n";
        return 0;
    } catch (const std::exception &e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}

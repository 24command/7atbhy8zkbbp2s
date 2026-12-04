#include "PMPresenterSmoke.hpp"
#include "PMNoiseGraph.hpp"
#include "../../PhiMod/Core/PMNoiseMask.hpp"
#include <cstring>
#include <fstream>
#include <iterator>

using namespace smoke;
namespace gpu = pmnoise::gpu;

// No Metal substitute here: use actual compiler, frame uniforms and mask rasterizer;
// interpret only the fixture's two fragment operations. Apple uses real GPU pixels.
static float scalar(const gpu::Draw &d, const std::vector<uint8_t> &bytes, const char *name) {
    for (const auto &u : d.shader->program.uniforms)
        if (u.name == name && u.offset + sizeof(float) <= bytes.size()) {
            float f;
            std::memcpy(&f, bytes.data() + u.offset, sizeof(f));
            return f;
        }
    throw std::runtime_error(std::string("missing reflected fixture uniform: ") + name);
}

int main(int argc, char **argv) {
    try {
        if (argc != 2)
            throw std::runtime_error("expected presenter fixture folder");
        std::array<gpu::Graph, 2> graphs;
        pmnoise::Chart chart;
        chart.layers.resize(2);
        for (int i = 0; i < 2; ++i) {
            gpu::Spec spec;
            spec.parameters["secondLayer"] = {double(i)};
            spec.passes.push_back({"main.glsl", "$screen"});
            graphs[i] = gpu::compileGraph(spec, [&](const std::string &name) {
                std::ifstream f(std::string(argv[1]) + "/shader/Tone/" + name);
                if (!f)
                    throw std::runtime_error("missing fixture shader");
                return std::string(std::istreambuf_iterator<char>(f), {});
            });
            gpu::validateSize(graphs[i], {w, h});
            pmnoise::Area area{};
            area.center = i ? pmnoise::Point{-337.5, 0} : pmnoise::Point{0, -225};
            area.half = i ? pmnoise::Point{337.5, 450} : pmnoise::Point{675, 225};
            area.disappear = i ? 1.0 : .5;
            area.intervals = {{0, area.disappear, 0}};
            chart.layers[i].areas.push_back(area);
            if (!i) {
                area.appear = 1.;
                area.disappear = 1.5;
                area.intervals = {{1., 1.5, 0}};
                chart.layers[i].areas.push_back(area);
            }
        }
        const gpu::Size vp{w, h};
        for (unsigned n = 0; n < frames; ++n) {
            std::array<Pixel, W * H> drawable;
            for (unsigned y = 0; y < H; ++y)
                for (unsigned x = 0; x < W; ++x)
                    drawable[y * W + x] = scene(n, x, y);
            drawable[hudY * W + hudX] = hud(n);
            for (unsigned i = 0; i < graphs.size(); ++i) {
                const auto &graph = graphs[i];
                const auto &draw = graph.draws.at(0);
                gpu::Frame f{clock(n) + .125, {{touchU(n), .25, n * .5, 1}}};
                auto bytes = gpu::uniforms(graph, draw, f, vp, vp, vp, {vp, vp});
                bool second = scalar(draw, bytes, "secondLayer") > .5f;
                int step = int(std::floor(2 * scalar(draw, bytes, "time")) +
                               (scalar(draw, bytes, "touchPoints") - .25f) * 16);
                pmnoise::Frame areas;
                pmnoise::frame(chart, i, clock(n), w, h, areas);
                for (unsigned v = 0; v < h; ++v)
                    for (unsigned u = 0; u < w; ++u) {
                        if (!areas.mask.rgba.at(4 * (v * w + u)))
                            continue;
                        auto &c = drawable[(Y + h - 1 - v) * W + X + u];
                        if (!second) {
                            std::swap(c[0], c[2]);
                            c[0] += 11 + step;
                        } else {
                            std::swap(c[0], c[1]);
                            c[2] += step;
                        }
                    }
            }
            for (unsigned y = 0; y < H; ++y)
                for (unsigned x = 0; x < W; ++x)
                    check(n, x, y, drawable[y * W + x]);
        }
        std::puts("PASS portable presenter contract: three masked frames, compiled tones, HUD and borders");
        return 0;
    } catch (const std::exception &e) {
        std::fprintf(stderr, "%s\n", e.what());
        return 1;
    }
}

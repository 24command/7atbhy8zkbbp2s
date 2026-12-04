// Host conformance probe. The Python driver supplies real shader bytes and a
// config-derived typed Spec, not precompiled MSL or a list of expected slots.
#include "PMNoiseImage.hpp"
#include <cassert>
#include <cstring>
#include <fstream>
#include <iostream>
#include <iterator>
#include <set>
#include <stdexcept>
using namespace pmnoise::gpu;
static std::string read(const std::string &file) {
    std::ifstream f(file, std::ios::binary);
    if (!f)
        throw std::runtime_error(file);
    return {std::istreambuf_iterator<char>(f), {}};
}
static void fails(const std::function<void()> &fn) {
    try {
        fn();
    } catch (const std::exception &) {
        return;
    }
    throw std::runtime_error("expected rejection");
}
static float scalar(const std::vector<uint8_t> &b, const Draw &d, std::string name, unsigned element = 0) {
    for (auto &u : d.shader->program.uniforms)
        if (u.name == name) {
            float x;
            memcpy(&x, b.data() + u.offset + element * u.arrayStride, 4);
            return x;
        }
    throw std::runtime_error(name);
}
int main() {
    try {
        Spec s;
        std::ifstream cfg("graph.spec");
        std::string op, n, v;
        double x, y;
        int lin;
        while (cfg >> op) {
            if (op == "mask") {
                cfg >> s.mask.x >> s.mask.y;
            } else if (op == "target") {
                cfg >> n >> x >> y >> v >> lin;
                s.targets[n] = {{x, y},
                                v == "r8"    ? Format::R8
                                : v == "rg8" ? Format::RG8
                                             : Format::RGBA8,
                                bool(lin)};
            } else if (op == "pass") {
                cfg >> n >> v;
                s.passes.push_back({n, v});
            } else if (op == "in") {
                cfg >> n >> v;
                s.passes.back().inputs[n] = v;
            } else if (op == "constant") {
                cfg >> n >> x;
                s.passes.back().constants[n] = {x};
            } else
                throw std::runtime_error(op);
        }
        auto g = compileGraph(s, read);
        validateSize(g, {1919, 1079});
        assert(g.draws.size() == 14 && g.targets.size() == 7);
        assert(g.mask.dims({1919, 1079}) == Size(239, 134));
        assert(g.draws[2].component == 'r' && !g.draws[2].load);
        assert(g.draws[8].component == 'g' && g.draws[8].load);
        assert(g.draws[3].shader == g.draws[7].shader);
        std::set<std::string> images;
        std::set<const Fragment *> unique;
        Frame frame{1.25, {{.1, .8, .2, 1}, {.75, .15, .3, 0}}};
        for (auto &d : g.draws) {
            unique.insert(d.shader.get());
            std::vector<Size> sizes;
            for (unsigned i = 0; i < d.bindings.size(); ++i) {
                auto &b = d.bindings[i];
                if (b.kind == Binding::Asset) {
                    images.insert(b.name);
                    assert(read(b.name).substr(1, 3) == "PNG" && !b.sampling.linear);
                }
                // SPIRV-Cross may omit an unused argument; any emitted argument must
                // retain its reflected index (also tested with a live two-input pass below).
                sizes.emplace_back(50 + i, 90 + i);
            }
            auto bytes = uniforms(g, d, frame, {800, 640}, {200, 160}, {100, 80}, sizes);
            const auto &file = s.passes[&d - g.draws.data()].shader;
            // Generated Metal struct sizes, not the offset just past the last scalar.
            const std::map<std::string, size_t> abi{{"composeActive.glsl", 16}, {"disabled.glsl", 48},
                {"ready.glsl", 24}, {"touchMask.glsl", 544}, {"main.glsl", 624}};
            if (auto it = abi.find(file); it != abi.end()) assert(bytes.size() == it->second);
            if (file == "disabled.glsl") {
                assert(scalar(bytes, d, "outlineColor") == 1.f && scalar(bytes, d, "disabledFillOpacity") == .4f);
                assert(g.parameters.at("outlineColor")[1] == .33018857);
            }
            for (size_t i = 0; i < d.bindings.size(); ++i) {
                const auto &name = d.shader->slots[i];
                if (name == "blockMask") assert(d.bindings[i].kind == Binding::Mask);
                if (name == "screenTexture") assert(d.bindings[i].kind == Binding::Screen);
            }
            if (d.constants.count("passWeight"))
                assert(scalar(bytes, d, "passWeight") == float(d.constants.at("passWeight")[0]));
            if (d.shader == g.draws.back().shader) {
                assert(scalar(bytes, d, "touchPoints", 1) == .75f);
                assert(scalar(bytes, d, "time") == 1.25f);
            }
        }
        assert(images.size() == 3 && unique.size() == 10);
        for (auto &path : images) {
            auto file = read(path);
            std::vector<uint8_t> png(file.begin(), file.end());
            auto decoded = decodeImage(png, {});
            std::ofstream out(path + ".rgba", std::ios::binary);
            out.write(reinterpret_cast<const char *>(decoded.rgba.data()), decoded.rgba.size());
            png[29] ^= 1;
            fails([&] { decodeImage(png, {}); });
        }
        // Last float at offset 4080 fits in 4084 SPIR-V bytes, but rounds up to
        // exactly 4096 in the emitted MSL struct. Never inline it.
        std::string many;
        for (int i = 0; i < 254; ++i) many += "uniform vec4 a" + std::to_string(i) + ";\n";
        auto wide = [&](std::string more) {
            return compileFragment("wide.glsl", many + more + "uniform float tail; void main(){gl_FragColor=a0*tail;}");
        };
        assert(wide("").program.uniformBytes == 4080);
        fails([&] { wide("uniform vec4 more;"); });
        auto sample = [](const std::string &) {
            return std::string("varying vec2 uv;uniform sampler2D alpha;uniform sampler2D beta;void "
                               "main(){gl_FragColor=texture2D(alpha,uv)+texture2D(beta,uv);}");
        };
        Spec duo;
        duo.passes = {{"main.glsl", "$screen", {{"alpha", "$screen"}, {"beta", "$screen"}}}};
        auto df = compileGraph(duo, sample).draws[0].shader;
        assert(df->slots == std::vector<std::string>({"alpha", "beta"}));
        for (auto suffix : {"[[texture(0)]]", "[[texture(1)]]", "[[sampler(0)]]", "[[sampler(1)]]"})
            assert(df->program.msl.find(suffix) != std::string::npos);
        auto invalid = duo;
        invalid.passes[0].inputs.erase("beta");
        fails([&] { compileGraph(invalid, sample); });
        invalid = duo;
        invalid.targets["x"] = {};
        invalid.passes[0].inputs["alpha"] = "x";
        fails([&] { compileGraph(invalid, sample); });
        invalid = duo;
        invalid.passes[0].shader = "../evil";
        fails([&] { compileGraph(invalid, sample); });
        invalid = duo;
        invalid.targets["x"].noClear = true;
        fails([&] { compileGraph(invalid, sample); });
        invalid = duo;
        invalid.passes[0].output = "$screen.g";
        fails([&] { compileGraph(invalid, sample); });
        fails([&] { validateSize(g, {4096, 4096}); });
        auto bad = frame;
        bad.touches.resize(33);
        fails([&] {
            uniforms(g, g.draws[0], bad, {8, 8}, {1, 1}, {1, 1},
                     std::vector<Size>(g.draws[0].bindings.size()));
        });
        std::vector<uint8_t> png = {128, 0, 0, 128, 0, 255, 0, 255};
        Image img;
        img.srgb = img.premultiply = true;
        prepareImage(png, {1, 2}, img);
        assert(png == std::vector<uint8_t>({0, 255, 0, 255, 28, 0, 0, 128}));
        std::cout << "PASS: 14 passes / 10 reflected programs / 7 targets / 3 images; binding, channel, "
                     "uniform, budget and rejection checks\n";
    } catch (const std::exception &e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}

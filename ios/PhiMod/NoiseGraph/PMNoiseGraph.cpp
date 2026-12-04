#include "PMNoiseGraph.hpp"
#include <algorithm>
#include <cmath>
#include <regex>
#include <set>
#include <sstream>
#include <stdexcept>

namespace pmnoise::gpu {
namespace {
using Error = std::runtime_error;
void path(const std::string &s) {
    if (s.empty() || s.size() > 1024 || s.find_first_of("\\:?#") != s.npos || s.find('\0') != s.npos)
        throw Error("invalid skin path");
    size_t i = 0;
    for (;;) {
        auto j = s.find('/', i);
        auto part = s.substr(i, j - i);
        if (part.empty() || part == "." || part == "..")
            throw Error("invalid skin path: " + s);
        if (j == s.npos)
            break;
        i = j + 1;
    }
}
void metadata(Fragment &f, const std::string &file, const std::string &source) {
    static const std::regex image(R"(\buniform\s+sampler2D\s+(\w+)\s*;\s*//\s*@texture\s+(\S+)([^\r\n]*))");
    auto slash = file.rfind('/');
    std::string dir = slash == file.npos ? "" : file.substr(0, slash + 1);
    for (std::sregex_iterator it(source.begin(), source.end(), image), end; it != end; ++it) {
        auto m = *it;
        Image a;
        a.path = dir + m[2].str();
        path(a.path);
        a.sampling.linear = true;
        std::istringstream flags(m[3].str());
        std::string flag;
        while (flags >> flag) {
            if (flag == "filter=nearest")
                a.sampling.linear = false;
            else if (flag == "filter=linear")
                a.sampling.linear = true;
            else if (flag == "wrap=mirror")
                a.sampling.wrap = Wrap::Mirror;
            else if (flag == "wrap=repeat")
                a.sampling.wrap = Wrap::Repeat;
            else if (flag == "colorspace=srgb")
                a.srgb = true;
            else if (flag == "alphaMode=premult")
                a.premultiply = true;
        }
        if (!f.images.emplace(m[1].str(), a).second)
            throw Error(file + ": duplicate @texture annotation");
    }
}
Values mainDefaults(const std::string &source) {
    static const std::regex re(R"(\buniform\s+(float|vec2|vec4)\s+(\w+)\s*;[^\r\n]*?//\s*%([^%\r\n]+)%)");
    Values out;
    for (std::sregex_iterator it(source.begin(), source.end(), re), end; it != end; ++it) {
        auto m = *it;
        std::istringstream items(m[3].str());
        std::string item;
        std::vector<double> v;
        while (std::getline(items, item, ',')) {
            std::istringstream number(item);
            double x;
            if (!(number >> x) || !(number >> std::ws).eof() || !std::isfinite(x))
                throw Error("invalid main.glsl default: " + m[2].str());
            v.push_back(x);
        }
        if (v.size() != (m[1] == "float" ? 1 : m[1] == "vec2" ? 2 : 4))
            throw Error("wrong default arity: " + m[2].str());
        out[m[2].str()] = std::move(v);
    }
    return out;
}
void validate(const Values &values) {
    for (auto &kv : values)
        if (kv.second.empty() || kv.second.size() > 4 ||
            !std::all_of(kv.second.begin(), kv.second.end(), [](double v) { return std::isfinite(v); }))
            throw Error("invalid value: " + kv.first);
}
} // namespace
Size Scale::dims(Size v) const {
    auto dim = [](unsigned n, double factor) {
        auto d = std::floor(n * factor);
        if (!(d >= 1 && d <= 4096))
            throw Error("target dimension outside 1..4096");
        return unsigned(d);
    };
    return {dim(v.first, x), dim(v.second, y)};
}
Graph compileGraph(const Spec &s, const ReadText &read) {
    if (s.passes.empty() || s.passes.size() > 64 || s.targets.size() > 64)
        throw Error("invalid graph size");
    for (auto &t : s.targets)
        if (t.second.noClear || t.first.empty() || t.first == "$screen" || t.first.find('.') != t.first.npos)
            throw Error("unsupported history or invalid target: " + t.first);
    Graph g;
    g.mask = s.mask;
    g.targets = s.targets;
    auto main = read("main.glsl");
    if (main.size() > 1024 * 1024)
        throw Error("main.glsl too large");
    g.parameters = mainDefaults(main);
    validate(s.parameters);
    for (auto &kv : s.parameters)
        g.parameters[kv.first] = kv.second;
    if (g.parameters.count("touchReleaseDuration") && g.parameters.at("touchReleaseDuration").front() < 0)
        throw Error("negative touch release duration");
    std::map<std::string, std::shared_ptr<Fragment>> cache;
    std::set<std::string> written;
    for (auto &p : s.passes) {
        path(p.shader);
        auto &f = cache[p.shader];
        if (!f) {
            auto text = p.shader == "main.glsl" ? main : read(p.shader);
            f = std::make_shared<Fragment>(compileFragment(p.shader, text));
            metadata(*f, p.shader, text);
        }
        Draw d;
        d.shader = f;
        d.constants = p.constants;
        validate(d.constants);
        auto dot = p.output.find('.');
        d.target = p.output.substr(0, dot);
        bool screen = d.target == "$screen";
        auto target = g.targets.find(d.target);
        if (!screen && target == g.targets.end())
            throw Error("unknown output: " + p.output);
        if (dot != p.output.npos) {
            std::string channels = screen                                 ? ""
                                   : target->second.format == Format::R8  ? "r"
                                   : target->second.format == Format::RG8 ? "rg"
                                                                          : "rgba";
            if (p.output.size() != dot + 2 || channels.find(p.output.back()) == channels.npos)
                throw Error("invalid output channel: " + p.output);
            d.component = p.output.back();
            d.load = written.count(d.target) != 0;
        }
        for (auto &kv : p.inputs)
            if (kv.second != "$screen" && (!written.count(kv.second) || kv.second == d.target))
                throw Error("uninitialized input or feedback: " + kv.second);
        for (auto &name : f->slots) {
            Binding b{};
            auto in = p.inputs.find(name);
            auto img = f->images.find(name);
            if (img != f->images.end()) {
                b.kind = Binding::Asset;
                b.image = img->second;
                b.name = b.image.path;
                b.sampling = b.image.sampling;
            } else if (in != p.inputs.end() && in->second != "$screen") {
                b.kind = Binding::Named;
                b.name = in->second;
                b.sampling.linear = g.targets.at(b.name).linear;
            } else if (in != p.inputs.end() || name == "screenTexture")
                b.kind = Binding::Screen;
            else if (name == "blockMask")
                b.kind = Binding::Mask;
            else
                throw Error(p.shader + ": unbound sampler: " + name);
            d.bindings.push_back(std::move(b));
        }
        written.insert(d.target);
        g.draws.push_back(std::move(d));
    }
    return g;
}
void validateSize(const Graph &g, Size v) {
    Scale{}.dims(v);
    g.mask.dims(v);
    uint64_t pixels = 2ull * v.first * v.second;
    for (auto &t : g.targets) {
        auto d = t.second.scale.dims(v);
        pixels += 3ull * d.first * d.second;
    }
    if (pixels > 32000000)
        throw Error("graph exceeds reference target pixel budget");
}
std::vector<uint8_t> uniforms(const Graph &g, const Draw &d, const Frame &f, Size vp, Size out, Size mask,
                              const std::vector<Size> &textures) {
    if (textures.size() != d.bindings.size() || f.touches.size() > 32 || !std::isfinite(f.time) ||
        !out.first || !out.second)
        throw Error("invalid frame");
    Values values;
    auto size = [](Size s) { return std::vector<double>{double(s.first), double(s.second)}; };
    for (size_t i = 0; i < textures.size(); ++i)
        values[d.shader->slots[i] + "Size"] = size(textures[i]);
    for (auto &kv : g.parameters)
        values[kv.first] = kv.second;
    for (auto &kv : d.constants)
        values[kv.first] = kv.second;
    values["screenSize"] = values["screenTextureSize"] = size(vp);
    values["targetSize"] = size(out);
    values["blockMaskSize"] = size(mask);
    values["targetTexelSize"] = {1. / out.first, 1. / out.second};
    std::vector<uint8_t> bytes(d.shader->program.uniformBytes, 0);
    for (auto &u : d.shader->program.uniforms) {
        if (u.name == "time" || u.name == "touchCount" || u.name == "touchPoints")
            continue;
        if (auto it = values.find(u.name); it != values.end()) {
            if (it->second.size() != u.rows)
                throw Error("uniform shape mismatch: " + u.name);
            for (unsigned i = 0; i < u.rows; ++i)
                pmfullshader::put(bytes, u, i, it->second[i]);
        }
    }
    applyFrame(bytes, d, f);
    return bytes;
}
void applyFrame(std::vector<uint8_t> &bytes, const Draw &d, const Frame &f) {
    if (bytes.size() != d.shader->program.uniformBytes || f.touches.size() > 32 || !std::isfinite(f.time))
        throw Error("invalid frame uniforms");
    for (auto &u : d.shader->program.uniforms) {
        if (u.name == "time")
            pmfullshader::put(bytes, u, 0, f.time);
        else if (u.name == "touchCount")
            pmfullshader::put(bytes, u, 0, double(f.touches.size()));
        else if (u.name == "touchPoints" && u.arrayCount == 32) {
            for (unsigned i = 0; i < f.touches.size(); ++i)
                for (unsigned j = 0; j < 4; ++j) {
                    if (!std::isfinite(f.touches[i][j]))
                        throw Error("nonfinite touch");
                    pmfullshader::put(bytes, u, i * 4 + j, f.touches[i][j]);
                }
        }
    }
}
void prepareImage(std::vector<uint8_t> &bytes, Size s, const Image &a) {
    if (!s.first || !s.second || s.first > 4096 || s.second > 4096 ||
        bytes.size() != 4ull * s.first * s.second)
        throw Error("invalid RGBA8 image");
    for (size_t i = 0; i < bytes.size(); i += 4)
        for (unsigned k = 0; k < 3; ++k) {
            double x = bytes[i + k] / 255.;
            if (a.srgb)
                x = x <= 0.04045 ? x / 12.92 : std::pow((x + 0.055) / 1.055, 2.4);
            if (a.premultiply)
                x *= bytes[i + 3] / 255.;
            bytes[i + k] = uint8_t(std::round(x * 255));
        }
    size_t stride = 4ull * s.first;
    for (unsigned y = 0; y < s.second / 2; ++y)
        std::swap_ranges(bytes.begin() + y * stride, bytes.begin() + (y + 1) * stride,
                         bytes.begin() + (s.second - 1 - y) * stride);
}
} // namespace pmnoise::gpu

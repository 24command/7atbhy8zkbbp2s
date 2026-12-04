#pragma once
#include "../Core/PMFullShaderCompiler.hpp"
#include <array>
#include <functional>
#include <map>
#include <memory>
#include <utility>

// Offscreen RPEN v1 subset: unorm targets, no history, full-coverage fragment
// programs. All textures share one convention: Metal row 0 contains GLSL v=0.
namespace pmnoise::gpu {
using Size = std::pair<unsigned, unsigned>;
using Values = std::map<std::string, std::vector<double>>;
using ReadText = std::function<std::string(const std::string &)>; // relative to validated skin root
struct Scale {
    double x = 1, y = 1;
    Size dims(Size) const;
};
enum class Format { R8, RG8, RGBA8 };
enum class Wrap { Clamp, Repeat, Mirror };
struct Sampling {
    Wrap wrap = Wrap::Clamp;
    bool linear = false;
};
struct Target {
    Scale scale;
    Format format = Format::RGBA8;
    bool linear = false, noClear = false;
};
struct Pass {
    std::string shader, output;
    std::map<std::string, std::string> inputs;
    Values constants;
};
struct Spec {
    Scale mask;
    std::map<std::string, Target> targets;
    std::vector<Pass> passes;
    Values parameters;
};
struct Image {
    std::string path;
    Sampling sampling;
    bool srgb = false, premultiply = false;
};
struct Fragment {
    pmfullshader::Program program;
    std::vector<std::string> slots;
    std::map<std::string, Image> images;
};
struct Binding {
    enum Kind { Screen, Mask, Named, Asset } kind;
    std::string name;
    Sampling sampling;
    Image image;
};
struct Draw {
    std::shared_ptr<const Fragment> shader;
    std::string target;
    char component = 0;
    bool load = false;
    std::vector<Binding> bindings;
    Values constants;
};
struct Graph {
    Scale mask;
    std::map<std::string, Target> targets;
    Values parameters;
    std::vector<Draw> draws;
};
struct Frame {
    double time = 0; // song seconds + skin offset, never wall clock
    // Sorted by touch ID, including released touches during release duration.
    // (chart U, chart V, elapsed seconds since down/release, 1 down / 0 released).
    std::vector<std::array<double, 4>> touches;
};
// Throw on unsupported input. Build on import/preload, not in the rendering loop.
Fragment compileFragment(const std::string &file, const std::string &source);
Graph compileGraph(const Spec &, const ReadText &);
void validateSize(const Graph &, Size viewport);
std::vector<uint8_t> uniforms(const Graph &, const Draw &, const Frame &, Size viewport, Size output,
                              Size mask, const std::vector<Size> &textures);
// Update a fresh copy of the prepacked zero-touch baseline for a frame slot.
void applyFrame(std::vector<uint8_t> &, const Draw &, const Frame &);
// Straight RGBA8, top-first decoded PNG -> raw bytes as uploaded by PhiraPro.
void prepareImage(std::vector<uint8_t> &, Size, const Image &);
} // namespace pmnoise::gpu

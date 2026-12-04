#include "PMNoiseGraph.hpp"
#include "glslang/Public/ShaderLang.h"
#include "glslang/Public/ResourceLimits.h"
#include "SPIRV/GlslangToSpv.h"
#include "../Core/PMMetalBlockCompiler.hpp"
#include <algorithm>
#include <mutex>
#include <regex>
#include <stdexcept>

namespace pmnoise::gpu {
namespace {
using Error = std::runtime_error;
// Strip comments without joining tokens; the original source is separately
// scanned for RPEN metadata. Avoid recursive .* across a whole shader on MSVC.
std::string clean(std::string s) {
    for (size_t i = 0; i + 1 < s.size();) {
        if (s[i] != '/' || (s[i + 1] != '/' && s[i + 1] != '*')) {
            ++i;
            continue;
        }
        bool block = s[i + 1] == '*';
        size_t end = block ? s.find("*/", i + 2) : s.find('\n', i + 2);
        if (end == s.npos && block)
            throw Error("unterminated comment");
        end = end == s.npos ? s.size() : end + (block ? 2 : 0);
        while (i < end) {
            if (s[i] != '\n')
                s[i] = ' ';
            ++i;
        }
    }
    return s;
}
std::string modern(std::string s) {
    s = clean(std::move(s));
    if (std::regex_search(
            s, std::regex(R"(\b(pmSkin\w*|gl_FragCoord|gl_FragDepth|discard|layout|buffer|subpassInput)\b)")))
        throw Error("unsupported fragment feature for full-coverage RPEN pass");
    for (auto pair : {std::pair<const char *, const char *>{R"(#\s*version[^\n]*)", ""},
                      {R"(\bprecision\s+\w+\s+\w+\s*;)", ""},
                      {R"(\b(lowp|highp|mediump)\b)", ""},
                      {R"(\bvarying\s+vec2\s+uv\s*;)", ""},
                      {R"(\btexture2D\b)", "texture"},
                      {R"(\bgl_FragColor\b)", "pmSkinColor"}})
        s = std::regex_replace(s, std::regex(pair.first), pair.second);
    return "#version 450\nlayout(location=0) in vec2 uv;\nlayout(location=0) out vec4 pmSkinColor;\n" + s;
}
void bind(spirv_cross::CompilerMSL &c, const spirv_cross::Resource &r, unsigned slot, bool image) {
    spirv_cross::MSLResourceBinding b{};
    b.stage = spv::ExecutionModelFragment;
    b.desc_set = c.get_decoration(r.id, spv::DecorationDescriptorSet);
    b.binding = c.get_decoration(r.id, spv::DecorationBinding);
    if (image)
        b.msl_texture = b.msl_sampler = slot;
    else
        b.msl_buffer = 0;
    c.add_msl_resource_binding(b);
}
} // namespace
Fragment compileFragment(const std::string &file, const std::string &source) {
    if (source.size() > 1024 * 1024 || source.find('\0') != source.npos)
        throw Error(file + ": invalid GLSL input");
    static std::mutex mutex;
    std::lock_guard<std::mutex> guard(mutex);
    static const bool initialized = glslang::InitializeProcess();
    if (!initialized)
        throw Error("glslang initialization failed");
    auto text = modern(source);
    const char *input = text.c_str();
    glslang::TShader shader(EShLangFragment);
    shader.setStrings(&input, 1);
    shader.setEnvInput(glslang::EShSourceGlsl, EShLangFragment, glslang::EShClientVulkan, 100);
    shader.setEnvClient(glslang::EShClientVulkan, glslang::EShTargetVulkan_1_0);
    shader.setEnvTarget(glslang::EShTargetSpv, glslang::EShTargetSpv_1_0);
    shader.setEnvInputVulkanRulesRelaxed();
    shader.setAutoMapBindings(true);
    shader.setAutoMapLocations(true);
    shader.setGlobalUniformBlockName("pmSkinValues");
    shader.setGlobalUniformSet(0);
    shader.setGlobalUniformBinding(0);
    auto messages = EShMessages(EShMsgVulkanRules | EShMsgSpvRules | EShMsgRelaxedErrors);
    if (!shader.parse(GetDefaultResources(), 450, false, messages))
        throw Error(file + ": " + shader.getInfoLog());
    glslang::TProgram link;
    link.addShader(&shader);
    if (!link.link(messages) || !link.mapIO())
        throw Error(file + ": " + link.getInfoLog());
    std::vector<unsigned> words;
    glslang::SpvOptions opts;
    opts.disableOptimizer = true;
    glslang::GlslangToSpv(*link.getIntermediate(EShLangFragment), words, &opts);
    PMMetalBlockCompiler c(std::move(words));
    auto r = c.get_shader_resources();
    if (!r.storage_buffers.empty() || !r.storage_images.empty() || !r.separate_images.empty() ||
        !r.separate_samplers.empty() || !r.push_constant_buffers.empty() || !r.subpass_inputs.empty() ||
        r.stage_outputs.size() != 1 || r.stage_inputs.size() > 1 ||
        (!r.stage_inputs.empty() && r.stage_inputs.front().name != "uv") || r.uniform_buffers.size() > 1 ||
        r.sampled_images.size() > 16)
        throw Error(file + ": unsupported resource interface");
    Fragment f;
    auto &p = f.program;
    p.entry = "pmSkinFragment";
    for (auto &block : r.uniform_buffers) {
        auto &t = c.get_type(block.base_type_id);
        bind(c, block, 0, false);
        for (unsigned i = 0; i < t.member_types.size(); ++i) {
            auto &m = c.get_type(t.member_types[i]);
            pmfullshader::Uniform u;
            u.name = c.get_member_name(t.self, i);
            u.rows = m.vecsize;
            u.offset = c.type_struct_member_offset(t, i);
            if (m.columns != 1 || m.width != 32 || u.rows > 4)
                throw Error(file + ": unsupported uniform " + u.name);
            using T = spirv_cross::SPIRType;
            if (m.basetype == T::Int)
                u.scalar = u.Int;
            else if (m.basetype == T::UInt)
                u.scalar = u.UInt;
            else if (m.basetype != T::Float)
                throw Error(file + ": unsupported uniform type: " + u.name);
            if (!m.array.empty()) {
                if (m.array.size() != 1 || !m.array_size_literal[0] || m.array[0] != 32 || u.rows != 4 ||
                    u.scalar != u.Float || u.name != "touchPoints")
                    throw Error(file + ": unsupported uniform array");
                u.arrayCount = 32;
                u.arrayStride = c.type_struct_member_array_stride(t, i);
            }
            p.uniforms.push_back(u);
        }
    }
    std::sort(r.sampled_images.begin(), r.sampled_images.end(),
              [](auto &a, auto &b) { return a.name < b.name; });
    for (auto &img : r.sampled_images) {
        auto &t = c.get_type(img.type_id);
        if (!t.array.empty() || t.image.dim != spv::Dim2D || t.image.arrayed || t.image.ms || t.image.depth ||
            c.get_type(t.image.type).basetype != spirv_cross::SPIRType::Float)
            throw Error(file + ": expected ordinary sampler2D");
        bind(c, img, static_cast<unsigned>(f.slots.size()), true);
        f.slots.push_back(img.name);
    }
    auto msl = c.get_msl_options();
    msl.platform = spirv_cross::CompilerMSL::Options::iOS;
    msl.set_msl_version(2, 3);
    c.set_msl_options(msl);
    c.rename_entry_point("main", p.entry, spv::ExecutionModelFragment);
    p.msl = c.compile() + R"MSL(
struct PMSkinVertex { float4 position [[position]]; float2 uv [[user(locn0)]]; };
vertex PMSkinVertex pmSkinVertex(uint i [[vertex_id]]) {
    float2 p=i==0?float2(-1,-1):i==1?float2(3,-1):float2(-1,3);
    return {float4(p,0,1),float2(p.x*.5f+.5f,.5f-p.y*.5f)};
}
)MSL";
    // Query after compile(): the MSL backend has now chosen physical packing.
    if (!r.uniform_buffers.empty()) {
        p.uniformBytes = c.get_declared_struct_size_msl(c.get_type(r.uniform_buffers.front().base_type_id));
        if (p.uniformBytes >= 4096) // setFragmentBytes is for single-use data smaller than 4 KiB
            throw Error(file + ": uniform block too large for inline Metal bytes");
    }
    if (p.msl.find("discard_fragment") != p.msl.npos || p.msl.find("[[sample_mask]]") != p.msl.npos)
        throw Error(file + ": partial coverage unsupported");
    p.discards = false;
    return f;
}
} // namespace pmnoise::gpu

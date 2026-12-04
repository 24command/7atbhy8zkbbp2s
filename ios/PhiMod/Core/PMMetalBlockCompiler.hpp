#pragma once
#include "spirv_msl.hpp"
// SPIR-V reflection stops after the last member. Metal requires enough bytes
// for the emitted struct including its trailing alignment. Query after compile.
class PMMetalBlockCompiler : public spirv_cross::CompilerMSL {
public:
    using CompilerMSL::CompilerMSL;
    using CompilerMSL::get_declared_struct_size_msl;
};

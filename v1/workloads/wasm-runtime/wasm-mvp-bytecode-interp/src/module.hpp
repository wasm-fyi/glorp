#pragma once
#include <stddef.h>
#include <stdint.h>
#include "wasm_types.hpp"

namespace glorp_wasm {

struct FuncType {
    Vec<ValType> params;
    ValType result = ValType::Void;

    bool equals(const FuncType& o) const {
        if (result != o.result || params.size() != o.params.size()) return false;
        for (uint32_t i = 0; i < params.size(); i++) {
            if (params[i] != o.params[i]) return false;
        }
        return true;
    }
};

struct Limits {
    uint32_t min = 0;
    uint32_t max = 0;
    bool has_max = false;
};

struct InitExpr {
    enum class Kind : uint8_t {
        I32Const = 0,
        I64Const = 1,
        F32Const = 2,
        F64Const = 3,
        GlobalGet = 4,
    };
    Kind kind = Kind::I32Const;
    uint64_t imm = 0;
};

struct GlobalDef {
    ValType type = ValType::I32;
    bool is_mutable = false;
    InitExpr init;
};

struct ExportDef {
    NameSlice name;
    ExportKind kind = ExportKind::Func;
    uint32_t index = 0;
};

struct ElemSegment {
    uint32_t table_idx = 0;
    InitExpr offset;
    Vec<uint32_t> func_indices;
};

struct DataSegment {
    uint32_t mem_idx = 0;
    InitExpr offset;
    const uint8_t* bytes = nullptr;
    uint32_t len = 0;
};

struct CodeBody {
    Vec<ValType> locals;
    const uint8_t* code = nullptr;
    uint32_t code_len = 0;
};

struct BranchTarget {
    uint32_t target_pc = 0;
    uint32_t stack_height = 0;
    uint8_t arity = 0;
};

// Pre-decoded Wasm 1.0 instruction with resolved branch targets
struct DecodedInstr {
    uint8_t op = Op::Nop;
    uint8_t aux = 0;
    uint32_t imm_a = 0;
    uint32_t imm_b = 0;
    uint64_t imm64 = 0;
};

struct CompiledFunc {
    uint32_t type_idx = 0;
    uint32_t num_params = 0;
    uint32_t num_locals = 0;
    uint8_t result_arity = 0;
    ValType result_type = ValType::Void;
    Vec<DecodedInstr> instrs;
    Vec<BranchTarget> branches;
};

struct Module {
    Vec<FuncType> types;
    Vec<uint32_t> func_type_indices;
    bool has_table = false;
    Limits table_limits;
    bool has_memory = false;
    Limits memory_limits;
    Vec<GlobalDef> globals;
    Vec<ExportDef> exports;
    bool has_start = false;
    uint32_t start_func = 0;
    Vec<ElemSegment> elements;
    Vec<CodeBody> codes;
    Vec<DataSegment> data_segments;
    Vec<CompiledFunc> compiled;
    uint32_t section_count = 0;

    int32_t find_export(const char* name, ExportKind kind) const {
        for (uint32_t i = 0; i < exports.size(); i++) {
            if (exports[i].kind == kind && exports[i].name.equals(name)) {
                return static_cast<int32_t>(exports[i].index);
            }
        }
        return -1;
    }
};

Status decode_module(const uint8_t* bytes, size_t len, Module& out);
Status compile_module(Module& mod);

} // namespace glorp_wasm

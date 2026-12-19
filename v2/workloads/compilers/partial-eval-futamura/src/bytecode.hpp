#pragma once
#include <stdint.h>
#include <stddef.h>

enum class GuestOp : uint8_t {
    PUSH_I = 0,
    PUSH_F,
    LOAD_ARG,
    LOAD_LOCAL,
    STORE_LOCAL,
    ADD,
    SUB,
    MUL,
    DIV,
    MOD,
    BAND,
    BXOR,
    SHL,
    SHR,
    FADD,
    FMUL,
    I2F,
    F2I_SAT,
    CMP_LT,
    CMP_EQ,
    JZ,
    JMP,
    HALT,
};

struct GuestInstr {
    GuestOp op;
    uint8_t flags;
    int16_t imm_i16;
    int64_t imm_i64;
    double  imm_f64;
};

constexpr size_t MAX_GUEST_CODE = 256;
constexpr size_t MAX_LOCALS = 16;
constexpr size_t MAX_ARGS = 8;
constexpr size_t MAX_STACK = 32;

struct GuestProgram {
    GuestInstr code[MAX_GUEST_CODE];
    uint32_t code_len;
    uint32_t num_args;
    uint32_t num_locals;
};

struct ExecValue {
    bool is_float;
    int64_t i;
    double f;
};

inline int32_t trunc_sat_f64_s(double x) {
    return __builtin_wasm_trunc_saturate_s_i32_f64(x);
}

int64_t exec_guest(const GuestProgram* prog, const int64_t* args);

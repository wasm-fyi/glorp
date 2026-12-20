#pragma once
#include "bytecode.hpp"

enum class ResOp : uint8_t {
    CONST_I = 0,
    CONST_F,
    ARG,
    LOAD_SLOT,
    STORE_SLOT,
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
    BR_JZ,
    JMP,
    RET,
};

struct ResInstr {
    ResOp op;
    uint8_t is_float;
    uint16_t slot;
    uint32_t lhs;
    uint32_t rhs;
    int64_t imm_i;
    double imm_f;
};

struct ResBlock {
    uint32_t start_instr;
    uint32_t end_instr;
    uint32_t term_op_idx; // index of BR_JZ / JMP / RET
};

constexpr size_t MAX_RES_INSTRS = 1024;
constexpr size_t MAX_RES_BLOCKS = 64;

struct ResProgram {
    ResInstr* instrs;
    uint32_t instr_count;
    ResBlock* blocks;
    uint32_t block_count;
    uint32_t entry_block;
    uint32_t static_folded_ops;
    uint32_t algebraic_simplified;

    void init();
    uint32_t new_block();
    uint32_t emit(const ResInstr& ins);
    uint32_t emit_const_i(int64_t v);
    uint32_t emit_const_f(double v);
    uint32_t emit_arg(uint16_t arg_idx);
    uint32_t emit_bin(ResOp op, uint32_t a, uint32_t b);
    uint32_t emit_unary(ResOp op, uint32_t a);
};

int64_t exec_residual(const ResProgram* res, const int64_t* dyn_args);

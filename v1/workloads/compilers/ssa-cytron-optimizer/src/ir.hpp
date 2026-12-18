#pragma once

#include "arena.hpp"

namespace ssa {

enum class Op : uint8_t {
    Param = 0,
    Const,
    Copy,
    Add,
    Sub,
    Mul,
    Div,
    Mod,
    And,
    Or,
    Xor,
    Shl,
    Shr,
    CmpEq,
    CmpNe,
    CmpLt,
    CmpLe,
    Load,
    Store,
    Phi,
    Jump,
    Branch,
    Ret
};

struct PhiArg {
    uint32_t pred_bb;
    int32_t val;
};

struct Inst {
    uint32_t id = 0;
    uint32_t block = 0;
    Op op = Op::Const;
    int32_t dst = -1;
    int32_t lhs = -1;
    int32_t rhs = -1;
    int64_t imm = 0;
    uint32_t target_t = 0;
    uint32_t target_f = 0;
    int32_t phi_orig_var = -1;
    Vec<PhiArg> phi_args;
    bool dead = false;
};

struct BasicBlock {
    uint32_t id = 0;
    Vec<uint32_t> preds;
    Vec<uint32_t> succs;
    Vec<uint32_t> insts;
    bool reachable = true;
};

struct Function {
    uint32_t id = 0;
    uint32_t num_params = 0;
    uint32_t num_vars = 0;
    Vec<BasicBlock> blocks;
    Vec<Inst> insts;

    /* SSA def-use metadata (populated during/after Cytron SSA construction) */
    Vec<int32_t> def_inst;  /* var -> inst id (or -1) */
    Vec<int32_t> def_block; /* var -> block id (or -1) */
    Vec<Vec<uint32_t>> uses; /* var -> list of user inst ids */

    uint32_t add_block();
    void add_edge(uint32_t from, uint32_t to);
    void remove_edge(uint32_t from, uint32_t to);
    uint32_t emit(uint32_t bb, const Inst &inst);
    uint32_t emit_front(uint32_t bb, const Inst &inst);
    uint32_t emit_before_term(uint32_t bb, const Inst &inst);

    void rebuild_cfg_edges();
    void rebuild_def_use();
    void compact_dead_insts();
};

inline bool is_terminator(Op op) {
    return op == Op::Jump || op == Op::Branch || op == Op::Ret;
}

inline bool has_side_effect(Op op) {
    return op == Op::Store || op == Op::Ret || op == Op::Jump || op == Op::Branch || op == Op::Param;
}

inline bool is_binary_alu(Op op) {
    switch (op) {
        case Op::Add: case Op::Sub: case Op::Mul: case Op::Div: case Op::Mod:
        case Op::And: case Op::Or: case Op::Xor: case Op::Shl: case Op::Shr:
        case Op::CmpEq: case Op::CmpNe: case Op::CmpLt: case Op::CmpLe:
            return true;
        default:
            return false;
    }
}

bool eval_binary_op(Op op, int64_t a, int64_t b, int64_t &out);

struct ExecResult {
    bool ok = false;
    int64_t ret_val = 0;
    uint64_t mem_hash = 0;
    uint32_t steps = 0;
};

/* Executes a non-SSA (or deconstructed out-of-SSA) 3-address CFG function */
ExecResult interpret_function(const Function &fn, const int64_t *params, uint32_t nparams);

/* Serialize final CFG structure & instructions into byte buffer for hashing */
void serialize_function(const Function &fn, Vec<uint8_t> &out);

} // namespace ssa

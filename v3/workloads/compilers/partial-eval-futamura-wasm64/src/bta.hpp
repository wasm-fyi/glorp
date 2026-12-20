#pragma once
#include "bytecode.hpp"

enum class BT : uint8_t {
    Static = 0,
    Dynamic = 1,
};

struct BTVal {
    BT bt;
    bool is_float;
    int64_t s_i;
    double s_f;
    uint32_t res_node; // index in ResProgram::nodes when Dynamic
};

struct PEState {
    uint32_t pc;
    uint32_t sp;
    BTVal stack[MAX_STACK];
    BTVal locals[MAX_LOCALS];
    uint32_t num_locals;
};

struct SpecPoint {
    uint32_t guest_pc;
    uint64_t state_hash;
    uint32_t res_block;
};

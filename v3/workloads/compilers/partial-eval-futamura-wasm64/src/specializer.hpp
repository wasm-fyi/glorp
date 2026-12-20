#pragma once
#include "bta.hpp"
#include "residual_ir.hpp"

struct ArgSpec {
    BT bt;
    int64_t static_val;
};

struct Specializer {
    const GuestProgram* prog;
    const ArgSpec* arg_specs;
    ResProgram* res;
    SpecPoint* memo;
    uint32_t memo_count;
    uint32_t guest_steps;

    void specialize(const GuestProgram* p, const ArgSpec* args, ResProgram* out_res);
    uint32_t specialize_block(PEState state, uint32_t depth);
    uint64_t hash_static_state(const PEState& st) const;
};

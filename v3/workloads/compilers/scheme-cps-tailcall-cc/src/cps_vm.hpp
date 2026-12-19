#pragma once

#include "closure.hpp"

namespace scm {

struct VmResult {
    int32_t value = 0;
    uint64_t tail_calls = 0;
    uint64_t closure_allocs = 0;
    uint64_t pair_allocs = 0;
    uint64_t prim_steps = 0;
};

VmResult run_cps_tailcall_vm(const FlatModule &mod);

} // namespace scm

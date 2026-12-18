#pragma once

#include "ir.hpp"

namespace ssa {

struct SccpStats {
    uint32_t constants_folded = 0;
    uint32_t branches_folded = 0;
    uint32_t blocks_pruned = 0;
};

/* Wegman & Zadeck (1991) Sparse Conditional Constant Propagation */
SccpStats run_sccp(Function &fn);

} // namespace ssa

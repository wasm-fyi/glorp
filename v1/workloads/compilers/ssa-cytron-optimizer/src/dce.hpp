#pragma once

#include "ir.hpp"

namespace ssa {

struct DceStats {
    uint32_t copies_propagated = 0;
    uint32_t phis_simplified = 0;
    uint32_t dead_insts_removed = 0;
};

/* Copy propagation, trivial phi simplification, and mark-sweep DCE over SSA def-use chains */
DceStats run_simplify_and_dce(Function &fn);

} // namespace ssa

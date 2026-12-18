#pragma once

#include "ir.hpp"

namespace ssa {

struct DeconstructStats {
    uint32_t critical_edges_split = 0;
    uint32_t phi_copies_emitted = 0;
    uint32_t cycle_breaks = 0;
};

/*
 * Out-of-SSA deconstruction:
 *  1. Splits critical edges targeting phi-bearing blocks.
 *  2. Sequentializes parallel phi copies on each incoming predecessor edge,
 *     detecting and breaking swap cycles via fresh temporaries.
 *  3. Eliminates all Phi instructions.
 */
DeconstructStats deconstruct_ssa(Function &fn);

} // namespace ssa

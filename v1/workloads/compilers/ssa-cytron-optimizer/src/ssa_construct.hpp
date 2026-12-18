#pragma once

#include "dominator.hpp"
#include "ir.hpp"

namespace ssa {

struct SsaConstructStats {
    uint32_t phis_inserted = 0;
    uint32_t ssa_versions = 0;
};

/* Cytron et al. (1991) minimal pruned SSA construction */
SsaConstructStats construct_pruned_ssa(Function &fn, const DomInfo &dom);

/* Strict SSA structural verifier (single-def + dominance of every normal & phi use) */
bool verify_ssa(const Function &fn, const DomInfo &dom);

} // namespace ssa

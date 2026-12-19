#ifndef HOLDEM_CFR_SOLVER_HPP
#define HOLDEM_CFR_SOLVER_HPP

#include "cards.hpp"
#include "infoset.hpp"
#include <stdint.h>

namespace cfr {

struct SolveStats {
    float avg_game_value;     // Expected value to Player 0 under converged strategy
    uint32_t infosets_created;
    uint32_t iterations;
    uint32_t tree_nodes_visited;
    uint32_t simplex_recoveries;
};

// Canonical weighted private-card deal (exploits suit-isomorphism symmetry)
struct CanonicalDeal {
    int8_t c0;
    int8_t c1;
    float weight; // exact probability mass of this isomorphism class
};

// Build exact suit-isomorphic private deal table for `cfg`
int32_t build_canonical_deals(const GameConfig& cfg, CanonicalDeal* out_deals, int32_t max_deals);

// Run Alternating-Updates CFR+ with linear strategy averaging on `cfg`
SolveStats solve_cfr_plus(
    const GameConfig& cfg,
    InfoSetTable& table,
    uint32_t iterations,
    uint32_t avg_delay
);

} // namespace cfr

#endif // HOLDEM_CFR_SOLVER_HPP

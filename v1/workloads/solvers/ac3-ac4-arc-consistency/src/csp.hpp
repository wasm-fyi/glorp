#pragma once

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

namespace csp {

static constexpr uint32_t MAX_VARS = 40;
static constexpr uint32_t MAX_DOM = 24;
static constexpr uint32_t MAX_ARCS = 512;

struct Arc {
    uint16_t xi;
    uint16_t xj;
    uint64_t compat[MAX_DOM]; // bit b of compat[a] == 1 iff (a, b) allowed
};

struct CspNetwork {
    uint32_t num_vars = 0;
    uint32_t dom_size = 0;
    uint64_t domains[MAX_VARS]{};
    Arc arcs[MAX_ARCS]{};
    uint32_t num_arcs = 0;
    // Adjacency: incoming arcs where xj == v (for AC-3 re-enqueueing (xk, xi))
    uint16_t in_head[MAX_VARS]{};
    uint16_t in_next[MAX_ARCS]{};

    void init(uint32_t n_vars, uint32_t d_size) {
        num_vars = n_vars;
        dom_size = d_size;
        num_arcs = 0;
        uint64_t full = (d_size >= 64) ? ~0ULL : ((1ULL << d_size) - 1ULL);
        for (uint32_t i = 0; i < MAX_VARS; ++i) {
            domains[i] = (i < n_vars) ? full : 0ULL;
            in_head[i] = 0xFFFFu;
        }
        for (uint32_t i = 0; i < MAX_ARCS; ++i) {
            in_next[i] = 0xFFFFu;
        }
    }

    template <typename Pred>
    void add_binary_constraint(uint16_t xi, uint16_t xj, Pred pred) {
        if (num_arcs + 2 > MAX_ARCS) return;
        uint32_t fwd = num_arcs++;
        uint32_t rev = num_arcs++;
        arcs[fwd].xi = xi;
        arcs[fwd].xj = xj;
        arcs[rev].xi = xj;
        arcs[rev].xj = xi;

        for (uint32_t a = 0; a < dom_size; ++a) {
            uint64_t fwd_mask = 0;
            uint64_t rev_mask = 0;
            for (uint32_t b = 0; b < dom_size; ++b) {
                if (pred(a, b)) fwd_mask |= (1ULL << b);
                if (pred(b, a)) rev_mask |= (1ULL << b);
            }
            arcs[fwd].compat[a] = fwd_mask;
            arcs[rev].compat[a] = rev_mask;
        }

        // Link into incoming adjacency list indexed by xj
        in_next[fwd] = in_head[xj];
        in_head[xj] = static_cast<uint16_t>(fwd);
        in_next[rev] = in_head[xi];
        in_head[xi] = static_cast<uint16_t>(rev);
    }
};

struct AcResult {
    bool consistent;
    uint32_t revisions;
    uint32_t deletions;
    uint64_t domains[MAX_VARS];
};

AcResult run_ac3(const CspNetwork& net);
AcResult run_ac4(const CspNetwork& net);

} // namespace csp

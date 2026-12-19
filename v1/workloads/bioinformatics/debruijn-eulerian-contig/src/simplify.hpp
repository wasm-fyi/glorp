#ifndef DEBRUIJN_SIMPLIFY_HPP
#define DEBRUIJN_SIMPLIFY_HPP

#include <stdint.h>
#include "unitig.hpp"

namespace dbg {

struct SimplifyStats {
    uint32_t rounds = 0;
    uint32_t tips_pruned = 0;
    uint32_t tip_bases_removed = 0;
    uint32_t bubbles_popped = 0;
    uint32_t bubble_bases_removed = 0;
    uint32_t crosslinks_pruned = 0;
    uint32_t unitigs_merged = 0;
};

uint32_t banded_edit_distance(const DnaSeq& a, const DnaSeq& b, uint32_t max_band) noexcept;

SimplifyStats simplify_graph(UnitigGraph& g) noexcept;

} // namespace dbg

#endif // DEBRUIJN_SIMPLIFY_HPP

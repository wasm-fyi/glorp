#pragma once

#include "ir.hpp"

namespace ssa {

struct DomInfo {
    uint32_t nblocks = 0;
    Vec<int32_t> idom;              /* immediate dominator (-1 for entry/unreachable) */
    Vec<Vec<uint32_t>> dom_tree;    /* children in dominator tree */
    Vec<Vec<uint32_t>> df;          /* Cytron dominance frontier sets */
    Vec<uint32_t> tin;              /* Euler-tour entry timestamp */
    Vec<uint32_t> tout;             /* Euler-tour exit timestamp */
    Vec<uint32_t> rpo;              /* reachable blocks in DFS preorder */
    Vec<bool> reachable;

    bool dominates(uint32_t a, uint32_t b) const {
        if (a >= nblocks || b >= nblocks || !reachable[a] || !reachable[b]) return false;
        return tin[a] <= tin[b] && tout[b] <= tout[a];
    }
};

/* Full Lengauer-Tarjan dominator tree + Cytron dominance frontiers */
DomInfo compute_dominators_and_frontiers(const Function &fn);

} // namespace ssa

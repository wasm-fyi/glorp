/// Static 16-block irreducible CFG graph topology & dominator/SCC verifier.
/// Ensures the Relooper-flattened state machine genuinely exhibits multi-entry
/// irreducible strongly connected components.

pub const NUM_BLOCKS: usize = 16;

/// Adjacency bitmask for the 16-block CFG (entry = block 0).
/// Multi-entry irreducible SCCs:
/// - Outer entry 0 splits into {1, 2} (both enter SCC-A = {1,2,3,4,5,6})
/// - SCC-B = {7,8,9,10} has entries from both 3 and 5
/// - SCC-C = {11,12,13,14} has entries from both 8 and 10
/// - Back-edges 13 -> 2, 14 -> 4, 9 -> 1 create nested cross-linked irreducibility.
pub const CFG_EDGES: [u16; NUM_BLOCKS] = [
    (1 << 1) | (1 << 2) | (1 << 3),            // BB0: entry dispatch
    (1 << 2) | (1 << 4) | (1 << 6),            // BB1
    (1 << 1) | (1 << 3) | (1 << 5),            // BB2
    (1 << 4) | (1 << 7) | (1 << 8),            // BB3
    (1 << 5) | (1 << 6) | (1 << 1),            // BB4
    (1 << 2) | (1 << 7) | (1 << 9),            // BB5
    (1 << 3) | (1 << 10) | (1 << 15),          // BB6
    (1 << 8) | (1 << 9) | (1 << 11),           // BB7
    (1 << 7) | (1 << 10) | (1 << 12),          // BB8
    (1 << 1) | (1 << 10) | (1 << 13),          // BB9
    (1 << 7) | (1 << 11) | (1 << 14),          // BB10
    (1 << 12) | (1 << 13) | (1 << 15),         // BB11
    (1 << 11) | (1 << 14) | (1 << 6),          // BB12
    (1 << 2) | (1 << 14) | (1 << 15),          // BB13
    (1 << 4) | (1 << 11) | (1 << 15),          // BB14
    0,                                         // BB15: exit block
];

/// Compute iterative dominator bitsets for all 16 blocks and count
/// non-natural back-edges (irreducible edges u -> v where v does NOT dominate u).
pub fn count_irreducible_edges() -> (u32, u32) {
    let mut dom = [0xFFFFu16; NUM_BLOCKS];
    dom[0] = 1 << 0;

    let mut changed = true;
    while changed {
        changed = false;
        let mut b = 1usize;
        while b < NUM_BLOCKS {
            let mut new_dom = 0xFFFFu16;
            let mut p = 0usize;
            while p < NUM_BLOCKS {
                if (CFG_EDGES[p] & (1u16 << b)) != 0 {
                    new_dom &= dom[p];
                }
                p += 1;
            }
            new_dom |= 1u16 << b;
            if new_dom != dom[b] {
                dom[b] = new_dom;
                changed = true;
            }
            b += 1;
        }
    }

    // Count edges (u -> v) where v <= u and v does NOT dominate u (irreducible backward/cross edges),
    // and count total reachable blocks from entry block 0.
    let mut non_dom_cross = 0u32;
    let mut reachable = 0u32;
    let mut u = 0usize;
    while u < NUM_BLOCKS {
        if dom[u] != 0xFFFF {
            reachable += 1;
        }
        let mut v = 0usize;
        while v < NUM_BLOCKS {
            if (CFG_EDGES[u] & (1u16 << v)) != 0 {
                let v_dom_u = (dom[u] & (1u16 << v)) != 0;
                if v < u && !v_dom_u {
                    non_dom_cross += 1;
                }
            }
            v += 1;
        }
        u += 1;
    }
    (non_dom_cross, reachable)
}

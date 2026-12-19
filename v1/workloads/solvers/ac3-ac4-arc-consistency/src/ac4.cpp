#include "csp.hpp"

namespace csp {

struct SupportNode {
    uint16_t xi;
    uint8_t val_a;
    uint32_t next;
};

struct DelPair {
    uint16_t var;
    uint8_t val;
};

AcResult run_ac4(const CspNetwork& net) {
    AcResult res{};
    res.consistent = true;
    for (uint32_t i = 0; i < net.num_vars; ++i) {
        res.domains[i] = net.domains[i];
        if (res.domains[i] == 0ULL) {
            res.consistent = false;
            return res;
        }
    }

    // Dynamic heap-backed AC-4 tables via glorp_calloc (freed/reset by glorp_heap_reset)
    uint16_t* counter = static_cast<uint16_t*>(glorp_calloc(net.num_arcs * MAX_DOM, sizeof(uint16_t)));
    uint32_t* sup_head = static_cast<uint32_t*>(glorp_malloc(net.num_vars * MAX_DOM * sizeof(uint32_t)));
    for (uint32_t i = 0; i < net.num_vars * MAX_DOM; ++i) sup_head[i] = 0xFFFFFFFFu;

    const uint32_t max_nodes = net.num_arcs * net.dom_size * net.dom_size;
    SupportNode* nodes = static_cast<SupportNode*>(glorp_malloc(max_nodes * sizeof(SupportNode)));
    uint32_t node_cnt = 0;

    const uint32_t max_del = net.num_vars * MAX_DOM;
    DelPair* del_q = static_cast<DelPair*>(glorp_malloc(max_del * sizeof(DelPair)));
    uint32_t q_head = 0, q_tail = 0;

    // Phase 1: Initialize support counters and S[(xj, b)] linked lists
    for (uint32_t arc_idx = 0; arc_idx < net.num_arcs; ++arc_idx) {
        const Arc& arc = net.arcs[arc_idx];
        uint64_t di = res.domains[arc.xi];
        uint64_t dj = res.domains[arc.xj];

        uint64_t scan_i = di;
        while (scan_i != 0) {
            uint32_t a = static_cast<uint32_t>(__builtin_ctzll(scan_i));
            scan_i &= (scan_i - 1ULL);
            uint64_t sup = arc.compat[a] & dj;
            uint32_t cnt = static_cast<uint32_t>(__builtin_popcountll(sup));
            counter[arc_idx * MAX_DOM + a] = static_cast<uint16_t>(cnt);

            if (cnt == 0) {
                if ((res.domains[arc.xi] & (1ULL << a)) != 0ULL) {
                    res.domains[arc.xi] &= ~(1ULL << a);
                    res.deletions++;
                    del_q[q_tail++] = DelPair{arc.xi, static_cast<uint8_t>(a)};
                    if (res.domains[arc.xi] == 0ULL) {
                        res.consistent = false;
                        return res;
                    }
                }
            } else {
                uint64_t scan_j = sup;
                while (scan_j != 0) {
                    uint32_t b = static_cast<uint32_t>(__builtin_ctzll(scan_j));
                    scan_j &= (scan_j - 1ULL);
                    uint32_t slot = static_cast<uint32_t>(arc.xj) * MAX_DOM + b;
                    uint32_t idx = node_cnt++;
                    nodes[idx] = SupportNode{arc.xi, static_cast<uint8_t>(a), sup_head[slot]};
                    sup_head[slot] = idx;
                }
            }
        }
    }

    // Phase 2: Fine-grained deletion propagation
    // Build fast (xi, xj) -> arc_idx lookup table
    uint16_t* arc_map = static_cast<uint16_t*>(glorp_malloc(net.num_vars * net.num_vars * sizeof(uint16_t)));
    for (uint32_t i = 0; i < net.num_vars * net.num_vars; ++i) arc_map[i] = 0xFFFFu;
    for (uint32_t a = 0; a < net.num_arcs; ++a) {
        arc_map[net.arcs[a].xi * net.num_vars + net.arcs[a].xj] = static_cast<uint16_t>(a);
    }

    while (q_head < q_tail) {
        DelPair dp = del_q[q_head++];
        res.revisions++;
        uint32_t slot = static_cast<uint32_t>(dp.var) * MAX_DOM + dp.val;
        uint32_t cur = sup_head[slot];
        while (cur != 0xFFFFFFFFu) {
            const SupportNode& sn = nodes[cur];
            uint16_t a_idx = arc_map[sn.xi * net.num_vars + dp.var];
            if (a_idx != 0xFFFFu && (res.domains[sn.xi] & (1ULL << sn.val_a)) != 0ULL) {
                uint16_t& c = counter[a_idx * MAX_DOM + sn.val_a];
                if (c > 0) {
                    c--;
                    if (c == 0) {
                        res.domains[sn.xi] &= ~(1ULL << sn.val_a);
                        res.deletions++;
                        del_q[q_tail++] = DelPair{sn.xi, sn.val_a};
                        if (res.domains[sn.xi] == 0ULL) {
                            res.consistent = false;
                            return res;
                        }
                    }
                }
            }
            cur = sn.next;
        }
    }

    return res;
}

} // namespace csp

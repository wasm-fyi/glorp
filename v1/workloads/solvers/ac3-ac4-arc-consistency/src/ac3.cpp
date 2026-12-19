#include "csp.hpp"

namespace csp {

AcResult run_ac3(const CspNetwork& net) {
    AcResult res{};
    res.consistent = true;
    for (uint32_t i = 0; i < net.num_vars; ++i) {
        res.domains[i] = net.domains[i];
    }

    if (net.num_arcs == 0) {
        for (uint32_t i = 0; i < net.num_vars; ++i) {
            if (res.domains[i] == 0) {
                res.consistent = false;
                break;
            }
        }
        return res;
    }

    // Ring queue of arc indices
    constexpr uint32_t Q_CAP = MAX_ARCS * 2;
    uint16_t queue[Q_CAP]{};
    bool in_queue[MAX_ARCS]{};
    uint32_t head = 0, tail = 0;

    for (uint32_t a = 0; a < net.num_arcs; ++a) {
        queue[tail] = static_cast<uint16_t>(a);
        tail = (tail + 1) % Q_CAP;
        in_queue[a] = true;
    }

    while (head != tail) {
        uint16_t arc_idx = queue[head];
        head = (head + 1) % Q_CAP;
        in_queue[arc_idx] = false;
        res.revisions++;

        const Arc& arc = net.arcs[arc_idx];
        uint64_t di = res.domains[arc.xi];
        const uint64_t dj = res.domains[arc.xj];
        uint64_t new_di = di;

        uint64_t scan = di;
        while (scan != 0) {
            uint32_t a = static_cast<uint32_t>(__builtin_ctzll(scan));
            scan &= (scan - 1ULL);
            if ((arc.compat[a] & dj) == 0ULL) {
                new_di &= ~(1ULL << a);
                res.deletions++;
            }
        }

        if (new_di != di) {
            res.domains[arc.xi] = new_di;
            if (new_di == 0ULL) {
                res.consistent = false;
                return res;
            }
            // Re-enqueue all incoming arcs (xk, xi) where xk != xj
            uint16_t cur = net.in_head[arc.xi];
            while (cur != 0xFFFFu) {
                if (net.arcs[cur].xi != arc.xj && !in_queue[cur]) {
                    queue[tail] = cur;
                    tail = (tail + 1) % Q_CAP;
                    in_queue[cur] = true;
                }
                cur = net.in_next[cur];
            }
        }
    }

    return res;
}

} // namespace csp

#include "csp.hpp"
#include "xxhash.h"

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

using namespace csp;

static void build_nqueens_partial(CspNetwork& net, uint32_t n) {
    net.init(n, n);
    // Pin first two queens to break symmetry and trigger strong propagation
    net.domains[0] = (1ULL << 1);
    net.domains[1] = (1ULL << 3);
    net.domains[2] &= ~(1ULL << 0);
    for (uint16_t i = 0; i < n; ++i) {
        for (uint16_t j = i + 1; j < n; ++j) {
            uint32_t diff = j - i;
            net.add_binary_constraint(i, j, [diff](uint32_t a, uint32_t b) {
                if (a == b) return false;
                uint32_t da = (a > b) ? (a - b) : (b - a);
                return da != diff;
            });
        }
    }
}

static void build_latin_ineq(CspNetwork& net, uint32_t n) {
    net.init(n * n, n);
    // Row and column all-different
    for (uint32_t r = 0; r < n; ++r) {
        for (uint32_t c1 = 0; c1 < n; ++c1) {
            for (uint32_t c2 = c1 + 1; c2 < n; ++c2) {
                net.add_binary_constraint(r * n + c1, r * n + c2, [](uint32_t a, uint32_t b) { return a != b; });
                net.add_binary_constraint(c1 * n + r, c2 * n + r, [](uint32_t a, uint32_t b) { return a != b; });
            }
        }
    }
    // Inequality chain along main diagonal and borders
    for (uint32_t i = 0; i + 1 < n; ++i) {
        net.add_binary_constraint(i * n + i, (i + 1) * n + (i + 1), [](uint32_t a, uint32_t b) { return a < b; });
    }
    net.add_binary_constraint(0, 1, [](uint32_t a, uint32_t b) { return a + 1 < b; });
    net.domains[n * n - 1] = (1ULL << 0);
}

static void build_graph_coloring(CspNetwork& net, uint32_t k_colors, bool force_unsat) {
    // 11-vertex Mycielski-4 (Grotzsch graph: triangle-free, chromatic number = 4)
    static constexpr uint8_t edges[][2] = {
        {0,1},{1,2},{2,3},{3,4},{4,0},
        {5,1},{5,4},{6,0},{6,2},{7,1},{7,3},{8,2},{8,4},{9,3},{9,0},
        {10,5},{10,6},{10,7},{10,8},{10,9}
    };
    net.init(11, k_colors);
    if (force_unsat) {
        net.domains[0] = (1ULL << 0);
        net.domains[1] = (1ULL << 1);
        net.domains[2] = (1ULL << 0);
        net.domains[3] = (1ULL << 1);
    } else {
        net.domains[0] = (1ULL << 0);
        net.domains[10] = (1ULL << 3);
    }
    for (const auto& e : edges) {
        net.add_binary_constraint(e[0], e[1], [](uint32_t a, uint32_t b) { return a != b; });
    }
}

static void build_random_csp(CspNetwork& net, uint32_t n_vars, uint32_t dom, uint64_t seed) {
    net.init(n_vars, dom);
    uint64_t s = seed;
    for (uint16_t i = 0; i < n_vars; ++i) {
        for (uint16_t j = i + 1; j < n_vars; ++j) {
            if ((glorp_splitmix64(&s) % 100ULL) < 38ULL) {
                uint64_t cseed = glorp_splitmix64(&s);
                net.add_binary_constraint(i, j, [cseed, dom](uint32_t a, uint32_t b) {
                    uint64_t h = cseed ^ (static_cast<uint64_t>(a) * 0x9e3779b97f4a7c15ULL + b);
                    h = (h ^ (h >> 30)) * 0xbf58476d1ce4e5b9ULL;
                    return (h % 100ULL) < 62ULL && (a + b) != (dom - 1);
                });
            }
        }
    }
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    CspNetwork* net = new CspNetwork();
    uint64_t acc[64]{};
    uint32_t acc_len = 0;

    for (uint32_t idx = 0; idx < 8; ++idx) {
        switch (idx) {
            case 0: build_nqueens_partial(*net, 8); break;
            case 1: build_nqueens_partial(*net, 12); break;
            case 2: build_latin_ineq(*net, 5); break;
            case 3: build_latin_ineq(*net, 6); break;
            case 4: build_graph_coloring(*net, 4, false); break;
            case 5: build_graph_coloring(*net, 3, true); break;
            case 6: build_random_csp(*net, 18, 12, 0xAC30AC4000000001ULL); break;
            default: build_random_csp(*net, 20, 14, 0xAC30AC4000000002ULL); break;
        }

        AcResult r3 = run_ac3(*net);
        AcResult r4 = run_ac4(*net);

        // Cross-oracle invariant: AC-3 and AC-4 must compute the exact same arc-consistent closure!
        uint64_t mismatch = (r3.consistent != r4.consistent) ? 1ULL : 0ULL;
        uint64_t dom_xor = 0;
        for (uint32_t v = 0; v < net->num_vars; ++v) {
            if (r3.consistent && r4.consistent && r3.domains[v] != r4.domains[v]) {
                mismatch++;
            }
            dom_xor = (dom_xor * 1315423911ULL) ^ r3.domains[v];
        }

        if (mismatch != 0) __builtin_trap();
        acc[acc_len++] = (static_cast<uint64_t>(r3.consistent ? 1 : 0) << 63) ^
                         (mismatch << 48) ^
                         (static_cast<uint64_t>(r3.deletions) << 24) ^
                         static_cast<uint64_t>(r4.deletions);
        acc[acc_len++] = dom_xor ^ (static_cast<uint64_t>(r3.revisions) << 32) ^ r4.revisions;
    }

    return XXH64(acc, acc_len * sizeof(uint64_t), 0xAC34AC3400000001ULL);
}

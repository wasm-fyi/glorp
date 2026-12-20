#include "bitboard.hpp"
#include "solver.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>
#include <stddef.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }

namespace {

inline uint64_t fnv1a64(uint64_t h, uint64_t v) {
    h ^= v;
    h *= 1099511628211ULL;
    return h;
}

// Curated midgame 7x6 Connect-4 benchmark suite (14..22 plies played, exact & fast).
constexpr const char* kPositions[] = {
    "4444443332225551",
    "44335522661177",
    "43434352525261",
    "44433355522211",
    "43254325432516",
    "44443333555221",
    "34434343525216",
    "44553322664117",
    "43543543521627",
    "44444333552216",
    "45345345326127",
    "44354435262617",
};

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    c4::Solver solver;
    solver.init();

    uint64_t digest = 14695981039346656037ULL;
    constexpr int num_pos = sizeof(kPositions) / sizeof(kPositions[0]);

    for (int i = 0; i < num_pos; ++i) {
        c4::Position pos;
        unsigned int played = pos.play_seq(kPositions[i]);
        digest = fnv1a64(digest, uint64_t(played));

        // Exact strong solve
        c4::SolveResult strong = solver.solve(pos, false);
        // Mirror symmetry check: mirrored board must have exact same score!
        c4::Position mir = pos.mirrored();
        c4::SolveResult mir_res = solver.solve(mir, false);
        if (strong.score != mir_res.score) {
            return 0xDEAD0000ULL | uint64_t(i);
        }

        // Weak WDL solve check
        c4::SolveResult weak = solver.solve(pos, true);
        if ((strong.score > 0 && weak.score <= 0) ||
            (strong.score < 0 && weak.score >= 0) ||
            (strong.score == 0 && weak.score != 0)) {
            return 0xDEAD1000ULL | uint64_t(i);
        }

        uint64_t pack[4] = {
            pos.key3(),
            uint64_t(int64_t(strong.score)),
            uint64_t(strong.best_col),
            strong.nodes,
        };
        uint64_t xh = XXH64(pack, sizeof(pack), uint64_t(i) + 0xC42026ULL);
        digest = fnv1a64(digest, xh);
    }

    digest = fnv1a64(digest, solver.total_nodes());
    digest = fnv1a64(digest, solver.tt_stores());
    return digest;
}

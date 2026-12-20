#include "glorp_shim.h"
#include "xxhash.h"
#include "instances.hpp"
#include "lk_solver.hpp"

void *operator new(size_t size) { return glorp_malloc(size); }
void *operator new[](size_t size) { return glorp_malloc(size); }
void operator delete(void *ptr) noexcept { glorp_free(ptr); }
void operator delete[](void *ptr) noexcept { glorp_free(ptr); }
void operator delete(void *ptr, size_t) noexcept { glorp_free(ptr); }
void operator delete[](void *ptr, size_t) noexcept { glorp_free(ptr); }

namespace {

static uint64_t hash_lk_stats(uint64_t h, const tsp::TSPInstance &inst, const tsp::LKSolveStats &st) {
    uint64_t summary[5] = {
        static_cast<uint64_t>(inst.n),
        static_cast<uint64_t>(st.init_cost),
        static_cast<uint64_t>(st.best_cost),
        static_cast<uint64_t>(st.hk_lower_bound),
        static_cast<uint64_t>(st.improving_moves)
    };
    h ^= XXH64(summary, sizeof(summary), h);
    h = glorp_fnv1a64_u64(h, XXH64(st.best_tour, static_cast<size_t>(inst.n) * sizeof(int32_t), 0x517cc1b727220a95ULL));
    return h;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();
    tsp::TSPInstance *inst = new tsp::TSPInstance{};
    tsp::LKSolveStats *st = new tsp::LKSolveStats{};

    // 1. Self-check KAT: 8x8 regular grid (64 cities, optimal = 6400)
    {
        tsp::build_grid_8x8(*inst);
        *st = tsp::solve_lin_kernighan(*inst, 12, 0x1122334455667788ULL);
        if (st->best_cost != 6400) {
            return 0xDEAD0001ULL;
        }
        h = hash_lk_stats(h, *inst, *st);
    }

    // 2. Clustered TSPLIB-style 128 cities
    {
        tsp::build_clustered_instance(*inst, 128, 8, 0xA5A5F0F012345678ULL);
        *st = tsp::solve_lin_kernighan(*inst, 16, 0x2233445566778899ULL);
        if (st->best_cost <= 0 || st->best_cost > st->init_cost ||
            st->best_cost * 100 > st->hk_lower_bound * 112) {
            return 0xDEAD0002ULL;
        }
        h = hash_lk_stats(h, *inst, *st);
    }

    // 3. Uniform Euclidean 180 cities
    {
        tsp::build_uniform_instance(*inst, 180, 0x9988776655443322ULL);
        *st = tsp::solve_lin_kernighan(*inst, 14, 0x33445566778899AAULL);
        if (st->best_cost <= 0 || st->best_cost > st->init_cost ||
            st->best_cost * 100 > st->hk_lower_bound * 112) {
            return 0xDEAD0003ULL;
        }
        h = hash_lk_stats(h, *inst, *st);
    }

    // 4. Dual concentric ring + spokes 144 cities
    {
        tsp::build_ring_hubs_instance(*inst, 144, 0xCAFEBABEDEADBEEFULL);
        *st = tsp::solve_lin_kernighan(*inst, 14, 0x445566778899AABBULL);
        if (st->best_cost <= 0 || st->best_cost > st->init_cost ||
            st->best_cost * 100 > st->hk_lower_bound * 112) {
            return 0xDEAD0004ULL;
        }
        h = hash_lk_stats(h, *inst, *st);
    }

    return h;
}

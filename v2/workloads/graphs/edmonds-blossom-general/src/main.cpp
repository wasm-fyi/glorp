#include <stdint.h>
#include "arena.hpp"
#include "graph.hpp"
#include "blossom.hpp"

extern "C" {
#include "xxhash.h"
}

void* operator new(size_t n) { return glorp_malloc(n); }
void* operator new[](size_t n) { return glorp_malloc(n); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

namespace {

static uint64_t hash_result(uint64_t acc, int32_t case_id, const CsrGraph& g, const BlossomResult& r) {
    uint64_t summary[11] = {
        static_cast<uint64_t>(case_id),
        static_cast<uint64_t>(g.num_vertices),
        static_cast<uint64_t>(g.num_edges),
        static_cast<uint64_t>(r.matching_size),
        r.augmentations,
        r.blossoms_contracted,
        r.nested_contractions,
        static_cast<uint64_t>(r.ge_d_count),
        static_cast<uint64_t>(r.ge_a_count),
        static_cast<uint64_t>(r.ge_c_count),
        static_cast<uint64_t>(r.odd_components),
    };
    uint64_t h1 = XXH64(summary, sizeof(summary), acc);
    uint64_t h2 = XXH64(r.match, static_cast<size_t>(g.num_vertices) * sizeof(int32_t), h1);
    return h2;
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    uint64_t checksum = 0x517cc1b727220a95ULL;
    BlossomSolver solver;

    // Case 0: Canonical Petersen graph GP(5, 2) — 10 vertices, must have exact perfect matching |M|=5
    {
        CsrGraph g = gen_petersen_10();
        BlossomResult r = solver.solve(g, false);
        if (!r.certificate_valid || r.matching_size != 5) return 0xDEAD000000000000ULL;
        checksum = hash_result(checksum, 0, g, r);
    }

    // Case 1: Adversarial Nested Blossom Tower (L=5, 36 towers -> 972 vertices, zero warm-start!)
    {
        CsrGraph g = gen_nested_blossom_tower(36, 5, 0x1111222233334444ULL);
        BlossomResult r = solver.solve(g, false);
        if (!r.certificate_valid) return 0xDEAD000000000001ULL;
        checksum = hash_result(checksum, 1, g, r);
    }

    // Case 2: Deeper Nested Blossom Tower (L=7, 24 towers -> 1224 vertices, zero warm-start!)
    {
        CsrGraph g = gen_nested_blossom_tower(24, 7, 0x5555666677778888ULL);
        BlossomResult r = solver.solve(g, false);
        if (!r.certificate_valid) return 0xDEAD000000000002ULL;
        checksum = hash_result(checksum, 2, g, r);
    }

    // Case 3: Generalized Petersen Chain GP(7, 2) x 60 blocks (900 vertices, zero warm-start)
    {
        CsrGraph g = gen_petersen_chain(60, 7, 2, 0x9999aaaabbbbccccULL);
        BlossomResult r = solver.solve(g, false);
        if (!r.certificate_valid) return 0xDEAD000000000003ULL;
        checksum = hash_result(checksum, 3, g, r);
    }

    // Case 4: Generalized Petersen Chain GP(9, 2) x 64 blocks (1216 vertices, Karp-Sipser warm-start)
    {
        CsrGraph g = gen_petersen_chain(64, 9, 2, 0xddddeeeeffff0001ULL);
        BlossomResult r = solver.solve(g, true);
        if (!r.certificate_valid) return 0xDEAD000000000004ULL;
        checksum = hash_result(checksum, 4, g, r);
    }

    // Case 5: Triangulated Planar Mesh with Holes (32x36 = 1152 vertices, zero warm-start)
    {
        CsrGraph g = gen_triangulated_mesh_with_holes(32, 36, 0x2468ace013579bdfULL);
        BlossomResult r = solver.solve(g, false);
        if (!r.certificate_valid) return 0xDEAD000000000005ULL;
        checksum = hash_result(checksum, 5, g, r);
    }

    // Case 6: Larger Triangulated Planar Mesh with Holes (40x40 = 1600 vertices, zero warm-start)
    {
        CsrGraph g = gen_triangulated_mesh_with_holes(40, 40, 0xfedcba9876543210ULL);
        BlossomResult r = solver.solve(g, false);
        if (!r.certificate_valid) return 0xDEAD000000000006ULL;
        checksum = hash_result(checksum, 6, g, r);
    }

    // Case 7: Sparse Erdos-Renyi near matching phase transition (n=1400, avg_deg=2.6)
    {
        CsrGraph g = gen_erdos_renyi_critical(1400, 26, 0x0123456789abcdefULL);
        BlossomResult r = solver.solve(g, false);
        if (!r.certificate_valid) return 0xDEAD000000000007ULL;
        checksum = hash_result(checksum, 7, g, r);
    }

    // Case 8: Erdos-Renyi denser non-bipartite random graph (n=1500, avg_deg=4.8)
    {
        CsrGraph g = gen_erdos_renyi_critical(1500, 48, 0xa5a5a5a55a5a5a5aULL);
        BlossomResult r = solver.solve(g, false);
        if (!r.certificate_valid) return 0xDEAD000000000008ULL;
        checksum = hash_result(checksum, 8, g, r);
    }

    // Case 9: Odd-Clique Ring K_9 x 120 cliques (1080 vertices, heavy odd-clique blossoms)
    {
        CsrGraph g = gen_odd_clique_ring(120, 9, 0x3141592653589793ULL);
        BlossomResult r = solver.solve(g, false);
        if (!r.certificate_valid) return 0xDEAD000000000009ULL;
        checksum = hash_result(checksum, 9, g, r);
    }

    // Case 10: Scale-Free Triadic Social Graph (n=1600, m=3)
    {
        CsrGraph g = gen_scale_free_triadic(1600, 3, 0x2718281828459045ULL);
        BlossomResult r = solver.solve(g, true);
        if (!r.certificate_valid) return 0xDEAD00000000000AULL;
        checksum = hash_result(checksum, 10, g, r);
    }

    // Case 11: Large Adversarial Nested Blossom Tower (L=7, 48 towers -> 2448 vertices, zero warm-start!)
    {
        CsrGraph g = gen_nested_blossom_tower(48, 7, 0xdeadbeef12345678ULL);
        BlossomResult r = solver.solve(g, false);
        if (!r.certificate_valid) return 0xDEAD00000000000BULL;
        checksum = hash_result(checksum, 11, g, r);
    }

    // Case 12: Large Sparse Critical Erdos-Renyi (n=2500, avg_deg=3.0, zero warm-start)
    {
        CsrGraph g = gen_erdos_renyi_critical(2500, 30, 0xfaceb00c87654321ULL);
        BlossomResult r = solver.solve(g, false);
        if (!r.certificate_valid) return 0xDEAD00000000000CULL;
        checksum = hash_result(checksum, 12, g, r);
    }

    return checksum;
}

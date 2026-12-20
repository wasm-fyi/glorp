#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "wl.hpp"

extern "C" __attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    XXH64_state_t *digest = XXH64_createState();
    XXH64_reset(digest, 0x574C43414E4F4E01ULL);

    // 1. C_6 vs 2*K_3: 1-WL MUST collide, 2-FWL MUST distinguish!
    wl::Graph *c6 = wl::build_cycle_graph(6);
    wl::Graph *k3x2 = wl::build_disjoint_triangles(2);
    wl::WL1Result wl1_c6 = wl::run_1wl(c6, 5);
    wl::WL1Result wl1_k3 = wl::run_1wl(k3x2, 5);
    if (wl1_c6.canonical_hash != wl1_k3.canonical_hash) {
        return 0xDEAD1001ULL;
    }
    wl::WL2Result wl2_c6 = wl::run_2fwl(c6, 3);
    wl::WL2Result wl2_k3 = wl::run_2fwl(k3x2, 3);
    if (wl2_c6.canonical_hash == wl2_k3.canonical_hash) {
        return 0xDEAD1002ULL;
    }

    // 2. Petersen vs C5 x K2 Prism: 1-WL MUST collide, 2-FWL MUST distinguish!
    wl::Graph *pet = wl::build_petersen();
    wl::Graph *prism = wl::build_prism_c5();
    wl::WL1Result wl1_pet = wl::run_1wl(pet, 5);
    wl::WL1Result wl1_prism = wl::run_1wl(prism, 5);
    if (wl1_pet.canonical_hash != wl1_prism.canonical_hash) {
        return 0xDEAD1003ULL;
    }
    wl::WL2Result wl2_pet = wl::run_2fwl(pet, 4);
    wl::WL2Result wl2_prism = wl::run_2fwl(prism, 4);
    if (wl2_pet.canonical_hash == wl2_prism.canonical_hash) {
        return 0xDEAD1004ULL;
    }

    // 3. Q_3 Hypercube vs Wagner M_4: 1-WL collides, 2-FWL distinguishes!
    wl::Graph *q3 = wl::build_hypercube_q3();
    wl::Graph *m4 = wl::build_wagner_m4();
    if (wl::run_1wl(q3, 4).canonical_hash != wl::run_1wl(m4, 4).canonical_hash) {
        return 0xDEAD1005ULL;
    }
    wl::WL2Result wl2_q3 = wl::run_2fwl(q3, 3);
    wl::WL2Result wl2_m4 = wl::run_2fwl(m4, 3);
    if (wl2_q3.canonical_hash == wl2_m4.canonical_hash) {
        return 0xDEAD1006ULL;
    }

    // 4. Permutation invariance for both 1-WL and 2-FWL on Petersen & Circulant(24; 1, 5, 7)
    wl::Graph *pet_perm = wl::permute_graph(pet, 0xABCDEF1234567890ULL);
    wl::WL1Result wl1_pet_perm = wl::run_1wl(pet_perm, 5);
    wl::WL2Result wl2_pet_perm = wl::run_2fwl(pet_perm, 4);
    if (wl1_pet_perm.canonical_hash != wl1_pet.canonical_hash ||
        wl2_pet_perm.canonical_hash != wl2_pet.canonical_hash) {
        return 0xDEAD1007ULL;
    }

    int32_t steps[3] = {1, 5, 7};
    wl::Graph *circ = wl::build_regular_circulant(24, steps, 3);
    wl::Graph *circ_perm = wl::permute_graph(circ, 0x9988776655443322ULL);
    wl::WL2Result wl2_circ = wl::run_2fwl(circ, 3);
    wl::WL2Result wl2_circ_perm = wl::run_2fwl(circ_perm, 3);
    if (wl2_circ.canonical_hash != wl2_circ_perm.canonical_hash) {
        return 0xDEAD1008ULL;
    }

    XXH64_update(digest, &wl2_c6.canonical_hash, sizeof(uint64_t));
    XXH64_update(digest, &wl2_k3.canonical_hash, sizeof(uint64_t));
    XXH64_update(digest, &wl2_pet.canonical_hash, sizeof(uint64_t));
    XXH64_update(digest, &wl2_prism.canonical_hash, sizeof(uint64_t));
    XXH64_update(digest, &wl2_q3.canonical_hash, sizeof(uint64_t));
    XXH64_update(digest, &wl2_m4.canonical_hash, sizeof(uint64_t));
    XXH64_update(digest, &wl2_circ.canonical_hash, sizeof(uint64_t));

    // 5. Labeled structural graph corpus: 1-WL kernel matrix + permutation invariance + 2-FWL
    constexpr int32_t NUM_GRAPHS = 8;
    wl::Graph *corpus[NUM_GRAPHS];
    wl::WL1Result wl1_res[NUM_GRAPHS];

    for (int32_t i = 0; i < NUM_GRAPHS; i++) {
        int32_t n = 32 + (i % 4) * 16; // 32, 48, 64, 80
        int32_t avg_deg = 4 + (i / 4) * 2;
        uint64_t seed = 0x574C475241504800ULL + (uint64_t)i * 0x9E3779B97F4A7C15ULL;
        corpus[i] = wl::build_random_graph(n, avg_deg, seed);
        wl1_res[i] = wl::run_1wl(corpus[i], 6);

        // Verify permutation invariance of 1-WL canonical hash & kernel self-dot
        wl::Graph *perm = wl::permute_graph(corpus[i], seed ^ 0xCAFEBABE12345678ULL);
        wl::WL1Result wl1_p = wl::run_1wl(perm, 6);
        if (wl1_p.canonical_hash != wl1_res[i].canonical_hash) {
            return 0xDEAD2000ULL | (uint64_t)i;
        }
        uint64_t k_self = wl::wl1_kernel_dot(wl1_res[i], wl1_res[i]);
        uint64_t k_iso = wl::wl1_kernel_dot(wl1_res[i], wl1_p);
        if (k_self == 0 || k_self != k_iso) {
            return 0xDEAD2100ULL | (uint64_t)i;
        }

        XXH64_update(digest, &wl1_res[i].canonical_hash, sizeof(uint64_t));
        XXH64_update(digest, &wl1_res[i].num_classes, sizeof(int32_t));
    }

    // Compute full pairwise 1-WL subtree kernel Gram matrix
    for (int32_t i = 0; i < NUM_GRAPHS; i++) {
        for (int32_t j = i; j < NUM_GRAPHS; j++) {
            uint64_t k_ij = wl::wl1_kernel_dot(wl1_res[i], wl1_res[j]);
            XXH64_update(digest, &k_ij, sizeof(uint64_t));
        }
    }

    // Run 2-FWL on smaller labeled graphs (n = 24, 28) + permutation invariance
    for (int32_t s = 0; s < 2; s++) {
        int32_t n = 24 + s * 4;
        uint64_t seed = 0x3246574C00000001ULL + (uint64_t)s;
        wl::Graph *g = wl::build_random_graph(n, 5, seed);
        wl::Graph *gp = wl::permute_graph(g, seed ^ 0xFACEFEEDULL);
        wl::WL2Result r1 = wl::run_2fwl(g, 3);
        wl::WL2Result r2 = wl::run_2fwl(gp, 3);
        if (r1.canonical_hash != r2.canonical_hash) {
            return 0xDEAD3000ULL | (uint64_t)s;
        }
        XXH64_update(digest, &r1.canonical_hash, sizeof(uint64_t));
        XXH64_update(digest, &r1.num_pair_classes, sizeof(int32_t));
    }

    return XXH64_digest(digest);
}

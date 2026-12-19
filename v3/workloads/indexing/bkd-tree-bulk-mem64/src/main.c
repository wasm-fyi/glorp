#include "bkd_tree.h"
#include "glorp_shim.h"
#include "xxhash.h"

#include <stdint.h>

static inline float u64_to_unit(uint64_t v) {
    return (float)(v & 0xFFFFFFULL) * (1.0f / 16777216.0f);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    BkdForest *forest = (BkdForest *)glorp_malloc(sizeof(BkdForest));
    bkd_init(forest);

    // 16 cluster centroids in 4D space
    float centers[16][4];
    uint64_t rng = 0x20261218BEEFCAFEULL;
    for (int c = 0; c < 16; c++) {
        for (int d = 0; d < 4; d++) {
            centers[c][d] = 10.0f + 80.0f * u64_to_unit(glorp_splitmix64(&rng));
        }
    }

    // 1. Dynamic insertion of 14,000 points with interleaved deletions
    for (uint64_t i = 1; i <= 14000u; i++) {
        BkdPoint pt;
        int cid = (int)(i & 15u);
        for (int d = 0; d < 4; d++) {
            float jitter = (u64_to_unit(glorp_splitmix64(&rng)) - 0.5f) * 18.0f;
            pt.coords[d] = centers[cid][d] + jitter;
        }
        pt.id = i;
        bkd_insert(forest, &pt);

        if (i > 1200u && (i % 11u == 0u)) {
            uint64_t del_id = (glorp_splitmix64(&rng) % (i - 100u)) + 1u;
            bkd_delete(forest, del_id);
        }
    }

    uint64_t digest = glorp_fnv1a64_init();
    digest = glorp_fnv1a64_u64(digest, (uint64_t)forest->live_count);
    digest = glorp_fnv1a64_u64(digest, forest->merge_count);

    for (size_t lvl = 0; lvl < BKD_MAX_LEVELS; lvl++) {
        if (forest->levels[lvl].active) {
            digest = glorp_fnv1a64_u64(digest, (lvl << 32) | (uint64_t)forest->levels[lvl].num_points);
        }
    }

    // 2. Orthogonal 4D range queries
    uint64_t range_ids[256];
    uint64_t total_range_hits = 0;
    for (int q = 0; q < 320; q++) {
        int cid = q & 15;
        float qmin[4], qmax[4];
        for (int d = 0; d < 4; d++) {
            float c = centers[cid][d] + (u64_to_unit(glorp_splitmix64(&rng)) - 0.5f) * 6.0f;
            float half = 3.5f + 2.5f * u64_to_unit(glorp_splitmix64(&rng));
            qmin[d] = c - half;
            qmax[d] = c + half;
        }
        size_t hits = bkd_range_query(forest, qmin, qmax, range_ids, 256);
        total_range_hits += (uint64_t)hits;
        size_t n_hash = hits < 256 ? hits : 256;
        // Order-independent xor+sum accumulator since tree order depends on merges
        uint64_t xsum = 0, ssum = 0;
        for (size_t k = 0; k < n_hash; k++) {
            uint64_t h = XXH64(&range_ids[k], sizeof(uint64_t), 0x1234ULL);
            xsum ^= h;
            ssum += range_ids[k];
        }
        digest = glorp_fnv1a64_u64(digest, (uint64_t)hits ^ xsum ^ ssum);
    }
    digest = glorp_fnv1a64_u64(digest, total_range_hits);

    // 3. Spatial 8-NN queries
    BkdNeighbor knn[8];
    for (int q = 0; q < 160; q++) {
        float qp[4];
        int cid = (q * 5) & 15;
        for (int d = 0; d < 4; d++) {
            qp[d] = centers[cid][d] + (u64_to_unit(glorp_splitmix64(&rng)) - 0.5f) * 14.0f;
        }
        size_t got = bkd_knn_query(forest, qp, 8, knn);
        digest = glorp_fnv1a64_u64(digest, (uint64_t)got);
        uint64_t kh = (uint64_t)XXH64(knn, got * sizeof(BkdNeighbor), 0x9988ULL);
        digest = glorp_fnv1a64_u64(digest, kh);
    }

    return digest;
}

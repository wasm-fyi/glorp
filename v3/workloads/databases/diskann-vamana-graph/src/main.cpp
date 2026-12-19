#include "glorp_shim.h"
#include "vamana.hpp"
#include "vector_slab.hpp"
#include "xxhash.h"
#include <stdint.h>

// Extended-const global table offsets exercised at module instantiation time
static constexpr uint32_t INITIAL_VECTORS = 640;
static constexpr uint32_t INSERT_BATCH    = 32;
static constexpr uint32_t DELETE_BATCH    = 32;
static constexpr uint32_t TOTAL_CAPACITY  = INITIAL_VECTORS + INSERT_BATCH;

// Freestanding wasm64 compiler-rt helper for 128-bit multiplication (used by overflow checks)
extern "C" unsigned __int128 __multi3(unsigned __int128 a, unsigned __int128 b) {
    uint64_t al = static_cast<uint64_t>(a);
    uint64_t ah = static_cast<uint64_t>(a >> 64);
    uint64_t bl = static_cast<uint64_t>(b);
    uint64_t bh = static_cast<uint64_t>(b >> 64);
    uint64_t a0 = al & 0xFFFFFFFFULL, a1 = al >> 32;
    uint64_t b0 = bl & 0xFFFFFFFFULL, b1 = bl >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    uint64_t mid = (p00 >> 32) + (p01 & 0xFFFFFFFFULL) + (p10 & 0xFFFFFFFFULL);
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32) + al * bh + ah * bl;
    return (static_cast<unsigned __int128>(hi) << 64) | lo;
}

extern "C" __attribute__((export_name("benchmark"))) uint64_t benchmark(void) {
    glorp_heap_reset();

    diskann::VectorSlab slab;
    slab.init(TOTAL_CAPACITY);
    slab.generate_clustered_corpus(INITIAL_VECTORS, 0xD15CA44020260001ULL);

    diskann::VamanaIndex index;
    index.init(&slab, TOTAL_CAPACITY);

    // Phase 1: Two-pass Vamana construction (alpha1 = 1.0, alpha2 = 1.25 exact dyadic)
    index.build_two_pass(0x9E3779B97F4A7C15ULL, 1.0f, 1.25f);
    uint64_t h_graph1 = index.hash_and_validate_graph();

    // Phase 2: Query batch + exact brute-force Recall@10 + SQ8 relaxed-SIMD reranking
    diskann::RecallReport rep1 = index.evaluate_queries(48, 0x51A10001BEEFCAFEULL);

    // Ensure Recall@10 is genuinely high (>= 85% of 480 top-10 slots)
    if (rep1.hits_at_k < 408) __builtin_trap();

    // Phase 3: FreshDiskANN delete consolidation (32 nodes) + 2-hop RobustPrune repair
    uint32_t del_ids[DELETE_BATCH];
    for (uint32_t i = 0; i < DELETE_BATCH; i++) {
        del_ids[i] = i * 19 + 5;
    }
    uint32_t repaired = index.consolidate_deletes(del_ids, DELETE_BATCH, 1.25f);

    // Phase 4: Dynamic online insertion of 32 fresh vectors into consolidated graph
    float centers[diskann::NUM_CLUSTERS * diskann::VEC_DIM];
    uint64_t ins_rng = 0xFACEB00C12349876ULL;
    for (uint32_t i = 0; i < diskann::NUM_CLUSTERS * diskann::VEC_DIM; i++) {
        int32_t h = static_cast<int32_t>(glorp_splitmix64(&ins_rng) % 23u) - 11;
        centers[i] = (h == 0) ? 0.0f : (static_cast<float>(h) * 0.5f);
    }
    for (uint32_t i = 0; i < INSERT_BATCH; i++) {
        uint32_t new_id = slab.count++;
        uint32_t cid = static_cast<uint32_t>(glorp_splitmix64(&ins_rng) % diskann::NUM_CLUSTERS);
        slab.set_vector_from_seed(new_id, cid, centers, &ins_rng);
        index.insert_node(new_id, 1.25f);
    }

    uint64_t h_graph2 = index.hash_and_validate_graph();
    diskann::RecallReport rep2 = index.evaluate_queries(32, 0x51A10002FEEDF00DULL);
    if (rep2.hits_at_k < 260) __builtin_trap();

    // Aggregate all deterministic artifacts with vendored XXH64
    uint64_t summary[12] = {
        h_graph1,
        h_graph2,
        static_cast<uint64_t>(index.medoid),
        static_cast<uint64_t>(repaired),
        static_cast<uint64_t>(rep1.hits_at_k),
        static_cast<uint64_t>(rep1.total_hops),
        static_cast<uint64_t>(rep1.total_dist_comps),
        static_cast<uint64_t>(rep1.sq8_score_acc),
        static_cast<uint64_t>(rep2.hits_at_k),
        static_cast<uint64_t>(rep2.total_hops),
        static_cast<uint64_t>(rep2.total_dist_comps),
        static_cast<uint64_t>(rep2.sq8_score_acc),
    };
    uint64_t h = XXH64(summary, sizeof(summary), 0x20260303ULL);
    h = XXH64(slab.bbox_min, diskann::VEC_DIM * sizeof(float), h);
    h = XXH64(slab.bbox_max, diskann::VEC_DIM * sizeof(float), h);
    return h;
}

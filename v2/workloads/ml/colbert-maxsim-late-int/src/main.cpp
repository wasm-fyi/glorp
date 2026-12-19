#include "colbert.hpp"
#include "glorp_shim.h"
#define XXH_STATIC_LINKING_ONLY
#include "xxhash.h"
#include <math.h>
#include <string.h>

namespace {

void build_query_from_doc(
    colbert::ColbertIndex *idx,
    uint32_t target_doc_idx,
    float noise_amp,
    uint64_t seed
) {
    using namespace colbert;
    decompress_doc_simd(idx, idx->docs[target_doc_idx], idx->doc_scratch);
    uint32_t nd = idx->docs[target_doc_idx].num_tokens;

    uint64_t rng = seed;
    for (uint32_t q = 0; q < QUERY_TOKENS; q++) {
        float *dst = &idx->query_buf[q * EMBED_DIM];
        if (q < 20u) {
            // Sample tokens directly from target doc + controlled perturbation
            uint32_t src_tok = (q * 3u) % nd;
            const float *src = &idx->doc_scratch[src_tok * EMBED_DIM];
            for (uint32_t d = 0; d < EMBED_DIM; d++) {
                uint64_t z = glorp_splitmix64(&rng);
                float n = static_cast<float>(static_cast<int16_t>(z >> 48)) / 32768.0f;
                dst[d] = src[d] + noise_amp * n;
            }
        } else {
            // [MASK] query augmentation tokens drawn near target doc's primary cluster
            uint32_t cid = idx->docs[target_doc_idx].centroid_ids[(q - 20u) % nd];
            const float *cent = &idx->centroids[cid * EMBED_DIM];
            for (uint32_t d = 0; d < EMBED_DIM; d++) {
                uint64_t z = glorp_splitmix64(&rng);
                float n = static_cast<float>(static_cast<int16_t>(z >> 48)) / 32768.0f;
                dst[d] = cent[d] + (noise_amp * 1.5f) * n;
            }
        }
        l2_normalize_simd(dst, EMBED_DIM);
    }
}

uint64_t verify_kat(colbert::ColbertIndex *idx) {
    using namespace colbert;

    // 1. Self-MaxSim of identical normalized document equals QUERY_TOKENS
    decompress_doc_simd(idx, idx->docs[5], idx->doc_scratch);
    memcpy(idx->query_buf, idx->doc_scratch, QUERY_TOKENS * EMBED_DIM * sizeof(float));
    float self_score = compute_maxsim_simd(
        idx->query_buf, QUERY_TOKENS,
        idx->doc_scratch, idx->docs[5].num_tokens,
        EMBED_DIM, idx->max_sims_out
    );
    if (fabsf(self_score - static_cast<float>(QUERY_TOKENS)) > 1e-3f) {
        return 0xDEAD0001ULL;
    }

    // 2. Document token permutation invariance
    auto *perm_doc = static_cast<float *>(glorp_malloc(MAX_DOC_TOKENS * EMBED_DIM * sizeof(float)));
    uint32_t nd = idx->docs[5].num_tokens;
    for (uint32_t t = 0; t < nd; t++) {
        uint32_t rev_t = nd - 1u - t;
        memcpy(&perm_doc[rev_t * EMBED_DIM], &idx->doc_scratch[t * EMBED_DIM], EMBED_DIM * sizeof(float));
    }
    float perm_score = compute_maxsim_simd(
        idx->query_buf, QUERY_TOKENS,
        perm_doc, nd,
        EMBED_DIM, nullptr
    );
    if (fabsf(perm_score - self_score) > 1e-4f) {
        return 0xDEAD0002ULL;
    }

    // 3. Target doc with low noise must rank #1
    build_query_from_doc(idx, 17u, 0.04f, 0xCAFE1234ULL);
    RankedResult top[TOP_K];
    rerank_query(idx, idx->query_buf, QUERY_TOKENS, top, TOP_K);
    if (top[0].doc_id != 17u) {
        return 0xDEAD0003ULL;
    }

    return 0ULL;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    using namespace colbert;
    ColbertIndex *idx = create_index(0xC01BE4700001ULL);

    uint64_t err = verify_kat(idx);
    if (err != 0ULL) return err;

    const uint32_t target_docs[3] = { 7u, 29u, 53u };
    const float noise_levels[3] = { 0.08f, 0.16f, 0.25f };
    const uint64_t seeds[3] = {
        0x9E3779B97F4A7C15ULL,
        0xBF58476D1CE4E5B9ULL,
        0x94D049BB133111EBULL
    };

    RankedResult ranked[TOP_K];
    XXH64_state_t xxh;
    XXH64_reset(&xxh, 0xC01BE47ULL);

    for (uint32_t q = 0; q < 3u; q++) {
        build_query_from_doc(idx, target_docs[q], noise_levels[q], seeds[q]);
        uint32_t k = rerank_query(idx, idx->query_buf, QUERY_TOKENS, ranked, TOP_K);
        XXH64_update(&xxh, &k, sizeof(k));

        for (uint32_t r = 0; r < k; r++) {
            XXH64_update(&xxh, &ranked[r].doc_id, sizeof(ranked[r].doc_id));
            float ms = ranked[r].maxsim_score * 10000.0f;
            float bt = ranked[r].best_token_sim * 10000.0f;
            int32_t q_ms = static_cast<int32_t>(ms >= 0.0f ? ms + 0.5f : ms - 0.5f);
            int32_t q_bt = static_cast<int32_t>(bt >= 0.0f ? bt + 0.5f : bt - 0.5f);
            XXH64_update(&xxh, &q_ms, sizeof(q_ms));
            XXH64_update(&xxh, &q_bt, sizeof(q_bt));
        }
    }

    return static_cast<uint64_t>(XXH64_digest(&xxh));
}

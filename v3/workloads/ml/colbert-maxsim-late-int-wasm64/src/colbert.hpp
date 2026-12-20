#pragma once

#include <stdint.h>
#include <stddef.h>

namespace colbert {

inline constexpr uint32_t EMBED_DIM = 128;
inline constexpr uint32_t QUERY_TOKENS = 32;
inline constexpr uint32_t NUM_CENTROIDS = 64;
inline constexpr uint32_t NUM_DOCS = 64;
inline constexpr uint32_t MAX_DOC_TOKENS = 96;
inline constexpr uint32_t TOP_K = 10;

struct CompressedDoc {
    uint32_t doc_id;
    uint32_t num_tokens;
    float residual_scale;
    uint16_t *centroid_ids;   // [num_tokens]
    uint8_t *packed_codes;    // [num_tokens * (EMBED_DIM / 4)] (2 bits per dim)
};

struct RankedResult {
    uint32_t doc_id;
    float maxsim_score;
    float best_token_sim;
};

struct ColbertIndex {
    float *centroids;         // [NUM_CENTROIDS * EMBED_DIM], L2-normalized
    CompressedDoc *docs;      // [NUM_DOCS]
    float *doc_scratch;       // [MAX_DOC_TOKENS * EMBED_DIM]
    float *query_buf;         // [QUERY_TOKENS * EMBED_DIM]
    float *max_sims_out;      // [QUERY_TOKENS]
};

void l2_normalize_simd(float *vec, uint32_t dim);

ColbertIndex *create_index(uint64_t seed);

void decompress_doc_simd(
    const ColbertIndex *idx,
    const CompressedDoc &doc,
    float *out_matrix
);

float compute_maxsim_simd(
    const float *query,
    uint32_t nq,
    const float *doc,
    uint32_t nd,
    uint32_t dim,
    float *per_query_max_out
);

uint32_t rerank_query(
    ColbertIndex *idx,
    const float *query,
    uint32_t nq,
    RankedResult *out_results,
    uint32_t top_k
);

} // namespace colbert

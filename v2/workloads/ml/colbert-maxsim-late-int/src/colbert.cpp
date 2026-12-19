#include "colbert.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace colbert {

static inline float hsum_f32x4(v128_t v) {
    v128_t shuf = wasm_i32x4_shuffle(v, v, 2, 3, 0, 1);
    v = wasm_f32x4_add(v, shuf);
    shuf = wasm_i32x4_shuffle(v, v, 1, 0, 3, 2);
    v = wasm_f32x4_add(v, shuf);
    return wasm_f32x4_extract_lane(v, 0);
}

void l2_normalize_simd(float *vec, uint32_t dim) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (uint32_t d = 0; d < dim; d += 4u) {
        v128_t v = wasm_v128_load(&vec[d]);
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(v, v));
    }
    float norm2 = hsum_f32x4(acc);
    float inv_norm = 1.0f / sqrtf(norm2 + 1e-12f);
    v128_t vscale = wasm_f32x4_splat(inv_norm);
    for (uint32_t d = 0; d < dim; d += 4u) {
        v128_t v = wasm_v128_load(&vec[d]);
        wasm_v128_store(&vec[d], wasm_f32x4_mul(v, vscale));
    }
}

ColbertIndex *create_index(uint64_t seed) {
    auto *idx = static_cast<ColbertIndex *>(glorp_calloc(1, sizeof(ColbertIndex)));
    idx->centroids = static_cast<float *>(glorp_calloc(NUM_CENTROIDS * EMBED_DIM, sizeof(float)));
    idx->docs = static_cast<CompressedDoc *>(glorp_calloc(NUM_DOCS, sizeof(CompressedDoc)));
    idx->doc_scratch = static_cast<float *>(glorp_calloc(MAX_DOC_TOKENS * EMBED_DIM, sizeof(float)));
    idx->query_buf = static_cast<float *>(glorp_calloc(QUERY_TOKENS * EMBED_DIM, sizeof(float)));
    idx->max_sims_out = static_cast<float *>(glorp_calloc(QUERY_TOKENS, sizeof(float)));

    uint64_t rng = seed;
    for (uint32_t c = 0; c < NUM_CENTROIDS; c++) {
        float *row = &idx->centroids[c * EMBED_DIM];
        for (uint32_t d = 0; d < EMBED_DIM; d++) {
            uint64_t z = glorp_splitmix64(&rng);
            int32_t s = static_cast<int32_t>(static_cast<int16_t>(z >> 48));
            row[d] = static_cast<float>(s) / 32768.0f;
        }
        // Inject structured semantic subspace energy per centroid cluster
        uint32_t band = (c % 8u) * 16u;
        for (uint32_t k = 0; k < 16u; k++) {
            row[band + k] += (k % 2u == 0u ? 0.55f : -0.45f);
        }
        l2_normalize_simd(row, EMBED_DIM);
    }

    const uint32_t bytes_per_tok = EMBED_DIM / 4u;
    for (uint32_t doc_i = 0; doc_i < NUM_DOCS; doc_i++) {
        CompressedDoc &doc = idx->docs[doc_i];
        doc.doc_id = doc_i;
        uint32_t ntok = 48u + ((doc_i * 11u + 7u) % 49u); // [48..96]
        doc.num_tokens = ntok;
        doc.residual_scale = 0.08f + 0.02f * static_cast<float>(doc_i & 3u);
        doc.centroid_ids = static_cast<uint16_t *>(glorp_calloc(ntok, sizeof(uint16_t)));
        doc.packed_codes = static_cast<uint8_t *>(glorp_calloc(ntok * bytes_per_tok, sizeof(uint8_t)));

        uint32_t primary_cluster = (doc_i * 3u) % NUM_CENTROIDS;
        for (uint32_t t = 0; t < ntok; t++) {
            uint64_t z = glorp_splitmix64(&rng);
            // Bias some tokens toward the document's primary topic cluster
            uint16_t cid = (t % 3u == 0u)
                ? static_cast<uint16_t>((primary_cluster + (t % 4u)) % NUM_CENTROIDS)
                : static_cast<uint16_t>(z % NUM_CENTROIDS);
            doc.centroid_ids[t] = cid;

            uint8_t *code_ptr = &doc.packed_codes[t * bytes_per_tok];
            for (uint32_t b = 0; b < bytes_per_tok; b++) {
                code_ptr[b] = static_cast<uint8_t>(glorp_splitmix64(&rng) & 0xFFu);
            }
        }
    }

    return idx;
}

void decompress_doc_simd(
    const ColbertIndex *idx,
    const CompressedDoc &doc,
    float *out_matrix
) {
    // ColBERTv2 2-bit residual codebook: {0 -> -1.5, 1 -> -0.5, 2 -> +0.5, 3 -> +1.5} * scale
    static constexpr float kBuckets[4] = { -1.5f, -0.5f, 0.5f, 1.5f };
    const uint32_t bytes_per_tok = EMBED_DIM / 4u;
    const float scale = doc.residual_scale;

    for (uint32_t t = 0; t < doc.num_tokens; t++) {
        const float *cent = &idx->centroids[doc.centroid_ids[t] * EMBED_DIM];
        const uint8_t *codes = &doc.packed_codes[t * bytes_per_tok];
        float *dst = &out_matrix[t * EMBED_DIM];

        for (uint32_t b = 0; b < bytes_per_tok; b++) {
            uint8_t byte_val = codes[b];
            v128_t res = wasm_f32x4_make(
                kBuckets[(byte_val >> 0) & 3u] * scale,
                kBuckets[(byte_val >> 2) & 3u] * scale,
                kBuckets[(byte_val >> 4) & 3u] * scale,
                kBuckets[(byte_val >> 6) & 3u] * scale
            );
            v128_t cvec = wasm_v128_load(&cent[b * 4u]);
            wasm_v128_store(&dst[b * 4u], wasm_f32x4_add(cvec, res));
        }
        l2_normalize_simd(dst, EMBED_DIM);
    }
}

float compute_maxsim_simd(
    const float *query,
    uint32_t nq,
    const float *doc,
    uint32_t nd,
    uint32_t dim,
    float *per_query_max_out
) {
    float total_maxsim = 0.0f;

    // 4-query-token tiled MaxSim pass to amortize document embedding loads
    uint32_t qi = 0;
    for (; qi + 3u < nq; qi += 4u) {
        const float *q0 = &query[(qi + 0u) * dim];
        const float *q1 = &query[(qi + 1u) * dim];
        const float *q2 = &query[(qi + 2u) * dim];
        const float *q3 = &query[(qi + 3u) * dim];

        float m0 = -1e9f;
        float m1 = -1e9f;
        float m2 = -1e9f;
        float m3 = -1e9f;

        for (uint32_t dj = 0; dj < nd; dj++) {
            const float *dptr = &doc[dj * dim];
            v128_t a0 = wasm_f32x4_splat(0.0f);
            v128_t a1 = wasm_f32x4_splat(0.0f);
            v128_t a2 = wasm_f32x4_splat(0.0f);
            v128_t a3 = wasm_f32x4_splat(0.0f);

            for (uint32_t k = 0; k < dim; k += 4u) {
                v128_t dv = wasm_v128_load(&dptr[k]);
                a0 = wasm_f32x4_add(a0, wasm_f32x4_mul(wasm_v128_load(&q0[k]), dv));
                a1 = wasm_f32x4_add(a1, wasm_f32x4_mul(wasm_v128_load(&q1[k]), dv));
                a2 = wasm_f32x4_add(a2, wasm_f32x4_mul(wasm_v128_load(&q2[k]), dv));
                a3 = wasm_f32x4_add(a3, wasm_f32x4_mul(wasm_v128_load(&q3[k]), dv));
            }

            float s0 = hsum_f32x4(a0);
            float s1 = hsum_f32x4(a1);
            float s2 = hsum_f32x4(a2);
            float s3 = hsum_f32x4(a3);

            if (s0 > m0) m0 = s0;
            if (s1 > m1) m1 = s1;
            if (s2 > m2) m2 = s2;
            if (s3 > m3) m3 = s3;
        }

        if (per_query_max_out) {
            per_query_max_out[qi + 0u] = m0;
            per_query_max_out[qi + 1u] = m1;
            per_query_max_out[qi + 2u] = m2;
            per_query_max_out[qi + 3u] = m3;
        }
        total_maxsim += m0 + m1 + m2 + m3;
    }

    for (; qi < nq; qi++) {
        const float *q0 = &query[qi * dim];
        float m0 = -1e9f;
        for (uint32_t dj = 0; dj < nd; dj++) {
            const float *dptr = &doc[dj * dim];
            v128_t a0 = wasm_f32x4_splat(0.0f);
            for (uint32_t k = 0; k < dim; k += 4u) {
                v128_t dv = wasm_v128_load(&dptr[k]);
                a0 = wasm_f32x4_add(a0, wasm_f32x4_mul(wasm_v128_load(&q0[k]), dv));
            }
            float s0 = hsum_f32x4(a0);
            if (s0 > m0) m0 = s0;
        }
        if (per_query_max_out) per_query_max_out[qi] = m0;
        total_maxsim += m0;
    }

    return total_maxsim;
}

uint32_t rerank_query(
    ColbertIndex *idx,
    const float *query,
    uint32_t nq,
    RankedResult *out_results,
    uint32_t top_k
) {
    RankedResult all[NUM_DOCS];

    for (uint32_t i = 0; i < NUM_DOCS; i++) {
        decompress_doc_simd(idx, idx->docs[i], idx->doc_scratch);
        float score = compute_maxsim_simd(
            query, nq,
            idx->doc_scratch, idx->docs[i].num_tokens,
            EMBED_DIM, idx->max_sims_out
        );
        float best_tok = idx->max_sims_out[0];
        for (uint32_t q = 1u; q < nq; q++) {
            if (idx->max_sims_out[q] > best_tok) best_tok = idx->max_sims_out[q];
        }
        all[i].doc_id = idx->docs[i].doc_id;
        all[i].maxsim_score = score;
        all[i].best_token_sim = best_tok;
    }

    // Insertion sort descending by score, tie-breaking by smaller doc_id
    for (uint32_t i = 1u; i < NUM_DOCS; i++) {
        RankedResult key = all[i];
        int32_t j = static_cast<int32_t>(i) - 1;
        while (j >= 0 && (all[j].maxsim_score < key.maxsim_score ||
               (all[j].maxsim_score == key.maxsim_score && all[j].doc_id > key.doc_id))) {
            all[j + 1] = all[j];
            j--;
        }
        all[j + 1] = key;
    }

    uint32_t k = top_k < NUM_DOCS ? top_k : NUM_DOCS;
    for (uint32_t i = 0; i < k; i++) {
        out_results[i] = all[i];
    }
    return k;
}

} // namespace colbert

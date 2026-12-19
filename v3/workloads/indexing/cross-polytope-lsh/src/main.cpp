#include "lsh.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

#include <math.h>
#include <stdint.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

using namespace glorp_lsh;

static inline float rand_normal_approx(uint64_t *rng) {
    // Sum of 4 uniforms shifted to ~N(0, 1/3)
    uint64_t r1 = glorp_splitmix64(rng);
    uint64_t r2 = glorp_splitmix64(rng);
    float u0 = (float)(r1 & 0xFFFFu) * (1.0f / 65536.0f);
    float u1 = (float)((r1 >> 16) & 0xFFFFu) * (1.0f / 65536.0f);
    float u2 = (float)(r2 & 0xFFFFu) * (1.0f / 65536.0f);
    float u3 = (float)((r2 >> 16) & 0xFFFFu) * (1.0f / 65536.0f);
    return (u0 + u1 + u2 + u3 - 2.0f);
}

static void normalize_vec(float *v, int dim) {
    float n2 = dot_product_relaxed_simd(v, v, dim);
    float inv = 1.0f / sqrtf(n2 > 1e-12f ? n2 : 1e-12f);
    for (int i = 0; i < dim; i++) v[i] *= inv;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    const uint32_t N = 3072u;
    const uint32_t NUM_CLUSTERS = 32u;
    uint64_t rng = 0x2026121846414C43ULL;

    float *centroids = (float *)glorp_malloc((size_t)NUM_CLUSTERS * DIM * sizeof(float));
    for (uint32_t c = 0; c < NUM_CLUSTERS; c++) {
        float *cp = centroids + (size_t)c * DIM;
        for (int d = 0; d < DIM; d++) cp[d] = rand_normal_approx(&rng);
        normalize_vec(cp, DIM);
    }

    float *dataset = (float *)glorp_malloc((size_t)N * DIM * sizeof(float));
    for (uint32_t i = 0; i < N; i++) {
        const float *cp = centroids + (size_t)(i % NUM_CLUSTERS) * DIM;
        float *vp = dataset + (size_t)i * DIM;
        for (int d = 0; d < DIM; d++) {
            vp[d] = cp[d] + 0.28f * rand_normal_approx(&rng);
        }
        normalize_vec(vp, DIM);
    }

    CrossPolytopeIndex *index = new CrossPolytopeIndex();
    index->init(dataset, N, 0xCAFEBABE12345678ULL);

    uint64_t digest = glorp_fnv1a64_init();
    uint64_t total_cands = 0;
    uint64_t exact_top1_hits = 0;

    float qvec[DIM];
    Neighbor knn[10];

    const uint32_t NUM_QUERIES = 120u;
    for (uint32_t q = 0; q < NUM_QUERIES; q++) {
        const float *cp = centroids + (size_t)(q % NUM_CLUSTERS) * DIM;
        for (int d = 0; d < DIM; d++) {
            qvec[d] = cp[d] + 0.22f * rand_normal_approx(&rng);
        }
        normalize_vec(qvec, DIM);

        uint32_t cands = index->query_knn(qvec, 10u, 8u, knn);
        total_cands += cands;

        // Verify recall against exact scan on first 20 queries
        if (q < 20u) {
            uint32_t best_id = 0;
            float best_cos = -2.0f;
            for (uint32_t i = 0; i < N; i++) {
                float cs = dot_product_relaxed_simd(qvec, dataset + (size_t)i * DIM, DIM);
                if (cs > best_cos) {
                    best_cos = cs;
                    best_id = i;
                }
            }
            for (int r = 0; r < 10; r++) {
                if (knn[r].id == best_id) {
                    exact_top1_hits++;
                    break;
                }
            }
        }

        uint64_t kh = (uint64_t)XXH64(knn, sizeof(knn), (XXH64_hash_t)(0x4C534800ULL + q));
        digest = glorp_fnv1a64_u64(digest, kh ^ (uint64_t)cands);
    }

    digest = glorp_fnv1a64_u64(digest, total_cands);
    digest = glorp_fnv1a64_u64(digest, exact_top1_hits);
    delete index;
    return digest;
}

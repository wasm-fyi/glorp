#include "glorp_shim.h"
#include "metric.h"
#include "cover_tree.h"
#define XXH_HAS_INCLUDE(x) 0
#include "xxhash.h"
#include <math.h>
#include <string.h>

static void synthesize_manifold_dataset(float *pts, float *queries) {
    uint64_t rng = 0x5A17C0FFEE123456ULL;
    // Generate points on a smooth 2D/3D Swiss-roll + helical manifold embedded in 12D
    // (genuinely low doubling dimension where Cover Trees achieve logarithmic search!)
    for (int32_t i = 0; i < NUM_POINTS; i++) {
        float t = 1.5f + 9.0f * ((float)i / (float)NUM_POINTS);
        float h = (float)((i * 37) % 101) * 0.08f - 4.0f;
        float *p = pts + (size_t)i * DIMS;
        p[0] = t * cosf(t) * 0.45f;
        p[1] = h;
        p[2] = t * sinf(t) * 0.45f;
        p[3] = cosf(0.5f * t) * 1.8f;
        p[4] = sinf(0.5f * t) * 1.8f;
        p[5] = 0.25f * t - 1.5f;
        for (int32_t d = 6; d < DIMS; d++) {
            uint64_t r = glorp_splitmix64(&rng);
            float jitter = ((float)(int32_t)((r & 0xFFu) - 128u)) * 0.004f;
            p[d] = 0.35f * sinf(t * (float)(d - 4) * 0.3f) + jitter;
        }
    }

    for (int32_t q = 0; q < NUM_QUERIES; q++) {
        uint64_t r = glorp_splitmix64(&rng);
        int32_t base_idx = (int32_t)(r % (uint64_t)NUM_POINTS);
        float *qp = queries + (size_t)q * DIMS;
        const float *bp = pts + (size_t)base_idx * DIMS;
        for (int32_t d = 0; d < DIMS; d++) {
            uint64_t rj = glorp_splitmix64(&rng);
            float delta = ((float)(int32_t)((rj & 0x3FFu) - 512u)) * 0.0015f;
            qp[d] = bp[d] + delta;
        }
    }
}

static void brute_knn(const float *pts, const float *q, int32_t k, float *out_dists) {
    for (int32_t i = 0; i < k; i++) out_dists[i] = 1e30f;
    for (int32_t i = 0; i < NUM_POINTS; i++) {
        float d = metric_dist_simd(q, pts + (size_t)i * DIMS);
        if (d < out_dists[k - 1]) {
            int32_t pos = k - 1;
            while (pos > 0 && out_dists[pos - 1] > d) {
                out_dists[pos] = out_dists[pos - 1];
                pos--;
            }
            out_dists[pos] = d;
        }
    }
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    float *pts = (float *)glorp_malloc((size_t)NUM_POINTS * DIMS * sizeof(float));
    float *queries = (float *)glorp_malloc((size_t)NUM_QUERIES * DIMS * sizeof(float));
    synthesize_manifold_dataset(pts, queries);

    CoverTree ct;
    ct_init(&ct, pts, NUM_POINTS);

    int32_t inv = ct_verify_invariants(&ct);
    if (inv != 0) {
        return 0xBAD0000000000000ULL | (uint64_t)(uint32_t)(-inv);
    }

    uint64_t digest = XXH64(&ct.num_nodes, sizeof(ct.num_nodes), 0x9E3779B97F4A7C15ULL);

    int32_t ids[KNN_K];
    float dists[KNN_K];
    float bf_dists[KNN_K];

    for (int32_t q = 0; q < NUM_QUERIES; q++) {
        const float *qvec = queries + (size_t)q * DIMS;
        int32_t found = ct_knn(&ct, qvec, KNN_K, ids, dists);
        if (found != KNN_K) {
            return 0xBAD1000000000000ULL | (uint64_t)q;
        }

        if (q < 16) {
            brute_knn(pts, qvec, KNN_K, bf_dists);
            for (int32_t r = 0; r < KNN_K; r++) {
                float diff = fabsf(dists[r] - bf_dists[r]);
                if (diff > 1e-4f) {
                    return 0xBAD2000000000000ULL | ((uint64_t)q << 8) | (uint64_t)r;
                }
            }
        }

        digest = XXH64(ids, sizeof(ids), digest);
        digest = XXH64(dists, sizeof(dists), digest);
    }

    digest = XXH64(&ct.dist_evals, sizeof(ct.dist_evals), digest);
    return digest;
}

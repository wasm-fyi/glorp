#include "e2lsh.h"
#include "glorp_shim.h"
#include "include/math.h"
#include "include/string.h"
#include "xxhash.h"
#include <wasm_simd128.h>

extern int32_t e2lsh_probe_chain(
    int32_t head,
    uint64_t sig,
    const uint64_t *sig_arr,
    const int32_t *next_arr,
    const int32_t *vec_arr,
    int32_t *out_ids,
    int32_t max_out
);

static inline float rng_uniform01(uint64_t *st) {
    uint64_t r = glorp_splitmix64(st);
    return (float)((double)((r >> 11) | 1ULL) / (double)(1ULL << 53));
}

static inline float rng_gaussian(uint64_t *st) {
    float u1 = rng_uniform01(st);
    float u2 = rng_uniform01(st);
    if (u1 < 1e-7f) u1 = 1e-7f;
    float mag = sqrtf(-2.0f * logf(u1));
    return mag * cosf(6.283185307179586f * u2);
}

static inline float simd_dot_f32(const float *a, const float *b) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int d = 0; d < E2LSH_DIM; d += 4) {
        v128_t va = wasm_v128_load(a + d);
        v128_t vb = wasm_v128_load(b + d);
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(va, vb));
    }
    float tmp[4];
    wasm_v128_store(tmp, acc);
    return (tmp[0] + tmp[1]) + (tmp[2] + tmp[3]);
}

static inline float simd_l2_sq_f32(const float *a, const float *b) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int d = 0; d < E2LSH_DIM; d += 4) {
        v128_t va = wasm_v128_load(a + d);
        v128_t vb = wasm_v128_load(b + d);
        v128_t diff = wasm_f32x4_sub(va, vb);
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(diff, diff));
    }
    float tmp[4];
    wasm_v128_store(tmp, acc);
    return (tmp[0] + tmp[1]) + (tmp[2] + tmp[3]);
}

/* Relaxed-SIMD integer dot-product coarse cosine pre-scorer */
static inline int32_t simd_relaxed_i8_dot(const int8_t *a, const int8_t *b) {
    v128_t acc = wasm_i32x4_splat(0);
    for (int d = 0; d < E2LSH_DIM; d += 16) {
        v128_t va = wasm_v128_load(a + d);
        v128_t vb = wasm_v128_load(b + d);
        /* Reconstruct signed b as its unsigned low seven bits minus its sign bit times 128. */
        v128_t low = wasm_v128_and(vb, wasm_i8x16_splat(127));
        v128_t sign = wasm_u8x16_shr(vb, 7);
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(va, low, acc);
        v128_t correction = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(va, sign, wasm_i32x4_splat(0));
        acc = wasm_i32x4_sub(acc, wasm_i32x4_shl(correction, 7));
    }
    int32_t tmp[4];
    wasm_v128_store(tmp, acc);
    return (tmp[0] + tmp[1]) + (tmp[2] + tmp[3]);
}

static inline uint64_t hash_ktuple(const int32_t *tuple, int table_id) {
    return XXH64(tuple, (size_t)E2LSH_K * sizeof(int32_t), 0x9E3779B97F4A7C15ULL ^ (uint64_t)table_id);
}

E2LSHIndex *e2lsh_create(uint64_t seed) {
    E2LSHIndex *idx = (E2LSHIndex *)glorp_calloc(1, sizeof(E2LSHIndex));
    idx->dataset     = (float *)glorp_malloc((size_t)E2LSH_N * E2LSH_DIM * sizeof(float));
    idx->proj_a      = (float *)glorp_malloc((size_t)E2LSH_L * E2LSH_K * E2LSH_DIM * sizeof(float));
    idx->proj_b      = (float *)glorp_malloc((size_t)E2LSH_L * E2LSH_K * sizeof(float));
    idx->heads       = (int32_t *)glorp_malloc((size_t)E2LSH_L * E2LSH_BUCKETS * sizeof(int32_t));
    idx->next_node   = (int32_t *)glorp_malloc((size_t)E2LSH_L * E2LSH_N * sizeof(int32_t));
    idx->vec_id      = (int32_t *)glorp_malloc((size_t)E2LSH_L * E2LSH_N * sizeof(int32_t));
    idx->sig_arr     = (uint64_t *)glorp_malloc((size_t)E2LSH_L * E2LSH_N * sizeof(uint64_t));
    idx->q_vecs      = (int8_t *)glorp_malloc((size_t)E2LSH_N * E2LSH_DIM * sizeof(int8_t));
    idx->visit_stamp = (uint32_t *)glorp_calloc(E2LSH_N, sizeof(uint32_t));

    for (size_t i = 0; i < (size_t)E2LSH_L * E2LSH_BUCKETS; i++) {
        idx->heads[i] = -1;
    }

    uint64_t st = seed;
    for (int l = 0; l < E2LSH_L; l++) {
        for (int k = 0; k < E2LSH_K; k++) {
            float *a = idx->proj_a + ((size_t)l * E2LSH_K + (size_t)k) * E2LSH_DIM;
            for (int d = 0; d < E2LSH_DIM; d++) {
                a[d] = rng_gaussian(&st);
            }
            idx->proj_b[(size_t)l * E2LSH_K + (size_t)k] = rng_uniform01(&st) * E2LSH_BUCKET_W;
        }
    }
    return idx;
}

void e2lsh_build_corpus(E2LSHIndex *idx, uint64_t seed) {
    const int NUM_CLUSTERS = 32;
    float *centroids = (float *)glorp_malloc((size_t)NUM_CLUSTERS * E2LSH_DIM * sizeof(float));
    uint64_t st = seed ^ 0xA5A5A5A55A5A5A5AULL;

    for (int c = 0; c < NUM_CLUSTERS; c++) {
        float *cen = centroids + (size_t)c * E2LSH_DIM;
        for (int d = 0; d < E2LSH_DIM; d++) {
            cen[d] = rng_gaussian(&st) * 2.5f;
        }
    }

    for (int i = 0; i < E2LSH_N; i++) {
        int c = i % NUM_CLUSTERS;
        const float *cen = centroids + (size_t)c * E2LSH_DIM;
        float *v = idx->dataset + (size_t)i * E2LSH_DIM;
        int8_t *qv = idx->q_vecs + (size_t)i * E2LSH_DIM;
        for (int d = 0; d < E2LSH_DIM; d++) {
            float val = cen[d] + rng_gaussian(&st) * 0.45f;
            v[d] = val;
            int q = (int)floorf(val * 12.0f + 0.5f);
            if (q > 120) q = 120;
            if (q < -120) q = -120;
            qv[d] = (int8_t)q;
        }
    }
    glorp_free(centroids);

    /* Index every vector across all L tables */
    int32_t ktuple[E2LSH_K];
    uint32_t node_idx = 0;
    for (int l = 0; l < E2LSH_L; l++) {
        int32_t *t_heads = idx->heads + (size_t)l * E2LSH_BUCKETS;
        for (int i = 0; i < E2LSH_N; i++) {
            const float *v = idx->dataset + (size_t)i * E2LSH_DIM;
            for (int k = 0; k < E2LSH_K; k++) {
                const float *a = idx->proj_a + ((size_t)l * E2LSH_K + (size_t)k) * E2LSH_DIM;
                float b = idx->proj_b[(size_t)l * E2LSH_K + (size_t)k];
                float proj = (simd_dot_f32(a, v) + b) / E2LSH_BUCKET_W;
                ktuple[k] = (int32_t)floorf(proj);
            }
            uint64_t sig = hash_ktuple(ktuple, l);
            uint32_t bkt = (uint32_t)(sig & (E2LSH_BUCKETS - 1));
            idx->sig_arr[node_idx] = sig;
            idx->vec_id[node_idx] = i;
            idx->next_node[node_idx] = t_heads[bkt];
            t_heads[bkt] = (int32_t)node_idx;
            node_idx++;
        }
    }
    idx->total_nodes = node_idx;
}

typedef struct {
    int32_t id;
    float dist;
} CandDist;

static void insert_topk(CandDist *top, int *count, int32_t id, float dist) {
    int n = *count;
    if (n < E2LSH_TOPK) {
        top[n].id = id;
        top[n].dist = dist;
        (*count)++;
    } else if (dist < top[n - 1].dist) {
        top[n - 1].id = id;
        top[n - 1].dist = dist;
    } else {
        return;
    }
    /* Insertion sort */
    for (int i = (*count) - 1; i > 0; i--) {
        if (top[i].dist < top[i - 1].dist ||
            (top[i].dist == top[i - 1].dist && top[i].id < top[i - 1].id)) {
            CandDist tmp = top[i];
            top[i] = top[i - 1];
            top[i - 1] = tmp;
        } else {
            break;
        }
    }
}

uint64_t e2lsh_evaluate_queries(E2LSHIndex *idx, uint64_t seed) {
    uint64_t st = seed ^ 0x5555AAAA11119999ULL;
    float qvec[E2LSH_DIM];
    int8_t qq[E2LSH_DIM];
    int32_t base_t[E2LSH_K];
    int32_t pert_t[E2LSH_K];
    int32_t probe_ids[128];

    uint64_t digest = glorp_fnv1a64_init();
    uint64_t total_cands = 0;
    uint64_t total_hits_at_10 = 0;
    int64_t coarse_dot_sum = 0;

    for (int qi = 0; qi < E2LSH_Q; qi++) {
        /* Synthesize query near a random dataset point */
        int anchor = (int)(glorp_splitmix64(&st) % E2LSH_N);
        const float *base_v = idx->dataset + (size_t)anchor * E2LSH_DIM;
        for (int d = 0; d < E2LSH_DIM; d++) {
            float val = base_v[d] + rng_gaussian(&st) * 0.25f;
            qvec[d] = val;
            int q = (int)floorf(val * 12.0f + 0.5f);
            if (q > 120) q = 120;
            if (q < -120) q = -120;
            qq[d] = (int8_t)q;
        }

        idx->cur_stamp++;
        CandDist approx_top[E2LSH_TOPK];
        int approx_n = 0;

        for (int l = 0; l < E2LSH_L; l++) {
            const int32_t *t_heads = idx->heads + (size_t)l * E2LSH_BUCKETS;
            int best_k1 = 0, best_k2 = 1;
            int32_t dir1 = 1, dir2 = 1;
            float best_d1 = 1e9f, best_d2 = 1e9f;

            for (int k = 0; k < E2LSH_K; k++) {
                const float *a = idx->proj_a + ((size_t)l * E2LSH_K + (size_t)k) * E2LSH_DIM;
                float b = idx->proj_b[(size_t)l * E2LSH_K + (size_t)k];
                float proj = (simd_dot_f32(a, qvec) + b) / E2LSH_BUCKET_W;
                int32_t fl = (int32_t)floorf(proj);
                base_t[k] = fl;
                float frac = proj - (float)fl;
                int32_t d_dir = (frac < 0.5f) ? -1 : 1;
                float bnd_dist = (frac < 0.5f) ? frac : (1.0f - frac);
                if (bnd_dist < best_d1) {
                    best_d2 = best_d1; best_k2 = best_k1; dir2 = dir1;
                    best_d1 = bnd_dist; best_k1 = k; dir1 = d_dir;
                } else if (bnd_dist < best_d2) {
                    best_d2 = bnd_dist; best_k2 = k; dir2 = d_dir;
                }
            }

            /* Multi-probe: base bucket + 2 nearest single-coordinate perturbations */
            for (int p = 0; p < 3; p++) {
                memcpy(pert_t, base_t, sizeof(base_t));
                if (p == 1) pert_t[best_k1] += dir1;
                if (p == 2) pert_t[best_k2] += dir2;

                uint64_t sig = hash_ktuple(pert_t, l);
                uint32_t bkt = (uint32_t)(sig & (E2LSH_BUCKETS - 1));
                int32_t found = e2lsh_probe_chain(
                    t_heads[bkt], sig, idx->sig_arr, idx->next_node, idx->vec_id, probe_ids, 128
                );
                for (int m = 0; m < found; m++) {
                    int32_t vid = probe_ids[m];
                    if (idx->visit_stamp[vid] != idx->cur_stamp) {
                        idx->visit_stamp[vid] = idx->cur_stamp;
                        total_cands++;
                        coarse_dot_sum += simd_relaxed_i8_dot(qq, idx->q_vecs + (size_t)vid * E2LSH_DIM);
                        float d2 = simd_l2_sq_f32(qvec, idx->dataset + (size_t)vid * E2LSH_DIM);
                        insert_topk(approx_top, &approx_n, vid, d2);
                    }
                }
            }
        }

        /* Ground-truth exact top-10 for recall measurement */
        CandDist exact_top[E2LSH_TOPK];
        int exact_n = 0;
        for (int i = 0; i < E2LSH_N; i++) {
            float d2 = simd_l2_sq_f32(qvec, idx->dataset + (size_t)i * E2LSH_DIM);
            insert_topk(exact_top, &exact_n, i, d2);
        }

        for (int a = 0; a < approx_n; a++) {
            for (int e = 0; e < exact_n; e++) {
                if (approx_top[a].id == exact_top[e].id) {
                    total_hits_at_10++;
                    break;
                }
            }
            digest = glorp_fnv1a64_u64(digest, (uint64_t)(uint32_t)approx_top[a].id);
        }
    }

    digest = glorp_fnv1a64_u64(digest, total_cands);
    digest = glorp_fnv1a64_u64(digest, total_hits_at_10);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)coarse_dot_sum);
    digest = glorp_fnv1a64_u64(digest, idx->total_nodes);
    return digest;
}

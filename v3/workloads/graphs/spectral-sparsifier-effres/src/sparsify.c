#include "spec.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

static uint64_t relaxed_simd_quant_hash(const int32_t *vals, int32_t count) {
    v128_t acc = wasm_i32x4_const(0x13579bdf, 0x2468ace0, 0xdeadbeef, 0x9e3779b9);
    const v128_t odd_mask = wasm_i32x4_splat(1);
    int32_t i = 0;
    for (; i + 3 < count; i += 4) {
        v128_t v = wasm_v128_load(&vals[i]);
        v128_t is_odd = wasm_i32x4_eq(wasm_v128_and(v, odd_mask), odd_mask);
        v128_t rot = wasm_v128_xor(wasm_i32x4_shl(v, 5), wasm_i32x4_shr(v, 3));
        v128_t chosen = wasm_i32x4_relaxed_laneselect(rot, v, is_odd);
        acc = wasm_i32x4_add(acc, chosen);
    }
    int32_t lanes[4];
    wasm_v128_store(lanes, acc);
    uint64_t h = XXH64(lanes, sizeof(lanes), 0x737065637472616cULL);
    for (; i < count; ++i) {
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)vals[i]);
    }
    return h;
}

SparsifyResult run_spectral_sparsify(const LapGraph *g, double eps, int32_t jl_dims, uint64_t seed) {
    const int32_t n = g->n;
    const int32_t m = g->m;
    uint64_t rng = seed;

    double *Z = (double *)glorp_malloc((size_t)(jl_dims * n) * sizeof(double));
    double *rhs = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *sqrt_w = (double *)glorp_malloc((size_t)m * sizeof(double));
    for (int32_t i = 0; i < m; ++i) {
        sqrt_w[i] = sqrt(g->edges[i].w);
    }

    const double jl_scale = 1.0 / sqrt((double)jl_dims);
    int32_t total_cg_iters = 0;

    // Solve L z_j = B^T W^{1/2} q_j for each JL Rademacher column
    for (int32_t j = 0; j < jl_dims; ++j) {
        for (int32_t i = 0; i < n; ++i) rhs[i] = 0.0;
        for (int32_t e = 0; e < m; ++e) {
            double sgn = (glorp_splitmix64(&rng) & 1ULL) ? jl_scale : -jl_scale;
            double contrib = sqrt_w[e] * sgn;
            rhs[g->edges[e].u] += contrib;
            rhs[g->edges[e].v] -= contrib;
        }
        total_cg_iters += cg_solve_laplacian(g, rhs, &Z[j * n], 1e-8, 120);
    }

    // Approximate effective resistance R_eff(e) = ||Z(:, u) - Z(:, v)||^2
    double *prob = (double *)glorp_malloc((size_t)m * sizeof(double));
    double foster_sum = 0.0;
    for (int32_t e = 0; e < m; ++e) {
        int32_t u = g->edges[e].u;
        int32_t v = g->edges[e].v;
        double reff = 0.0;
        for (int32_t j = 0; j < jl_dims; ++j) {
            double diff = Z[j * n + u] - Z[j * n + v];
            reff += diff * diff;
        }
        double leverage = g->edges[e].w * reff;
        if (leverage < 1e-12) leverage = 1e-12;
        prob[e] = leverage;
        foster_sum += leverage;
    }

    // Normalize into CDF for importance sampling q = O(n log n / eps^2) edges
    double *cdf = (double *)glorp_malloc((size_t)m * sizeof(double));
    double acc_p = 0.0;
    for (int32_t e = 0; e < m; ++e) {
        prob[e] /= foster_sum;
        acc_p += prob[e];
        cdf[e] = acc_p;
    }
    cdf[m - 1] = 1.0;

    int32_t q_samples = (int32_t)(1.8 * (double)n * log((double)n) / (eps * eps));
    if (q_samples < n * 4) q_samples = n * 4;
    if (q_samples > m * 2) q_samples = m * 2;

    double *sparse_w = (double *)glorp_calloc((size_t)m, sizeof(double));
    for (int32_t s = 0; s < q_samples; ++s) {
        double u01 = (double)(glorp_splitmix64(&rng) >> 11) * (1.0 / 9007199254740992.0);
        int32_t lo = 0, hi = m - 1;
        while (lo < hi) {
            int32_t mid = (lo + hi) >> 1;
            if (cdf[mid] < u01) lo = mid + 1;
            else hi = mid;
        }
        sparse_w[lo] += g->edges[lo].w / ((double)q_samples * prob[lo]);
    }

    int32_t m_sparse = 0;
    for (int32_t e = 0; e < m; ++e) {
        if (sparse_w[e] > 0.0) m_sparse++;
    }
    WEdge *sp_edges = (WEdge *)glorp_malloc((size_t)(m_sparse > 0 ? m_sparse : 1) * sizeof(WEdge));
    int32_t sp_idx = 0;
    for (int32_t e = 0; e < m; ++e) {
        if (sparse_w[e] > 0.0) {
            sp_edges[sp_idx++] = (WEdge){g->edges[e].u, g->edges[e].v, sparse_w[e]};
        }
    }
    LapGraph *g_sp = build_lap_graph(n, sp_edges, sp_idx);

    // Verify spectral quadratic form preservation x^T L_sp x vs x^T L x on 16 test vectors
    double *test_x = (double *)glorp_malloc((size_t)n * sizeof(double));
    int32_t *quant_errs = (int32_t *)glorp_malloc(16 * sizeof(int32_t));
    double max_rel = 0.0;
    double sum_rel = 0.0;
    for (int32_t t = 0; t < 16; ++t) {
        for (int32_t i = 0; i < n; ++i) {
            if (t < 4) {
                // Cut indicator vectors
                test_x[i] = (i < (n * (t + 1)) / 5) ? 1.0 : -1.0;
            } else if (t < 10) {
                // Smooth harmonic vectors
                test_x[i] = sin((double)(i + 1) * (double)(t - 3) * 0.13);
            } else {
                // Deterministic pseudo-random vectors
                test_x[i] = ((int64_t)(glorp_splitmix64(&rng) & 1023ULL) - 512) / 256.0;
            }
        }
        double q_orig = lap_quad_form(g, test_x);
        double q_sp = lap_quad_form(g_sp, test_x);
        double rel = (q_orig > 1e-12) ? fabs(q_sp - q_orig) / q_orig : 0.0;
        if (rel > max_rel) max_rel = rel;
        sum_rel += rel;
        quant_errs[t] = (int32_t)floor(rel * 1000.0 + 0.5);
    }

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, (uint64_t)n);
    h = glorp_fnv1a64_u64(h, (uint64_t)m);
    h = glorp_fnv1a64_u64(h, (uint64_t)sp_idx);
    h = glorp_fnv1a64_u64(h, (uint64_t)total_cg_iters);
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)floor(foster_sum * 1000.0 + 0.5));
    h = glorp_fnv1a64_u64(h, relaxed_simd_quant_hash(quant_errs, 16));

    glorp_free(Z);
    glorp_free(rhs);
    glorp_free(sqrt_w);
    glorp_free(prob);
    glorp_free(cdf);
    glorp_free(sparse_w);
    glorp_free(test_x);
    glorp_free(quant_errs);

    return (SparsifyResult){
        n, m, sp_idx, foster_sum, max_rel, sum_rel / 16.0, h
    };
}

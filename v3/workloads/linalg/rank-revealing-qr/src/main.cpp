#include "rrqr.hpp"
#include "glorp_shim.h"
#include "math.h"
#include "string.h"
#include "xxhash.h"
#include <wasm_simd128.h>

/* Generate an M x N rank-deficient matrix A = U * diag(sigma) * V^T + eps * noise
   with true numerical rank `target_rank`. Stored column-major for fast Householder QR. */
static void generate_rank_deficient_matrix(int32_t m, int32_t n, int32_t target_rank,
                                           double noise_level, uint64_t seed, double *A) {
    double *U = (double *)glorp_malloc((size_t)m * (size_t)target_rank * sizeof(double));
    double *V = (double *)glorp_malloc((size_t)n * (size_t)target_rank * sizeof(double));
    uint64_t rng = seed;

    for (int32_t r = 0; r < target_rank; r++) {
        double nu = 0.0;
        for (int32_t i = 0; i < m; i++) {
            double x = ((double)(int64_t)(glorp_splitmix64(&rng) >> 12) / (double)(1ULL << 51)) - 1.0;
            U[(size_t)r * m + i] = x;
            nu += x * x;
        }
        double inv_u = 1.0 / sqrt(nu);
        for (int32_t i = 0; i < m; i++) U[(size_t)r * m + i] *= inv_u;

        double nv = 0.0;
        for (int32_t j = 0; j < n; j++) {
            double y = ((double)(int64_t)(glorp_splitmix64(&rng) >> 12) / (double)(1ULL << 51)) - 1.0;
            V[(size_t)r * n + j] = y;
            nv += y * y;
        }
        double inv_v = 1.0 / sqrt(nv);
        for (int32_t j = 0; j < n; j++) V[(size_t)r * n + j] *= inv_v;
    }

    for (int32_t j = 0; j < n; j++) {
        for (int32_t i = 0; i < m; i++) {
            double sum = 0.0;
            for (int32_t r = 0; r < target_rank; r++) {
                double sigma = 10.0 * pow(0.88, (double)r);
                sum += sigma * U[(size_t)r * m + i] * V[(size_t)r * n + j];
            }
            double eps = (((double)(int64_t)(glorp_splitmix64(&rng) >> 12) / (double)(1ULL << 51)) - 1.0) * noise_level;
            A[(size_t)j * m + i] = sum + eps;
        }
    }

    glorp_free(V);
    glorp_free(U);
}

static inline double exact_tail_norm_sq(const double *col, int32_t k, int32_t m) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = k;
    for (; i + 2 <= m; i += 2) {
        v128_t v = wasm_v128_load(col + i);
        acc = wasm_f64x2_relaxed_madd(v, v, acc);
    }
    double s = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < m; i++) s += col[i] * col[i];
    return s;
}

struct RrqrCtx {
    int32_t m;
    int32_t n;
    double *A;       /* m x n column-major, becomes Householder vectors below diag + R above */
    double *tau;     /* min(m,n) Householder scalars */
    int32_t *perm;   /* n column permutation indices */
    ColNormHeap *heap;
    double norm_thresh;
    int32_t rank;
};

__attribute__((noinline))
static int32_t rrqr_step_tail(RrqrCtx *ctx, int32_t k) {
    int32_t m = ctx->m;
    int32_t n = ctx->n;
    int32_t min_mn = (m < n) ? m : n;
    if (k >= min_mn || ctx->heap->size == 0) {
        ctx->rank = k;
        return k;
    }

    int32_t piv = col_heap_top_col(ctx->heap);
    double top_sq = col_heap_top_norm_sq(ctx->heap);
    double top_norm = sqrt(top_sq > 0.0 ? top_sq : 0.0);

    if (k == 0) {
        ctx->norm_thresh = top_norm * 1e-7;
    } else if (rrqr_check_cutoff_exn(k, top_norm, ctx->norm_thresh) != 0) {
        ctx->rank = k;
        return k;
    }

    /* Swap column k and pivot column piv */
    if (piv != k) {
        double *ck = ctx->A + (size_t)k * m;
        double *cp = ctx->A + (size_t)piv * m;
        for (int32_t i = 0; i < m; i++) {
            double tmp = ck[i];
            ck[i] = cp[i];
            cp[i] = tmp;
        }
        int32_t tp = ctx->perm[k];
        ctx->perm[k] = ctx->perm[piv];
        ctx->perm[piv] = tp;
        col_heap_swap_cols(ctx->heap, k, piv);
    }

    col_heap_remove_col(ctx->heap, k);

    /* Compute Householder reflection on A[k:m, k] */
    double *ck = ctx->A + (size_t)k * m;
    double tail_sq = exact_tail_norm_sq(ck, k, m);
    double norm_x = sqrt(tail_sq);
    if (norm_x < 1e-15) {
        ctx->tau[k] = 0.0;
        ctx->rank = k;
        return k;
    }

    double alpha = ck[k];
    double beta = (alpha >= 0.0) ? -norm_x : norm_x;
    double v0 = alpha - beta;
    double inv_v0 = 1.0 / v0;
    ck[k] = 1.0;
    for (int32_t i = k + 1; i < m; i++) ck[i] *= inv_v0;

    double v_norm_sq = 1.0 + (tail_sq - alpha * alpha) * (inv_v0 * inv_v0);
    double tau = 2.0 / v_norm_sq;
    ctx->tau[k] = tau;

    /* Apply Householder reflection to trailing columns j = k+1 .. n-1 using relaxed-SIMD */
    for (int32_t j = k + 1; j < n; j++) {
        double *cj = ctx->A + (size_t)j * m;
        v128_t vdot = wasm_f64x2_splat(0.0);
        int32_t i = k;
        for (; i + 2 <= m; i += 2) {
            v128_t vv = wasm_v128_load(ck + i);
            v128_t vc = wasm_v128_load(cj + i);
            vdot = wasm_f64x2_relaxed_madd(vv, vc, vdot);
        }
        double dot = wasm_f64x2_extract_lane(vdot, 0) + wasm_f64x2_extract_lane(vdot, 1);
        for (; i < m; i++) dot += ck[i] * cj[i];

        double scale = tau * dot;
        v128_t vs = wasm_f64x2_splat(scale);
        i = k;
        for (; i + 2 <= m; i += 2) {
            v128_t vv = wasm_v128_load(ck + i);
            v128_t vc = wasm_v128_load(cj + i);
            vc = wasm_f64x2_relaxed_nmadd(vs, vv, vc);
            wasm_v128_store(cj + i, vc);
        }
        for (; i < m; i++) cj[i] -= scale * ck[i];

        /* Downdate squared norm in heap; recompute if cancellation threshold triggers */
        double rkj = cj[k];
        double updated = ctx->heap->norms_sq[j] - rkj * rkj;
        if (updated < 0.0) updated = 0.0;
        if (rrqr_needs_recompute(updated, ctx->heap->orig_norms_sq[j])) {
            updated = exact_tail_norm_sq(cj, k + 1, m);
            ctx->heap->orig_norms_sq[j] = updated;
        }
        col_heap_update_norm(ctx->heap, j, updated);
    }

    /* Store R[k, k] = beta */
    ck[k] = beta;

    __attribute__((musttail))
    return rrqr_step_tail(ctx, k + 1);
}

static uint64_t run_rrqr_case(int32_t m, int32_t n, int32_t target_rank, double noise, uint64_t seed) {
    double *A_orig = (double *)glorp_malloc((size_t)m * (size_t)n * sizeof(double));
    double *A_work = (double *)glorp_malloc((size_t)m * (size_t)n * sizeof(double));
    generate_rank_deficient_matrix(m, n, target_rank, noise, seed, A_orig);
    memcpy(A_work, A_orig, (size_t)m * (size_t)n * sizeof(double));

    int32_t *perm = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t j = 0; j < n; j++) perm[j] = j;
    double *tau = (double *)glorp_calloc((size_t)n, sizeof(double));

    ColNormHeap *heap = col_heap_create(n, A_work, m);
    RrqrCtx ctx = {m, n, A_work, tau, perm, heap, 0.0, 0};
    int32_t r = rrqr_step_tail(&ctx, 0);

    /* Extract orthonormal nullspace basis Z (n x nullity) from R = [R11 R12; 0 R22]:
       Solve R11 * X = -R12 for X (r x (n-r)), form Z_perm = [X; I_{n-r}], unpermute, and MGS-orthonormalize */
    int32_t nullity = n - r;
    double *Z = (double *)glorp_calloc((size_t)n * (size_t)(nullity > 0 ? nullity : 1), sizeof(double));
    if (nullity > 0) {
        double *X = (double *)glorp_calloc((size_t)r * (size_t)nullity, sizeof(double));
        for (int32_t c = 0; c < nullity; c++) {
            int32_t col_idx = r + c;
            for (int32_t i = r - 1; i >= 0; i--) {
                double sum = -A_work[(size_t)col_idx * m + i];
                for (int32_t j = i + 1; j < r; j++) {
                    sum -= A_work[(size_t)j * m + i] * X[(size_t)c * r + j];
                }
                X[(size_t)c * r + i] = sum / A_work[(size_t)i * m + i];
            }
            for (int32_t i = 0; i < r; i++) {
                Z[(size_t)c * n + perm[i]] = X[(size_t)c * r + i];
            }
            Z[(size_t)c * n + perm[col_idx]] = 1.0;
        }
        /* Modified Gram-Schmidt orthonormalization of nullspace basis Z */
        for (int32_t c = 0; c < nullity; c++) {
            double *zc = Z + (size_t)c * n;
            for (int32_t prev = 0; prev < c; prev++) {
                const double *zp = Z + (size_t)prev * n;
                double dot = 0.0;
                for (int32_t i = 0; i < n; i++) dot += zp[i] * zc[i];
                for (int32_t i = 0; i < n; i++) zc[i] -= dot * zp[i];
            }
            double nrm = sqrt(exact_tail_norm_sq(zc, 0, n));
            if (nrm > 1e-15) {
                double inv = 1.0 / nrm;
                for (int32_t i = 0; i < n; i++) zc[i] *= inv;
            }
        }
        glorp_free(X);
    }

    /* Verify ||A * Z||_F */
    double az_sq = 0.0;
    for (int32_t c = 0; c < nullity; c++) {
        const double *zc = Z + (size_t)c * n;
        for (int32_t i = 0; i < m; i++) {
            double s = 0.0;
            for (int32_t j = 0; j < n; j++) s += A_orig[(size_t)j * m + i] * zc[j];
            az_sq += s * s;
        }
    }

    size_t qlen = (size_t)n + (size_t)n * (size_t)(nullity > 0 ? nullity : 1) + 3u;
    uint64_t *qbuf = (uint64_t *)glorp_malloc(qlen * sizeof(uint64_t));
    for (int32_t j = 0; j < n; j++) qbuf[j] = (uint64_t)(uint32_t)perm[j];
    size_t off = (size_t)n;
    for (int32_t c = 0; c < nullity; c++) {
        for (int32_t i = 0; i < n; i++) {
            qbuf[off++] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(Z[(size_t)c * n + i] * 1e6);
        }
    }
    qbuf[off++] = (uint64_t)(uint32_t)r;
    qbuf[off++] = (uint64_t)(uint32_t)nullity;
    qbuf[off++] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(sqrt(az_sq) * 1e9);

    return XXH64(qbuf, off * sizeof(uint64_t), seed);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    rrqr_exn_reset();
    uint64_t h1 = run_rrqr_case(64, 48, 30, 1e-11, 0x3141592653589793ULL);
    uint64_t h2 = run_rrqr_case(56, 40, 24, 1e-10, 0x2718281828459045ULL);
    uint64_t h3 = run_rrqr_case(48, 48, 36, 1e-12, 0x1618033988749894ULL);
    uint64_t arr[4] = {h1, h2, h3, (uint64_t)rrqr_cutoff_digest()};
    return XXH64(arr, sizeof(arr), 0xdeadbeef1234ULL);
}

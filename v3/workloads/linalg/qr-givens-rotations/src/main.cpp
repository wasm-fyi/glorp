#include "givens.hpp"
#include "glorp_shim.h"
#include "math.h"
#include "string.h"
#include "xxhash.h"
#include <wasm_simd128.h>

/* Numerically stable Givens plane rotation:
   [ c  -s ]^T [ a ] = [ r ]
   [ s   c ]   [ b ]   [ 0 ]
   So new_row_i = c*row_i - s*row_j, new_row_j = s*row_i + c*row_j */
static inline void compute_givens(double a, double b, double *c_out, double *s_out) {
    if (b == 0.0) {
        *c_out = 1.0;
        *s_out = 0.0;
        return;
    }
    if (fabs(b) > fabs(a)) {
        double tau = -a / b;
        double s = 1.0 / sqrt(1.0 + tau * tau);
        *s_out = s;
        *c_out = s * tau;
    } else {
        double tau = -b / a;
        double c = 1.0 / sqrt(1.0 + tau * tau);
        *c_out = c;
        *s_out = c * tau;
    }
}

/* Apply Givens rotation across rows i and j for columns [col_start, col_end) using relaxed-SIMD */
static void apply_givens_rows(double *M, int32_t stride, int32_t row_i, int32_t row_j,
                              int32_t col_start, int32_t col_end, double c, double s) {
    double *ri = M + (size_t)row_i * (size_t)stride;
    double *rj = M + (size_t)row_j * (size_t)stride;
    v128_t vc = wasm_f64x2_splat(c);
    v128_t vs = wasm_f64x2_splat(s);
    int32_t k = col_start;
    for (; k + 2 <= col_end; k += 2) {
        v128_t vi = wasm_v128_load(ri + k);
        v128_t vj = wasm_v128_load(rj + k);
        v128_t ni = wasm_f64x2_relaxed_nmadd(vs, vj, wasm_f64x2_mul(vc, vi));
        v128_t nj = wasm_f64x2_relaxed_madd(vs, vi, wasm_f64x2_mul(vc, vj));
        wasm_v128_store(ri + k, ni);
        wasm_v128_store(rj + k, nj);
    }
    for (; k < col_end; k++) {
        double ti = ri[k];
        double tj = rj[k];
        ri[k] = c * ti - s * tj;
        rj[k] = s * ti + c * tj;
    }
}

/* Apply transpose rotation to columns of Q (or Q^T): Q[:, i], Q[:, j] */
static void apply_givens_cols(double *Q, int32_t nrows, int32_t stride, int32_t col_i, int32_t col_j,
                              double c, double s) {
    for (int32_t r = 0; r < nrows; r++) {
        double *row = Q + (size_t)r * (size_t)stride;
        double ti = row[col_i];
        double tj = row[col_j];
        row[col_i] = c * ti - s * tj;
        row[col_j] = s * ti + c * tj;
    }
}

struct GivensQrCtx {
    int32_t m;
    int32_t n;
    int32_t kl;
    int32_t ku;
    double *R;
    double *Q;
    GivensPair *rots;
    int32_t rot_count;
};

__attribute__((noinline))
static int32_t givens_col_sweep_tail(GivensQrCtx *ctx, int32_t col) {
    if (col >= ctx->n) return ctx->rot_count;

    int32_t row_limit = (ctx->kl > 0)
        ? ((col + ctx->kl + 1 < ctx->m) ? col + ctx->kl + 1 : ctx->m)
        : ctx->m;
    int32_t col_limit = (ctx->kl > 0)
        ? ((col + ctx->ku + ctx->kl + 1 < ctx->n) ? col + ctx->ku + ctx->kl + 1 : ctx->n)
        : ctx->n;

    for (int32_t row = row_limit - 1; row > col; row--) {
        double a = ctx->R[(size_t)(row - 1) * (size_t)ctx->n + (size_t)col];
        double b = ctx->R[(size_t)row * (size_t)ctx->n + (size_t)col];
        if (fabs(b) > 1e-16) {
            double c = 1.0, s = 0.0;
            compute_givens(a, b, &c, &s);
            apply_givens_rows(ctx->R, ctx->n, row - 1, row, col, col_limit, c, s);
            ctx->R[(size_t)row * (size_t)ctx->n + (size_t)col] = 0.0;
            if (ctx->Q) {
                apply_givens_cols(ctx->Q, ctx->m, ctx->m, row - 1, row, c, s);
            }
            ctx->rots[ctx->rot_count++] = {row - 1, row, c, s};
        }
    }

    __attribute__((musttail))
    return givens_col_sweep_tail(ctx, col + 1);
}

static uint64_t run_tall_qr(int32_t m, int32_t n, uint64_t seed) {
    double *A = (double *)glorp_malloc((size_t)m * (size_t)n * sizeof(double));
    double *R = (double *)glorp_malloc((size_t)m * (size_t)n * sizeof(double));
    double *Q = (double *)glorp_calloc((size_t)m * (size_t)m, sizeof(double));
    double *b = (double *)glorp_malloc((size_t)m * sizeof(double));
    double *Qtb = (double *)glorp_malloc((size_t)m * sizeof(double));
    double *x = (double *)glorp_malloc((size_t)n * sizeof(double));
    GivensPair *rots = (GivensPair *)glorp_malloc((size_t)m * (size_t)n * sizeof(GivensPair));

    uint64_t rng = seed;
    for (int32_t i = 0; i < m; i++) {
        Q[(size_t)i * m + i] = 1.0;
        b[i] = sin((double)(i + 1) * 0.13) + 0.3 * cos((double)(i + 1) * 0.27);
        for (int32_t j = 0; j < n; j++) {
            double r = ((double)(int64_t)(glorp_splitmix64(&rng) >> 12) / (double)(1ULL << 51)) - 1.0;
            double v = r * 0.35 + ((i % n == j) ? 2.5 : 0.0) + 0.1 * cos((double)(i + 1) * (double)(j + 1) * 0.07);
            A[(size_t)i * n + j] = v;
            R[(size_t)i * n + j] = v;
        }
    }

    GivensQrCtx ctx = {m, n, 0, 0, R, Q, rots, 0};
    int32_t nrots = givens_col_sweep_tail(&ctx, 0);

    /* Apply saved Givens rotation pairs directly to b -> Q^T b */
    memcpy(Qtb, b, (size_t)m * sizeof(double));
    for (int32_t r = 0; r < nrots; r++) {
        int32_t i = rots[r].row_i;
        int32_t j = rots[r].row_j;
        double c = rots[r].c, s = rots[r].s;
        double ti = Qtb[i], tj = Qtb[j];
        Qtb[i] = c * ti - s * tj;
        Qtb[j] = s * ti + c * tj;
    }

    /* Back-substitution R[0:n, 0:n] * x = Qtb[0:n] */
    for (int32_t i = n - 1; i >= 0; i--) {
        double sum = Qtb[i];
        for (int32_t j = i + 1; j < n; j++) sum -= R[(size_t)i * n + j] * x[j];
        x[i] = sum / R[(size_t)i * n + i];
    }

    /* Verify reconstruction ||Q R - A||_F and normal equations ||A^T (A x - b)||_2 */
    double recon_sq = 0.0;
    for (int32_t i = 0; i < m; i++) {
        for (int32_t j = 0; j < n; j++) {
            double qr = 0.0;
            for (int32_t k = 0; k < m; k++) qr += Q[(size_t)i * m + k] * R[(size_t)k * n + j];
            double d = qr - A[(size_t)i * n + j];
            recon_sq += d * d;
        }
    }

    double *res = (double *)glorp_malloc((size_t)m * sizeof(double));
    for (int32_t i = 0; i < m; i++) {
        double ax = 0.0;
        for (int32_t j = 0; j < n; j++) ax += A[(size_t)i * n + j] * x[j];
        res[i] = ax - b[i];
    }
    double norm_eq_sq = 0.0;
    for (int32_t j = 0; j < n; j++) {
        double s = 0.0;
        for (int32_t i = 0; i < m; i++) s += A[(size_t)i * n + j] * res[i];
        norm_eq_sq += s * s;
    }

    size_t qlen = (size_t)n + (size_t)nrots * 2u + 3u;
    uint64_t *qbuf = (uint64_t *)glorp_malloc(qlen * sizeof(uint64_t));
    for (int32_t i = 0; i < n; i++) {
        qbuf[i] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(x[i] * 1e6);
    }
    for (int32_t r = 0; r < nrots; r++) {
        qbuf[(size_t)n + (size_t)r * 2u] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(rots[r].c * 1e6);
        qbuf[(size_t)n + (size_t)r * 2u + 1u] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(rots[r].s * 1e6);
    }
    qbuf[qlen - 3] = (uint64_t)(uint32_t)nrots;
    qbuf[qlen - 2] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(sqrt(recon_sq) * 1e9);
    qbuf[qlen - 1] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(sqrt(norm_eq_sq) * 1e9);

    return XXH64(qbuf, qlen * sizeof(uint64_t), seed);
}

static uint64_t run_banded_qr(int32_t n, int32_t kl, int32_t ku, uint64_t seed) {
    double *A = (double *)glorp_calloc((size_t)n * (size_t)n, sizeof(double));
    double *R = (double *)glorp_calloc((size_t)n * (size_t)n, sizeof(double));
    double *b = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *Qtb = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *x = (double *)glorp_malloc((size_t)n * sizeof(double));
    GivensPair *rots = (GivensPair *)glorp_malloc((size_t)n * (size_t)(kl + 1) * sizeof(GivensPair));

    for (int32_t i = 0; i < n; i++) {
        b[i] = cos((double)(i + 1) * 0.17) + 0.4 * sin((double)(i + 1) * 0.05);
        int32_t j0 = (i - kl > 0) ? i - kl : 0;
        int32_t j1 = (i + ku < n - 1) ? i + ku : n - 1;
        for (int32_t j = j0; j <= j1; j++) {
            double v = (i == j) ? (5.5 + 0.2 * sin((double)i)) : (-0.6 / (1.0 + fabs((double)(i - j))));
            A[(size_t)i * n + j] = v;
            R[(size_t)i * n + j] = v;
        }
    }

    GivensQrCtx ctx = {n, n, kl, ku, R, nullptr, rots, 0};
    int32_t nrots = givens_col_sweep_tail(&ctx, 0);

    memcpy(Qtb, b, (size_t)n * sizeof(double));
    for (int32_t r = 0; r < nrots; r++) {
        int32_t i = rots[r].row_i;
        int32_t j = rots[r].row_j;
        double c = rots[r].c, s = rots[r].s;
        double ti = Qtb[i], tj = Qtb[j];
        Qtb[i] = c * ti - s * tj;
        Qtb[j] = s * ti + c * tj;
    }

    for (int32_t i = n - 1; i >= 0; i--) {
        double sum = Qtb[i];
        int32_t j1 = (i + ku + kl < n) ? i + ku + kl : n - 1;
        for (int32_t j = i + 1; j <= j1; j++) sum -= R[(size_t)i * n + j] * x[j];
        x[i] = sum / R[(size_t)i * n + i];
    }

    double res_sq = 0.0;
    for (int32_t i = 0; i < n; i++) {
        double ax = 0.0;
        int32_t j0 = (i - kl > 0) ? i - kl : 0;
        int32_t j1 = (i + ku < n - 1) ? i + ku : n - 1;
        for (int32_t j = j0; j <= j1; j++) ax += A[(size_t)i * n + j] * x[j];
        double d = ax - b[i];
        res_sq += d * d;
    }

    size_t qlen = (size_t)n + 2u;
    uint64_t *qbuf = (uint64_t *)glorp_malloc(qlen * sizeof(uint64_t));
    for (int32_t i = 0; i < n; i++) {
        qbuf[i] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(x[i] * 1e6);
    }
    qbuf[n] = (uint64_t)(uint32_t)nrots;
    qbuf[n + 1] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(sqrt(res_sq) * 1e9);

    return XXH64(qbuf, qlen * sizeof(uint64_t), seed);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h1 = run_tall_qr(96, 32, 0x8a5cd789635d2911ULL);
    uint64_t h2 = run_banded_qr(96, 4, 4, 0x4b1d02ef9c7311a5ULL);
    uint64_t pair[2] = {h1, h2};
    return XXH64(pair, sizeof(pair), 0xfeedface9911ULL);
}

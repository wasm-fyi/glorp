#include "seif.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static void unregister_col_from_rows(SeifState *s, int32_t col) {
    const int32_t dim = s->dim;
    for (int32_t r = 0; r < dim; r++) {
        if (!s->active_nz[r * dim + col]) continue;
        s->active_nz[r * dim + col] = 0;
        int32_t w = 0;
        for (int32_t k = 0; k < s->row_nnz[r]; k++) {
            int32_t c = s->row_cols[r][k];
            if (c != col) s->row_cols[r][w++] = c;
        }
        s->row_nnz[r] = w;
    }
}

static void register_nz(SeifState *s, int32_t r, int32_t c) {
    if (!s->active_nz[r * s->dim + c] && s->row_nnz[r] < SEIF_MAX_DIM) {
        s->active_nz[r * s->dim + c] = 1;
        s->row_cols[r][s->row_nnz[r]++] = c;
    }
}

void seif_init(SeifState *s, int32_t dim) {
    memset(s, 0, sizeof(*s));
    s->dim = dim;
    s->Lambda = (double *)glorp_calloc((size_t)(dim * dim), sizeof(double));
    s->active_nz = (uint8_t *)glorp_calloc((size_t)(dim * dim), sizeof(uint8_t));
    s->eta = (double *)glorp_calloc((size_t)dim, sizeof(double));
    s->mu = (double *)glorp_calloc((size_t)dim, sizeof(double));
    /* Weak diagonal prior so Lambda stays strictly SPD from t=0 */
    for (int32_t i = 0; i < dim; i++) {
        s->Lambda[i * dim + i] = 0.05;
        register_nz(s, i, i);
    }
}

/* Relaxed-SIMD dot product over n doubles */
static double dot_relaxed(const double *a, const double *b, int32_t n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        acc = wasm_f64x2_relaxed_madd(va, vb, acc);
    }
    double s = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < n) s += a[i] * b[i];
    return s;
}

void seif_add_info(SeifState *s, const int32_t *idx, int32_t k,
                   const double *H_sub, const double *R_inv, const double *innov_lin, int32_t m) {
    /* H_sub: m x k; R_inv: m x m; innov_lin: m (z - h(mu) + H*mu) */
    double Rt_H[8 * 8];
    double info_vec[8];
    for (int32_t r = 0; r < m; r++) {
        double ri_y = 0.0;
        for (int32_t c = 0; c < m; c++) {
            ri_y += R_inv[r * m + c] * innov_lin[c];
        }
        info_vec[r] = ri_y;
        for (int32_t j = 0; j < k; j++) {
            double acc = 0.0;
            for (int32_t c = 0; c < m; c++) {
                acc += R_inv[r * m + c] * H_sub[c * k + j];
            }
            Rt_H[r * k + j] = acc;
        }
    }

    for (int32_t i = 0; i < k; i++) {
        int32_t gi = idx[i];
        double ei = 0.0;
        for (int32_t r = 0; r < m; r++) ei += H_sub[r * k + i] * info_vec[r];
        s->eta[gi] += ei;

        for (int32_t j = 0; j < k; j++) {
            int32_t gj = idx[j];
            double lij = 0.0;
            for (int32_t r = 0; r < m; r++) lij += H_sub[r * k + i] * Rt_H[r * k + j];
            s->Lambda[gi * s->dim + gj] += lij;
            if (fabs(lij) > 1e-12) {
                register_nz(s, gi, gj);
            }
        }
    }
    s->updates_applied++;
}

void seif_marginalize_block(SeifState *s, int32_t start_col, int32_t bdim) {
    /* Exact Schur complement marginalization of block B = [start_col .. start_col+bdim)
       while retaining sparsity via magnitude thresholding (SEIF Markov blanket pruning). */
    const int32_t dim = s->dim;
    double B[4 * 4];
    double B_inv[4 * 4];
    for (int32_t i = 0; i < bdim; i++) {
        for (int32_t j = 0; j < bdim; j++) {
            B[i * bdim + j] = s->Lambda[(start_col + i) * dim + (start_col + j)];
        }
        B[i * bdim + i] += 1e-6;
    }

    /* Gauss-Jordan inverse on small bdim <= 4 block */
    memset(B_inv, 0, sizeof(B_inv));
    for (int32_t i = 0; i < bdim; i++) B_inv[i * bdim + i] = 1.0;
    for (int32_t col = 0; col < bdim; col++) {
        double piv = B[col * bdim + col];
        if (fabs(piv) < 1e-12) return;
        double inv_p = 1.0 / piv;
        for (int32_t j = 0; j < bdim; j++) {
            B[col * bdim + j] *= inv_p;
            B_inv[col * bdim + j] *= inv_p;
        }
        for (int32_t r = 0; r < bdim; r++) {
            if (r == col) continue;
            double f = B[r * bdim + col];
            for (int32_t j = 0; j < bdim; j++) {
                B[r * bdim + j] -= f * B[col * bdim + j];
                B_inv[r * bdim + j] -= f * B_inv[col * bdim + j];
            }
        }
    }

    /* Find Markov blanket neighbors of the marginalized block */
    int32_t mb[SEIF_MAX_DIM];
    int32_t mb_cnt = 0;
    uint8_t in_mb[SEIF_MAX_DIM];
    memset(in_mb, 0, sizeof(in_mb));
    for (int32_t bi = 0; bi < bdim; bi++) {
        int32_t r = start_col + bi;
        for (int32_t k = 0; k < s->row_nnz[r]; k++) {
            int32_t c = s->row_cols[r][k];
            if (c < start_col || c >= start_col + bdim) {
                if (!in_mb[c] && fabs(s->Lambda[r * dim + c]) > 1e-9) {
                    in_mb[c] = 1;
                    mb[mb_cnt++] = c;
                }
            }
        }
    }

    /* Schur update over Markov blanket A: Lambda_AA -= Lambda_AB * B^-1 * Lambda_BA */
    for (int32_t ia = 0; ia < mb_cnt; ia++) {
        int32_t a = mb[ia];
        double tmp[4];
        for (int32_t j = 0; j < bdim; j++) {
            double acc = 0.0;
            for (int32_t k = 0; k < bdim; k++) {
                acc += s->Lambda[a * dim + (start_col + k)] * B_inv[k * bdim + j];
            }
            tmp[j] = acc;
        }
        double d_eta = 0.0;
        for (int32_t j = 0; j < bdim; j++) {
            d_eta += tmp[j] * s->eta[start_col + j];
        }
        s->eta[a] -= d_eta;

        for (int32_t ib = 0; ib < mb_cnt; ib++) {
            int32_t b = mb[ib];
            double delta = 0.0;
            for (int32_t j = 0; j < bdim; j++) {
                delta += tmp[j] * s->Lambda[(start_col + j) * dim + b];
            }
            s->Lambda[a * dim + b] -= delta;
            if (fabs(delta) > 1e-7) register_nz(s, a, b);
        }
    }

    /* Reset marginalized block to decoupled prior slot for reuse */
    for (int32_t i = 0; i < bdim; i++) {
        int32_t r = start_col + i;
        unregister_col_from_rows(s, r);
        for (int32_t c = 0; c < dim; c++) {
            s->Lambda[r * dim + c] = 0.0;
            s->Lambda[c * dim + r] = 0.0;
            s->active_nz[r * dim + c] = 0;
        }
        s->Lambda[r * dim + r] = 1.0;
        s->eta[r] = s->mu[r];
        s->row_nnz[r] = 0;
        register_nz(s, r, r);
    }
    s->marginalizations++;
}

static void sparse_matvec(const SeifState *s, const double *x, double *y) {
    const int32_t dim = s->dim;
    for (int32_t r = 0; r < dim; r++) {
        double acc = 0.0;
        const double *row = &s->Lambda[r * dim];
        const int32_t nnz = s->row_nnz[r];
        for (int32_t k = 0; k < nnz; k++) {
            int32_t c = s->row_cols[r][k];
            acc += row[c] * x[c];
        }
        y[r] = acc;
    }
}

typedef struct {
    SeifState *s;
    double *r;
    double *z;
    double *p;
    double *Ap;
    double *diag_inv;
    double rz_old;
    double tol2;
    int32_t max_iters;
    int32_t iters_done;
} PcgCtx;

__attribute__((noinline)) static int32_t pcg_step_odd(PcgCtx *ctx, int32_t iter);

static inline int32_t pcg_iteration_body(PcgCtx *ctx) {
    const int32_t dim = ctx->s->dim;
    sparse_matvec(ctx->s, ctx->p, ctx->Ap);
    double pAp = dot_relaxed(ctx->p, ctx->Ap, dim);
    if (!(pAp > 1e-18)) return 1;
    double alpha = ctx->rz_old / pAp;

    for (int32_t i = 0; i < dim; i++) {
        ctx->s->mu[i] += alpha * ctx->p[i];
        ctx->r[i] -= alpha * ctx->Ap[i];
    }
    double r_norm2 = dot_relaxed(ctx->r, ctx->r, dim);
    if (r_norm2 < ctx->tol2) return 1;

    for (int32_t i = 0; i < dim; i++) {
        ctx->z[i] = ctx->diag_inv[i] * ctx->r[i];
    }
    double rz_new = dot_relaxed(ctx->r, ctx->z, dim);
    double beta = rz_new / (ctx->rz_old + 1e-30);
    for (int32_t i = 0; i < dim; i++) {
        ctx->p[i] = ctx->z[i] + beta * ctx->p[i];
    }
    ctx->rz_old = rz_new;
    return 0;
}

__attribute__((noinline)) static int32_t pcg_step_even(PcgCtx *ctx, int32_t iter) {
    if (iter >= ctx->max_iters) return iter;
    ctx->iters_done = iter + 1;
    if (pcg_iteration_body(ctx)) return ctx->iters_done;
    __attribute__((musttail))
    return pcg_step_odd(ctx, iter + 1);
}

__attribute__((noinline)) static int32_t pcg_step_odd(PcgCtx *ctx, int32_t iter) {
    if (iter >= ctx->max_iters) return iter;
    ctx->iters_done = iter + 1;
    if (pcg_iteration_body(ctx)) return ctx->iters_done;
    __attribute__((musttail))
    return pcg_step_even(ctx, iter + 1);
}

int32_t seif_recover_mean_pcg(SeifState *s, int32_t max_iters, double tol) {
    const int32_t dim = s->dim;
    double r[SEIF_MAX_DIM], z[SEIF_MAX_DIM], p[SEIF_MAX_DIM], Ap[SEIF_MAX_DIM], diag_inv[SEIF_MAX_DIM];

    sparse_matvec(s, s->mu, Ap);
    for (int32_t i = 0; i < dim; i++) {
        double d = s->Lambda[i * dim + i];
        diag_inv[i] = (fabs(d) > 1e-12) ? (1.0 / d) : 1.0;
        r[i] = s->eta[i] - Ap[i];
        z[i] = diag_inv[i] * r[i];
        p[i] = z[i];
    }

    PcgCtx ctx;
    ctx.s = s;
    ctx.r = r;
    ctx.z = z;
    ctx.p = p;
    ctx.Ap = Ap;
    ctx.diag_inv = diag_inv;
    ctx.rz_old = dot_relaxed(r, z, dim);
    ctx.tol2 = tol * tol;
    ctx.max_iters = max_iters;
    ctx.iters_done = 0;

    int32_t iters = pcg_step_even(&ctx, 0);
    s->pcg_iters_total += iters;
    return iters;
}

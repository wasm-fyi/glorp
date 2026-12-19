#include "matting.h"

/* Relaxed-SIMD CSR Sparse Matrix-Vector product: y = A * x */
static void csr_spmv(const CsrMatrix *csr, const double *x, double *y) {
    const int n = csr->n;
    const int *row_ptr = csr->row_ptr;
    const int *col_idx = csr->col_idx;
    const double *val = csr->val;

    for (int i = 0; i < n; i++) {
        int start = row_ptr[i];
        int end = row_ptr[i + 1];
        v128_t acc = wasm_f64x2_splat(0.0);
        int k = start;
        for (; k + 2 <= end; k += 2) {
            v128_t va = wasm_v128_load(val + k);
            v128_t vx = wasm_f64x2_make(x[col_idx[k]], x[col_idx[k + 1]]);
            acc = wasm_f64x2_relaxed_madd(va, vx, acc);
        }
        double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
        if (k < end) {
            sum += val[k] * x[col_idx[k]];
        }
        y[i] = sum;
    }
}

/* Relaxed-SIMD dot product <a, b> */
static double vec_dot(const double *a, const double *b, int n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f64x2_relaxed_madd(va, vb, acc);
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < n) sum += a[i] * b[i];
    return sum;
}

/* Relaxed-SIMD fused PCG update: x += alpha * p, r -= alpha * Ap, z = diag_inv * r, returns <r, z> and <r, r> */
static void pcg_update_xrz(double *x, double *r, double *z,
                           const double *p, const double *Ap, const double *diag_inv,
                           int n, double alpha, double *rz_out, double *rr_out) {
    v128_t v_a = wasm_f64x2_splat(alpha);
    v128_t acc_rz = wasm_f64x2_splat(0.0);
    v128_t acc_rr = wasm_f64x2_splat(0.0);

    int i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t vx = wasm_v128_load(x + i);
        v128_t vp = wasm_v128_load(p + i);
        vx = wasm_f64x2_relaxed_madd(v_a, vp, vx);
        wasm_v128_store(x + i, vx);

        v128_t vr = wasm_v128_load(r + i);
        v128_t vAp = wasm_v128_load(Ap + i);
        vr = wasm_f64x2_relaxed_nmadd(v_a, vAp, vr);
        wasm_v128_store(r + i, vr);

        v128_t vd = wasm_v128_load(diag_inv + i);
        v128_t vz = wasm_f64x2_mul(vr, vd);
        wasm_v128_store(z + i, vz);

        acc_rz = wasm_f64x2_relaxed_madd(vr, vz, acc_rz);
        acc_rr = wasm_f64x2_relaxed_madd(vr, vr, acc_rr);
    }

    double rz = wasm_f64x2_extract_lane(acc_rz, 0) + wasm_f64x2_extract_lane(acc_rz, 1);
    double rr = wasm_f64x2_extract_lane(acc_rr, 0) + wasm_f64x2_extract_lane(acc_rr, 1);
    if (i < n) {
        x[i] += alpha * p[i];
        r[i] -= alpha * Ap[i];
        z[i] = r[i] * diag_inv[i];
        rz += r[i] * z[i];
        rr += r[i] * r[i];
    }
    *rz_out = rz;
    *rr_out = rr;
}

/* Relaxed-SIMD search direction update: p = z + beta * p */
static void pcg_update_p(double *p, const double *z, int n, double beta) {
    v128_t v_b = wasm_f64x2_splat(beta);
    int i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t vp = wasm_v128_load(p + i);
        v128_t vz = wasm_v128_load(z + i);
        vp = wasm_f64x2_relaxed_madd(v_b, vp, vz);
        wasm_v128_store(p + i, vp);
    }
    if (i < n) {
        p[i] = z[i] + beta * p[i];
    }
}

typedef struct {
    const CsrMatrix *csr;
    double *x;
    double *r;
    double *z;
    double *p;
    double *Ap;
    double tol_sq;
    int max_iters;
    double final_rr;
    double cur_pAp;
} PcgState;

/* Wasm 3.0 mutually tail-recursive (`return_call`) Preconditioned Conjugate Gradient driver */
__attribute__((noinline))
static int pcg_update_tail(PcgState *st, int iter, double rz_old);

__attribute__((noinline))
static int pcg_iterate_tail(PcgState *st, int iter, double rz_old) {
    if (iter >= st->max_iters || rz_old <= 1e-30) {
        return iter;
    }

    csr_spmv(st->csr, st->p, st->Ap);
    double pAp = vec_dot(st->p, st->Ap, st->csr->n);
    if (pAp <= 1e-30) {
        return iter;
    }

    st->cur_pAp = pAp;
    __attribute__((musttail))
    return pcg_update_tail(st, iter, rz_old);
}

__attribute__((noinline))
static int pcg_update_tail(PcgState *st, int iter, double rz_old) {
    double alpha = rz_old / st->cur_pAp;
    double rz_new = 0.0;
    double rr_new = 0.0;
    pcg_update_xrz(st->x, st->r, st->z, st->p, st->Ap, st->csr->diag_inv,
                   st->csr->n, alpha, &rz_new, &rr_new);
    st->final_rr = rr_new;

    if (rr_new <= st->tol_sq) {
        return iter + 1;
    }

    double beta = rz_new / rz_old;
    pcg_update_p(st->p, st->z, st->csr->n, beta);

    __attribute__((musttail))
    return pcg_iterate_tail(st, iter + 1, rz_new);
}

void matting_solve_pcg(const CsrMatrix *csr, const double *rhs, double *alpha, PcgStats *stats) {
    const int n = csr->n;
    double *r = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *z = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *p = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *Ap = (double *)glorp_malloc((size_t)n * sizeof(double));

    /* Initialize x_0 = 0.5 on unknown, exact 0/1 on known (rhs / lambda) for warm start */
    for (int i = 0; i < n; i++) {
        alpha[i] = (rhs[i] > 0.0) ? 1.0 : 0.0;
    }

    csr_spmv(csr, alpha, Ap);
    double rz0 = 0.0;
    double rr0 = 0.0;
    double bb = 0.0;
    for (int i = 0; i < n; i++) {
        r[i] = rhs[i] - Ap[i];
        z[i] = r[i] * csr->diag_inv[i];
        p[i] = z[i];
        rz0 += r[i] * z[i];
        rr0 += r[i] * r[i];
        bb += rhs[i] * rhs[i];
    }

    PcgState st;
    st.csr = csr;
    st.x = alpha;
    st.r = r;
    st.z = z;
    st.p = p;
    st.Ap = Ap;
    st.tol_sq = 1e-11 * (bb > 1.0 ? bb : 1.0);
    st.max_iters = MAT_MAX_ITERS;
    st.final_rr = rr0;

    int iters = pcg_iterate_tail(&st, 0, rz0);

    /* Clamp solved alpha to [0, 1] using Relaxed SIMD */
    const v128_t v0 = wasm_f64x2_splat(0.0);
    const v128_t v1 = wasm_f64x2_splat(1.0);
    for (int i = 0; i < n; i += 2) {
        v128_t va = wasm_v128_load(alpha + i);
        va = wasm_f64x2_relaxed_min(wasm_f64x2_relaxed_max(va, v0), v1);
        wasm_v128_store(alpha + i, va);
    }

    stats->iterations = iters;
    stats->initial_res_norm = sqrt(rr0);
    stats->final_res_norm = sqrt(st.final_rr);

    glorp_free(Ap);
    glorp_free(p);
    glorp_free(z);
    glorp_free(r);
}

/* Evaluates matting quadratic smoothness energy alpha^T L alpha (subtracting lambda*D_s term) */
double matting_eval_quadratic(const CsrMatrix *csr, const double *alpha, const uint8_t *trimap) {
    double *Ax = (double *)glorp_malloc((size_t)csr->n * sizeof(double));
    csr_spmv(csr, alpha, Ax);
    double total = vec_dot(alpha, Ax, csr->n);
    double penalty = 0.0;
    for (int i = 0; i < csr->n; i++) {
        if (trimap[i] != TRIMAP_UNKNOWN) {
            penalty += MAT_LAMBDA * alpha[i] * alpha[i];
        }
    }
    glorp_free(Ax);
    return total - penalty;
}

/* Closed-form smoothness-regularized Foreground/Background color unmixing given solved alpha */
void matting_unmix_fg_bg(const MattingProblem *prob, RgbImageD *fg_out, RgbImageD *bg_out) {
    fg_out->width = MAT_W;
    fg_out->height = MAT_H;
    bg_out->width = MAT_W;
    bg_out->height = MAT_H;
    fg_out->r = (double *)glorp_malloc(MAT_N * sizeof(double));
    fg_out->g = (double *)glorp_malloc(MAT_N * sizeof(double));
    fg_out->b = (double *)glorp_malloc(MAT_N * sizeof(double));
    bg_out->r = (double *)glorp_malloc(MAT_N * sizeof(double));
    bg_out->g = (double *)glorp_malloc(MAT_N * sizeof(double));
    bg_out->b = (double *)glorp_malloc(MAT_N * sizeof(double));

    /* Initialize F and B from observed composite I */
    memcpy(fg_out->r, prob->img.r, MAT_N * sizeof(double));
    memcpy(fg_out->g, prob->img.g, MAT_N * sizeof(double));
    memcpy(fg_out->b, prob->img.b, MAT_N * sizeof(double));
    memcpy(bg_out->r, prob->img.r, MAT_N * sizeof(double));
    memcpy(bg_out->g, prob->img.g, MAT_N * sizeof(double));
    memcpy(bg_out->b, prob->img.b, MAT_N * sizeof(double));

    /* 12 Gauss-Seidel iterations solving min ||a*F + (1-a)*B - I||^2 + reg*(|grad F|^2 + |grad B|^2) */
    const double *ch_in[3] = { prob->img.r, prob->img.g, prob->img.b };
    double *ch_fg[3] = { fg_out->r, fg_out->g, fg_out->b };
    double *ch_bg[3] = { bg_out->r, bg_out->g, bg_out->b };
    const double *a = prob->alpha;
    const double smooth_w = 0.08;

    for (int iter = 0; iter < 12; iter++) {
        for (int y = 1; y < MAT_H - 1; y++) {
            for (int x = 1; x < MAT_W - 1; x++) {
                int p = y * MAT_W + x;
                double ap = a[p];
                double oma = 1.0 - ap;

                /* 2x2 normal system for (F_p, B_p):
                 * [ ap^2 + 4*w,  ap*oma     ] [ F ] = [ ap*I + w*sum(F_nb)  ]
                 * [ ap*oma,      oma^2 + 4*w] [ B ]   [ oma*I + w*sum(B_nb) ] */
                double m00 = ap * ap + 4.0 * smooth_w;
                double m01 = ap * oma;
                double m11 = oma * oma + 4.0 * smooth_w;
                double inv_det = 1.0 / (m00 * m11 - m01 * m01);

                int n0 = p - 1, n1 = p + 1, n2 = p - MAT_W, n3 = p + MAT_W;

                for (int c = 0; c < 3; c++) {
                    double ip = ch_in[c][p];
                    double *F = ch_fg[c];
                    double *B = ch_bg[c];
                    double f_nb = F[n0] + F[n1] + F[n2] + F[n3];
                    double b_nb = B[n0] + B[n1] + B[n2] + B[n3];

                    double r0 = ap * ip + smooth_w * f_nb;
                    double r1 = oma * ip + smooth_w * b_nb;

                    F[p] = mat_clampd((m11 * r0 - m01 * r1) * inv_det, 0.0, 1.0);
                    B[p] = mat_clampd((m00 * r1 - m01 * r0) * inv_det, 0.0, 1.0);
                }
            }
        }
    }
}

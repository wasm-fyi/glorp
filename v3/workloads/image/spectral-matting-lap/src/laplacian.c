#include "matting.h"

/* Exact analytic 3x3 symmetric positive-definite inverse via cofactors */
static inline void invert_3x3_sym(double a00, double a01, double a02,
                                  double a11, double a12, double a22,
                                  double inv[6]) {
    double c00 = a11 * a22 - a12 * a12;
    double c01 = -(a01 * a22 - a12 * a02);
    double c02 = a01 * a12 - a11 * a02;
    double c11 = a00 * a22 - a02 * a02;
    double c12 = -(a00 * a12 - a01 * a02);
    double c22 = a00 * a11 - a01 * a01;

    double det = a00 * c00 + a01 * c01 + a02 * c02;
    double inv_det = (fabs(det) > 1e-18) ? (1.0 / det) : 0.0;

    inv[0] = c00 * inv_det; /* 0,0 */
    inv[1] = c01 * inv_det; /* 0,1 */
    inv[2] = c02 * inv_det; /* 0,2 */
    inv[3] = c11 * inv_det; /* 1,1 */
    inv[4] = c12 * inv_det; /* 1,2 */
    inv[5] = c22 * inv_det; /* 2,2 */
}

/* Assembles Levin, Lischinski & Weiss (2008) Closed-Form Matting Laplacian:
 *   L(i, j) = sum_{k | (i,j) in w_k} (delta_ij - (1/|w_k|) * (1 + (I_i - mu_k)^T (Sigma_k + (eps/|w_k|)I)^-1 (I_j - mu_k)))
 * plus scribble constraint system A = L + lambda * D_s, b = lambda * alpha_known,
 * compacted into canonical row-sorted CSR format. */
void matting_assemble_laplacian_csr(const MattingProblem *prob, CsrMatrix *csr, double *rhs_out) {
    /* 5x5 local stencil accumulator: entry (p, dy+2, dx+2) corresponds to column (y+dy, x+dx) */
    double *stencil = (double *)glorp_calloc((size_t)MAT_N * MAT_STENCIL_SZ, sizeof(double));

    const double inv_w = 1.0 / (double)MAT_WIN_SIZE;
    const double reg = MAT_EPS * inv_w;

    const double *img_r = prob->img.r;
    const double *img_g = prob->img.g;
    const double *img_b = prob->img.b;
    const uint8_t *trimap = prob->trimap;

    /* Iterate over every interior 3x3 window w_k */
    for (int ky = 1; ky < MAT_H - 1; ky++) {
        for (int kx = 1; kx < MAT_W - 1; kx++) {
            int win_idx[9];
            int win_x[9];
            int win_y[9];
            bool has_unknown = false;
            int cnt = 0;

            for (int dy = -1; dy <= 1; dy++) {
                int py = ky + dy;
                for (int dx = -1; dx <= 1; dx++) {
                    int px = kx + dx;
                    int p = py * MAT_W + px;
                    win_idx[cnt] = p;
                    win_x[cnt] = px;
                    win_y[cnt] = py;
                    if (trimap[p] == TRIMAP_UNKNOWN) has_unknown = true;
                    cnt++;
                }
            }
            if (!has_unknown) continue;

            /* 1. Compute 3x1 local color mean mu_k */
            double mu_r = 0.0, mu_g = 0.0, mu_b = 0.0;
            for (int i = 0; i < 9; i++) {
                int p = win_idx[i];
                mu_r += img_r[p];
                mu_g += img_g[p];
                mu_b += img_b[p];
            }
            mu_r *= inv_w;
            mu_g *= inv_w;
            mu_b *= inv_w;

            /* 2. Compute centered colors d_i = I_i - mu_k and 3x3 symmetric covariance Sigma_k */
            double dr[9], dg[9], db[9];
            double s00 = 0.0, s01 = 0.0, s02 = 0.0;
            double s11 = 0.0, s12 = 0.0, s22 = 0.0;

            for (int i = 0; i < 9; i++) {
                int p = win_idx[i];
                double r = img_r[p] - mu_r;
                double g = img_g[p] - mu_g;
                double b = img_b[p] - mu_b;
                dr[i] = r;
                dg[i] = g;
                db[i] = b;

                s00 += r * r;
                s01 += r * g;
                s02 += r * b;
                s11 += g * g;
                s12 += g * b;
                s22 += b * b;
            }

            /* 3. Invert (Sigma_k + (eps / |w_k|) * I_3) */
            double invC[6];
            invert_3x3_sym(
                s00 * inv_w + reg, s01 * inv_w,       s02 * inv_w,
                s11 * inv_w + reg, s12 * inv_w,
                s22 * inv_w + reg,
                invC
            );

            /* 4. Precompute v_i = invC * d_i for i = 0..8 */
            double vr[9], vg[9], vb[9];
            for (int i = 0; i < 9; i++) {
                vr[i] = invC[0] * dr[i] + invC[1] * dg[i] + invC[2] * db[i];
                vg[i] = invC[1] * dr[i] + invC[3] * dg[i] + invC[4] * db[i];
                vb[i] = invC[2] * dr[i] + invC[4] * dg[i] + invC[5] * db[i];
            }

            /* 5. Accumulate 9x9 local Laplacian block into 5x5 stencil using Relaxed SIMD FMA */
            const v128_t v_inv_w = wasm_f64x2_splat(-inv_w);
            const v128_t v_one = wasm_f64x2_splat(1.0);

            for (int i = 0; i < 9; i++) {
                int pi = win_idx[i];
                int xi = win_x[i];
                int yi = win_y[i];
                double *row_st = stencil + (size_t)pi * MAT_STENCIL_SZ;

                v128_t vri = wasm_f64x2_splat(vr[i]);
                v128_t vgi = wasm_f64x2_splat(vg[i]);
                v128_t vbi = wasm_f64x2_splat(vb[i]);

                /* Pairwise dot products 2-wide with f64x2.relaxed_madd */
                double vals[9];
                for (int j = 0; j < 8; j += 2) {
                    v128_t djr = wasm_f64x2_make(dr[j], dr[j + 1]);
                    v128_t djg = wasm_f64x2_make(dg[j], dg[j + 1]);
                    v128_t djb = wasm_f64x2_make(db[j], db[j + 1]);
                    v128_t dot = wasm_f64x2_relaxed_madd(vri, djr, v_one);
                    dot = wasm_f64x2_relaxed_madd(vgi, djg, dot);
                    dot = wasm_f64x2_relaxed_madd(vbi, djb, dot);
                    v128_t term = wasm_f64x2_mul(dot, v_inv_w);
                    vals[j]     = wasm_f64x2_extract_lane(term, 0);
                    vals[j + 1] = wasm_f64x2_extract_lane(term, 1);
                }
                vals[8] = -inv_w * (1.0 + vr[i] * dr[8] + vg[i] * dg[8] + vb[i] * db[8]);
                vals[i] += 1.0; /* delta_ij */

                for (int j = 0; j < 9; j++) {
                    int ody = (win_y[j] - yi) + 2;
                    int odx = (win_x[j] - xi) + 2;
                    row_st[ody * MAT_STENCIL_D + odx] += vals[j];
                }
            }
        }
    }

    /* 6. Add scribble data-term constraint (lambda * D_s) and build RHS (lambda * alpha_known) */
    for (int p = 0; p < MAT_N; p++) {
        double *row_st = stencil + (size_t)p * MAT_STENCIL_SZ;
        if (trimap[p] == TRIMAP_FG) {
            row_st[2 * MAT_STENCIL_D + 2] += MAT_LAMBDA;
            rhs_out[p] = MAT_LAMBDA;
        } else if (trimap[p] == TRIMAP_BG) {
            row_st[2 * MAT_STENCIL_D + 2] += MAT_LAMBDA;
            rhs_out[p] = 0.0;
        } else {
            /* Tiny Tikhonov stabilizer ensures strict SPD even on isolated degenerate corners */
            row_st[2 * MAT_STENCIL_D + 2] += 1e-8;
            rhs_out[p] = 0.0;
        }
    }

    /* 7. Count exact nonzeros & compact 5x5 stencil into canonical sorted CSR matrix */
    csr->n = MAT_N;
    csr->row_ptr = (int *)glorp_malloc((MAT_N + 1) * sizeof(int));
    csr->diag_inv = (double *)glorp_malloc(MAT_N * sizeof(double));

    int nnz = 0;
    csr->row_ptr[0] = 0;
    for (int y = 0; y < MAT_H; y++) {
        for (int x = 0; x < MAT_W; x++) {
            int p = y * MAT_W + x;
            const double *row_st = stencil + (size_t)p * MAT_STENCIL_SZ;
            for (int dy = -2; dy <= 2; dy++) {
                int ny = y + dy;
                if (ny < 0 || ny >= MAT_H) continue;
                for (int dx = -2; dx <= 2; dx++) {
                    int nx = x + dx;
                    if (nx < 0 || nx >= MAT_W) continue;
                    double v = row_st[(dy + 2) * MAT_STENCIL_D + (dx + 2)];
                    if (v != 0.0) nnz++;
                }
            }
            csr->row_ptr[p + 1] = nnz;
        }
    }

    csr->nnz = nnz;
    csr->col_idx = (int *)glorp_malloc((size_t)nnz * sizeof(int));
    csr->val = (double *)glorp_malloc((size_t)nnz * sizeof(double));

    int pos = 0;
    for (int y = 0; y < MAT_H; y++) {
        for (int x = 0; x < MAT_W; x++) {
            int p = y * MAT_W + x;
            const double *row_st = stencil + (size_t)p * MAT_STENCIL_SZ;
            double diag = row_st[2 * MAT_STENCIL_D + 2];
            csr->diag_inv[p] = (fabs(diag) > 1e-12) ? (1.0 / diag) : 1.0;

            for (int dy = -2; dy <= 2; dy++) {
                int ny = y + dy;
                if (ny < 0 || ny >= MAT_H) continue;
                for (int dx = -2; dx <= 2; dx++) {
                    int nx = x + dx;
                    if (nx < 0 || nx >= MAT_W) continue;
                    double v = row_st[(dy + 2) * MAT_STENCIL_D + (dx + 2)];
                    if (v != 0.0) {
                        csr->col_idx[pos] = ny * MAT_W + nx;
                        csr->val[pos] = v;
                        pos++;
                    }
                }
            }
        }
    }

    glorp_free(stencil);
}

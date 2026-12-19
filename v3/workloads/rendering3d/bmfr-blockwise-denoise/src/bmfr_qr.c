#include "bmfr.h"
#include <wasm_simd128.h>
#include <string.h>

/* 16 column-major arrays of 1024 floats each (aligned for SIMD128/relaxed-SIMD) */
typedef struct {
    float cols[BMFR_COLS][BMFR_BLK_PIX] __attribute__((aligned(16)));
    float orig_feats[BMFR_FEATS][BMFR_BLK_PIX] __attribute__((aligned(16)));
    float r_diag[BMFR_FEATS];
    float weights[3][BMFR_FEATS];
} BmfrWorkspace;

/* SIMD128 dot product over rows [row_start .. BMFR_BLK_PIX) of two 1024-float columns */
static float simd_col_dot(const float *a, const float *b, int row_start) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int r = row_start;
    /* Align to multiple of 4 */
    float tail = 0.0f;
    while (r < BMFR_BLK_PIX && (r & 3) != 0) {
        tail += a[r] * b[r];
        r++;
    }
    for (; r + 3 < BMFR_BLK_PIX; r += 4) {
        v128_t va = wasm_v128_load(&a[r]);
        v128_t vb = wasm_v128_load(&b[r]);
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(va, vb));
    }
    return tail +
           wasm_f32x4_extract_lane(acc, 0) +
           wasm_f32x4_extract_lane(acc, 1) +
           wasm_f32x4_extract_lane(acc, 2) +
           wasm_f32x4_extract_lane(acc, 3);
}

/* Applies Householder reflector v (stored in col[k] from row k..1023) to col[j]:
 *   col_j[r] -= tau * (v^T col_j) * v[r]
 * Uses Wasm 3.0 relaxed-SIMD i32x4_relaxed_laneselect to mask prefix rows < k.
 */
static void apply_householder_col(
    const float *v,
    float *col_j,
    int k,
    float inv_v_norm2
) {
    float dot = simd_col_dot(v, col_j, k);
    float scale = 2.0f * dot * inv_v_norm2;
    v128_t v_sc = wasm_f32x4_splat(scale);

    int r = k & ~3;
    v128_t idx = wasm_i32x4_make(r, r + 1, r + 2, r + 3);
    v128_t vk = wasm_i32x4_splat(k);
    v128_t v_step = wasm_i32x4_splat(4);
    v128_t v_zero = wasm_f32x4_splat(0.0f);

    for (; r < BMFR_BLK_PIX; r += 4) {
        v128_t mask = wasm_i32x4_ge(idx, vk);
        v128_t vv = wasm_i32x4_relaxed_laneselect(wasm_v128_load(&v[r]), v_zero, mask);
        v128_t cj = wasm_v128_load(&col_j[r]);
        wasm_v128_store(&col_j[r], wasm_f32x4_sub(cj, wasm_f32x4_mul(v_sc, vv)));
        idx = wasm_i32x4_add(idx, v_step);
    }
}

/* Tail-recursive Householder QR factorization across feature columns k = 0 .. BMFR_FEATS-1
 * using Wasm 3.0 tail-call (__attribute__((musttail))).
 */
static void qr_factorize_tail(BmfrWorkspace *ws, int k) {
    if (k >= BMFR_FEATS) return;

    float *col_k = ws->cols[k];
    float norm_sq = simd_col_dot(col_k, col_k, k);

    /* Branch-hinted rank/variance check in WAT */
    if (!bmfr_hint_col_active(norm_sq, 1.0e-7f)) {
        ws->r_diag[k] = 0.0f;
        bmfr_zero_col(col_k);
        __attribute__((musttail)) return qr_factorize_tail(ws, k + 1);
    }

    float norm = sqrtf(norm_sq);
    float x0 = col_k[k];
    float alpha = (x0 >= 0.0f) ? -norm : norm;
    ws->r_diag[k] = alpha;

    /* Form Householder vector v in-place in col_k[k..] */
    col_k[k] = x0 - alpha;
    float v_norm2 = norm_sq - x0 * x0 + col_k[k] * col_k[k];
    if (v_norm2 > 1.0e-12f) {
        float inv_vn2 = 1.0f / v_norm2;
        for (int j = k + 1; j < BMFR_COLS; j++) {
            apply_householder_col(col_k, ws->cols[j], k, inv_vn2);
        }
    }
    __attribute__((musttail)) return qr_factorize_tail(ws, k + 1);
}

static void normalize_feature_column(float *col, float *orig_copy) {
    float vmin = col[0], vmax = col[0];
    for (int i = 1; i < BMFR_BLK_PIX; i++) {
        if (col[i] < vmin) vmin = col[i];
        if (col[i] > vmax) vmax = col[i];
    }
    float span = vmax - vmin;
    if (span < 1.0e-4f) {
        for (int i = 0; i < BMFR_BLK_PIX; i++) {
            col[i] = 0.0f;
            orig_copy[i] = 0.0f;
        }
        return;
    }
    float inv = 1.0f / span;
    for (int i = 0; i < BMFR_BLK_PIX; i++) {
        float v = (col[i] - vmin) * inv;
        col[i] = v;
        orig_copy[i] = v;
    }
}

void bmfr_denoise_frame(BmfrFrame *f, int off_x, int off_y, float weight) {
    BmfrWorkspace *ws = (BmfrWorkspace *)glorp_malloc(sizeof(BmfrWorkspace));
    int w = f->width;
    int h = f->height;

    for (int by = -off_y; by < h; by += BMFR_BLK) {
        for (int bx = -off_x; bx < w; bx += BMFR_BLK) {
            /* 1. Populate 13 multi-order G-buffer features + 3 noisy RGB columns for 32x32 block */
            for (int ly = 0; ly < BMFR_BLK; ly++) {
                int py = by + ly;
                if (py < 0) py = 0;
                if (py >= h) py = h - 1;
                for (int lx = 0; lx < BMFR_BLK; lx++) {
                    int px = bx + lx;
                    if (px < 0) px = 0;
                    if (px >= w) px = w - 1;

                    int row = ly * BMFR_BLK + lx;
                    size_t pid = (size_t)py * (size_t)w + (size_t)px;
                    float x = f->pos_x[pid], y = f->pos_y[pid], z = f->pos_z[pid];
                    float nx = f->nrm_x[pid], ny = f->nrm_y[pid], nz = f->nrm_z[pid];

                    ws->cols[0][row] = 1.0f;
                    ws->cols[1][row] = nx;
                    ws->cols[2][row] = ny;
                    ws->cols[3][row] = nz;
                    ws->cols[4][row] = x;
                    ws->cols[5][row] = y;
                    ws->cols[6][row] = z;
                    ws->cols[7][row] = x * x;
                    ws->cols[8][row] = y * y;
                    ws->cols[9][row] = z * z;
                    ws->cols[10][row] = x * nx;
                    ws->cols[11][row] = y * ny;
                    ws->cols[12][row] = z * nz;

                    ws->cols[13][row] = f->noisy_r[pid];
                    ws->cols[14][row] = f->noisy_g[pid];
                    ws->cols[15][row] = f->noisy_b[pid];
                }
            }

            /* Keep bias column 0 unnormalized (all 1.0f), normalize features 1..12 */
            memcpy(ws->orig_feats[0], ws->cols[0], BMFR_BLK_PIX * sizeof(float));
            for (int c = 1; c < BMFR_FEATS; c++) {
                normalize_feature_column(ws->cols[c], ws->orig_feats[c]);
            }

            /* 2. Householder QR decomposition using tail-call + relaxed-SIMD */
            qr_factorize_tail(ws, 0);

            /* 3. Back-substitution R * w_c = Q^T * L_c for each RGB channel */
            for (int ch = 0; ch < 3; ch++) {
                float *rhs = ws->cols[BMFR_FEATS + ch];
                float *w_out = ws->weights[ch];
                for (int i = BMFR_FEATS - 1; i >= 0; i--) {
                    if (!bmfr_hint_r_diag_ok(ws->r_diag[i], 1.0e-4f)) {
                        w_out[i] = 0.0f;
                        continue;
                    }
                    float s = rhs[i];
                    for (int j = i + 1; j < BMFR_FEATS; j++) {
                        s -= ws->cols[j][i] * w_out[j];
                    }
                    float val = s / ws->r_diag[i];
                    w_out[i] = val;
                }
            }

            /* 4. Reconstruct denoised irradiance on interior valid pixels and accumulate */
            for (int ly = 0; ly < BMFR_BLK; ly++) {
                int py = by + ly;
                if (py < 0 || py >= h) continue;
                for (int lx = 0; lx < BMFR_BLK; lx++) {
                    int px = bx + lx;
                    if (px < 0 || px >= w) continue;

                    int row = ly * BMFR_BLK + lx;
                    float pr = 0.0f, pg = 0.0f, pb = 0.0f;
                    for (int c = 0; c < BMFR_FEATS; c++) {
                        float fv = ws->orig_feats[c][row];
                        pr += fv * ws->weights[0][c];
                        pg += fv * ws->weights[1][c];
                        pb += fv * ws->weights[2][c];
                    }
                    if (pr < 0.0f) pr = 0.0f;
                    if (pg < 0.0f) pg = 0.0f;
                    if (pb < 0.0f) pb = 0.0f;

                    size_t pid = (size_t)py * (size_t)w + (size_t)px;
                    f->accum_r[pid] += pr * weight;
                    f->accum_g[pid] += pg * weight;
                    f->accum_b[pid] += pb * weight;
                    f->accum_w[pid] += weight;
                }
            }
        }
    }
    glorp_free(ws);
}

void bmfr_finalize_frame(BmfrFrame *f, float *noisy_mse_out, float *denoised_mse_out) {
    size_t n = (size_t)f->width * (size_t)f->height;
    double nmse = 0.0, dmse = 0.0;

    for (size_t i = 0; i < n; i++) {
        float invw = (f->accum_w[i] > 1e-6f) ? (1.0f / f->accum_w[i]) : 1.0f;
        float dr = f->accum_r[i] * invw;
        float dg = f->accum_g[i] * invw;
        float db = f->accum_b[i] * invw;

        double enr = (double)(f->noisy_r[i] - f->ref_r[i]);
        double eng = (double)(f->noisy_g[i] - f->ref_g[i]);
        double enb = (double)(f->noisy_b[i] - f->ref_b[i]);
        nmse += enr * enr + eng * eng + enb * enb;

        double edr = (double)(dr - f->ref_r[i]);
        double edg = (double)(dg - f->ref_g[i]);
        double edb = (double)(db - f->ref_b[i]);
        dmse += edr * edr + edg * edg + edb * edb;

        /* Remodulate albedo + Reinhard tone map for final sRGB framebuffer */
        float rr = dr * f->albedo_r[i];
        float rg = dg * f->albedo_g[i];
        float rb = db * f->albedo_b[i];
        f->out_r[i] = rr / (1.0f + rr);
        f->out_g[i] = rg / (1.0f + rg);
        f->out_b[i] = rb / (1.0f + rb);
    }

    *noisy_mse_out = (float)(nmse / (3.0 * (double)n));
    *denoised_mse_out = (float)(dmse / (3.0 * (double)n));
}

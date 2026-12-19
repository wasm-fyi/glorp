#include "gm_types.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static bool solve_linear_8x8(double A[8][8], double b[8], double x[8]) {
    for (int col = 0; col < 8; col++) {
        int piv = col;
        double max_v = fabs(A[col][col]);
        for (int r = col + 1; r < 8; r++) {
            double v = fabs(A[r][col]);
            if (v > max_v) {
                max_v = v;
                piv = r;
            }
        }
        if (max_v < 1e-11) return false;

        if (piv != col) {
            for (int c = col; c < 8; c++) {
                double t = A[col][c];
                A[col][c] = A[piv][c];
                A[piv][c] = t;
            }
            double tb = b[col];
            b[col] = b[piv];
            b[piv] = tb;
        }

        double inv_piv = 1.0 / A[col][col];
        for (int r = col + 1; r < 8; r++) {
            double f = A[r][col] * inv_piv;
            if (f == 0.0) continue;
            for (int c = col; c < 8; c++) {
                A[r][c] -= f * A[col][c];
            }
            b[r] -= f * b[col];
        }
    }

    for (int r = 7; r >= 0; r--) {
        double s = b[r];
        for (int c = r + 1; c < 8; c++) {
            s -= A[r][c] * x[c];
        }
        x[r] = s / A[r][r];
    }
    return true;
}

static bool compute_4pt_dlt_normalized(
    const float sx[4], const float sy[4],
    const float dx[4], const float dy[4],
    double H_out[9])
{
    // Isotropic Hartley normalization for source & destination 4-point sets
    double cx0 = 0.0, cy0 = 0.0, cx1 = 0.0, cy1 = 0.0;
    for (int i = 0; i < 4; i++) {
        cx0 += sx[i]; cy0 += sy[i];
        cx1 += dx[i]; cy1 += dy[i];
    }
    cx0 *= 0.25; cy0 *= 0.25;
    cx1 *= 0.25; cy1 *= 0.25;

    double d0 = 0.0, d1 = 0.0;
    for (int i = 0; i < 4; i++) {
        double vx0 = sx[i] - cx0, vy0 = sy[i] - cy0;
        double vx1 = dx[i] - cx1, vy1 = dy[i] - cy1;
        d0 += sqrt(vx0 * vx0 + vy0 * vy0);
        d1 += sqrt(vx1 * vx1 + vy1 * vy1);
    }
    if (d0 < 1e-6 || d1 < 1e-6) return false;

    double s0 = (4.0 * 1.4142135623730951) / d0;
    double s1 = (4.0 * 1.4142135623730951) / d1;

    double A[8][8];
    double rhs[8];
    for (int i = 0; i < 4; i++) {
        double u = (sx[i] - cx0) * s0;
        double v = (sy[i] - cy0) * s0;
        double up = (dx[i] - cx1) * s1;
        double vp = (dy[i] - cy1) * s1;

        int r0 = 2 * i;
        int r1 = 2 * i + 1;
        A[r0][0] = u;   A[r0][1] = v;   A[r0][2] = 1.0;
        A[r0][3] = 0.0; A[r0][4] = 0.0; A[r0][5] = 0.0;
        A[r0][6] = -u * up; A[r0][7] = -v * up;
        rhs[r0] = up;

        A[r1][0] = 0.0; A[r1][1] = 0.0; A[r1][2] = 0.0;
        A[r1][3] = u;   A[r1][4] = v;   A[r1][5] = 1.0;
        A[r1][6] = -u * vp; A[r1][7] = -v * vp;
        rhs[r1] = vp;
    }

    double h_norm[8];
    if (!solve_linear_8x8(A, rhs, h_norm)) return false;

    double Hn[9] = {
        h_norm[0], h_norm[1], h_norm[2],
        h_norm[3], h_norm[4], h_norm[5],
        h_norm[6], h_norm[7], 1.0
    };

    // Denormalize: H = inv(T1) * Hn * T0
    double T0[9] = { s0, 0.0, -s0 * cx0,  0.0, s0, -s0 * cy0,  0.0, 0.0, 1.0 };
    double inv_s1 = 1.0 / s1;
    double invT1[9] = { inv_s1, 0.0, cx1,  0.0, inv_s1, cy1,  0.0, 0.0, 1.0 };

    double tmp[9];
    for (int r = 0; r < 3; r++) {
        for (int c = 0; c < 3; c++) {
            tmp[r * 3 + c] =
                Hn[r * 3 + 0] * T0[0 * 3 + c] +
                Hn[r * 3 + 1] * T0[1 * 3 + c] +
                Hn[r * 3 + 2] * T0[2 * 3 + c];
        }
    }
    for (int r = 0; r < 3; r++) {
        for (int c = 0; c < 3; c++) {
            H_out[r * 3 + c] =
                invT1[r * 3 + 0] * tmp[0 * 3 + c] +
                invT1[r * 3 + 1] * tmp[1 * 3 + c] +
                invT1[r * 3 + 2] * tmp[2 * 3 + c];
        }
    }
    if (fabs(H_out[8]) < 1e-9) return false;
    double inv8 = 1.0 / H_out[8];
    for (int k = 0; k < 9; k++) H_out[k] *= inv8;
    return true;
}

/*
 * Wasm 3.0 relaxed-simd 4-wide homography reprojection & inlier scorer.
 */
static int score_homography_relaxed(
    const float *x0, const float *y0,
    const float *x1, const float *y1,
    int n, const double H[9], float thresh_sq)
{
    const v128_t vh0 = wasm_f32x4_splat((float)H[0]);
    const v128_t vh1 = wasm_f32x4_splat((float)H[1]);
    const v128_t vh2 = wasm_f32x4_splat((float)H[2]);
    const v128_t vh3 = wasm_f32x4_splat((float)H[3]);
    const v128_t vh4 = wasm_f32x4_splat((float)H[4]);
    const v128_t vh5 = wasm_f32x4_splat((float)H[5]);
    const v128_t vh6 = wasm_f32x4_splat((float)H[6]);
    const v128_t vh7 = wasm_f32x4_splat((float)H[7]);
    const v128_t vh8 = wasm_f32x4_splat((float)H[8]);
    const v128_t vth = wasm_f32x4_splat(thresh_sq);
    const v128_t v_one = wasm_i32x4_splat(1);
    const v128_t v_zero = wasm_i32x4_splat(0);

    v128_t vinl = wasm_i32x4_splat(0);
    int i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vx0 = wasm_v128_load(&x0[i]);
        v128_t vy0 = wasm_v128_load(&y0[i]);
        v128_t vx1 = wasm_v128_load(&x1[i]);
        v128_t vy1 = wasm_v128_load(&y1[i]);

        v128_t px = wasm_f32x4_relaxed_madd(vh0, vx0, wasm_f32x4_relaxed_madd(vh1, vy0, vh2));
        v128_t py = wasm_f32x4_relaxed_madd(vh3, vx0, wasm_f32x4_relaxed_madd(vh4, vy0, vh5));
        v128_t pw = wasm_f32x4_relaxed_madd(vh6, vx0, wasm_f32x4_relaxed_madd(vh7, vy0, vh8));

        v128_t ex = wasm_f32x4_sub(wasm_f32x4_div(px, pw), vx1);
        v128_t ey = wasm_f32x4_sub(wasm_f32x4_div(py, pw), vy1);
        v128_t err2 = wasm_f32x4_relaxed_madd(ex, ex, wasm_f32x4_mul(ey, ey));

        v128_t mask = wasm_f32x4_lt(err2, vth);
        vinl = wasm_i32x4_add(vinl, wasm_i32x4_relaxed_laneselect(v_one, v_zero, mask));
    }

    int inliers =
        wasm_i32x4_extract_lane(vinl, 0) +
        wasm_i32x4_extract_lane(vinl, 1) +
        wasm_i32x4_extract_lane(vinl, 2) +
        wasm_i32x4_extract_lane(vinl, 3);

    for (; i < n; i++) {
        float w = (float)H[6] * x0[i] + (float)H[7] * y0[i] + (float)H[8];
        if (fabsf(w) < 1e-6f) continue;
        float px = ((float)H[0] * x0[i] + (float)H[1] * y0[i] + (float)H[2]) / w;
        float py = ((float)H[3] * x0[i] + (float)H[4] * y0[i] + (float)H[5]) / w;
        float ex = px - x1[i];
        float ey = py - y1[i];
        if (ex * ex + ey * ey < thresh_sq) inliers++;
    }
    return inliers;
}

static void refine_homography_gn(
    const FeatureMatch *matches, int n, const uint8_t *mask, double H[9])
{
    for (int iter = 0; iter < 6; iter++) {
        double JtJ[8][8] = {};
        double Jtr[8] = {};

        for (int i = 0; i < n; i++) {
            if (!mask[i]) continue;
            double x = matches[i].x0;
            double y = matches[i].y0;
            double xd = matches[i].x1;
            double yd = matches[i].y1;

            double num_x = H[0] * x + H[1] * y + H[2];
            double num_y = H[3] * x + H[4] * y + H[5];
            double denom = H[6] * x + H[7] * y + 1.0;
            if (fabs(denom) < 1e-7) continue;

            double inv_d = 1.0 / denom;
            double px = num_x * inv_d;
            double py = num_y * inv_d;
            double rx = xd - px;
            double ry = yd - py;

            double jx[8] = { x * inv_d, y * inv_d, inv_d, 0, 0, 0, -px * x * inv_d, -px * y * inv_d };
            double jy[8] = { 0, 0, 0, x * inv_d, y * inv_d, inv_d, -py * x * inv_d, -py * y * inv_d };

            for (int r = 0; r < 8; r++) {
                Jtr[r] += jx[r] * rx + jy[r] * ry;
                for (int c = 0; c < 8; c++) {
                    JtJ[r][c] += jx[r] * jx[c] + jy[r] * jy[c];
                }
            }
        }
        for (int k = 0; k < 8; k++) JtJ[k][k] += 1e-6;

        double delta[8];
        if (!solve_linear_8x8(JtJ, Jtr, delta)) break;
        for (int k = 0; k < 8; k++) H[k] += delta[k];
    }
}

/*
 * Tail-recursive RANSAC trial loop using Wasm 3.0 return_call (musttail).
 */
struct RansacCtx {
    const FeatureMatch *matches;
    const float *x0;
    const float *y0;
    const float *x1;
    const float *y1;
    int n;
    float thresh_sq;
    int max_trials;
    uint64_t rng;
    int best_inliers;
    double best_H[9];
};

static void ransac_trial_tail(RansacCtx *ctx, int trial) {
    if (trial >= ctx->max_trials) return;

    int idx[4];
    for (int k = 0; k < 4; k++) {
        bool dup;
        do {
            dup = false;
            idx[k] = (int)(glorp_splitmix64(&ctx->rng) % (uint64_t)ctx->n);
            for (int p = 0; p < k; p++) {
                if (idx[p] == idx[k]) { dup = true; break; }
            }
        } while (dup);
    }

    float sx[4], sy[4], dx[4], dy[4];
    for (int k = 0; k < 4; k++) {
        sx[k] = ctx->x0[idx[k]];
        sy[k] = ctx->y0[idx[k]];
        dx[k] = ctx->x1[idx[k]];
        dy[k] = ctx->y1[idx[k]];
    }

    double Hcand[9];
    if (compute_4pt_dlt_normalized(sx, sy, dx, dy, Hcand)) {
        int inl = score_homography_relaxed(ctx->x0, ctx->y0, ctx->x1, ctx->y1, ctx->n, Hcand, ctx->thresh_sq);
        if (inl > ctx->best_inliers) {
            ctx->best_inliers = inl;
            for (int k = 0; k < 9; k++) ctx->best_H[k] = Hcand[k];
        }
    }

    __attribute__((musttail))
    return ransac_trial_tail(ctx, trial + 1);
}

Homography estimate_homography_ransac(
    const FeatureMatch *matches,
    int n_matches,
    uint8_t *inlier_mask,
    int max_trials)
{
    Homography out = {};
    out.h[0] = 1.0; out.h[4] = 1.0; out.h[8] = 1.0;
    if (n_matches < 4) return out;

    float *x0 = (float *)glorp_malloc((size_t)n_matches * sizeof(float));
    float *y0 = (float *)glorp_malloc((size_t)n_matches * sizeof(float));
    float *x1 = (float *)glorp_malloc((size_t)n_matches * sizeof(float));
    float *y1 = (float *)glorp_malloc((size_t)n_matches * sizeof(float));
    for (int i = 0; i < n_matches; i++) {
        x0[i] = matches[i].x0;
        y0[i] = matches[i].y0;
        x1[i] = matches[i].x1;
        y1[i] = matches[i].y1;
    }

    RansacCtx ctx = {};
    ctx.matches = matches;
    ctx.x0 = x0; ctx.y0 = y0; ctx.x1 = x1; ctx.y1 = y1;
    ctx.n = n_matches;
    ctx.thresh_sq = 4.5f;
    ctx.max_trials = max_trials;
    ctx.rng = 0x9E3779B97F4A7C15ULL ^ (uint64_t)n_matches;
    ctx.best_inliers = -1;
    ctx.best_H[0] = 1.0; ctx.best_H[4] = 1.0; ctx.best_H[8] = 1.0;

    ransac_trial_tail(&ctx, 0);

    // Build consensus mask & run Gauss-Newton refinement
    int inliers = 0;
    for (int i = 0; i < n_matches; i++) {
        double w = ctx.best_H[6] * x0[i] + ctx.best_H[7] * y0[i] + ctx.best_H[8];
        if (fabs(w) > 1e-6) {
            double px = (ctx.best_H[0] * x0[i] + ctx.best_H[1] * y0[i] + ctx.best_H[2]) / w;
            double py = (ctx.best_H[3] * x0[i] + ctx.best_H[4] * y0[i] + ctx.best_H[5]) / w;
            double ex = px - x1[i];
            double ey = py - y1[i];
            if (ex * ex + ey * ey < (double)ctx.thresh_sq) {
                inlier_mask[i] = 1;
                inliers++;
                continue;
            }
        }
        inlier_mask[i] = 0;
    }

    if (inliers >= 4) {
        refine_homography_gn(matches, n_matches, inlier_mask, ctx.best_H);
    }

    double err_sum = 0.0;
    inliers = 0;
    for (int i = 0; i < n_matches; i++) {
        double w = ctx.best_H[6] * x0[i] + ctx.best_H[7] * y0[i] + ctx.best_H[8];
        if (fabs(w) > 1e-6) {
            double px = (ctx.best_H[0] * x0[i] + ctx.best_H[1] * y0[i] + ctx.best_H[2]) / w;
            double py = (ctx.best_H[3] * x0[i] + ctx.best_H[4] * y0[i] + ctx.best_H[5]) / w;
            double e2 = (px - x1[i]) * (px - x1[i]) + (py - y1[i]) * (py - y1[i]);
            if (e2 < (double)ctx.thresh_sq) {
                inlier_mask[i] = 1;
                err_sum += sqrt(e2);
                inliers++;
                continue;
            }
        }
        inlier_mask[i] = 0;
    }

    for (int k = 0; k < 9; k++) out.h[k] = ctx.best_H[k];
    out.inliers = inliers;
    out.mean_err = inliers > 0 ? (err_sum / (double)inliers) : 999.0;
    return out;
}

#include "fsr1.h"
#include <math.h>

/*
 * Accumulate directional gradient (dirX, dirY) and edge feature length
 * from one 3x3 cross around a bilinear sub-quad sample.
 */
static inline void easu_tap_dir(
    float *dirX, float *dirY, float *len,
    float pi, float bi, float ci,
    float lob, float clp,
    float weight
) {
    /*
     * Gradient along X: (c - p) and (p - b) -> combined edge energy
     * Wait: standard EASU uses (luma(right) - luma(left)) and (luma(down) - luma(up)).
     * Here pi = center, left/right or up/down passed as bi, ci; we compute symmetric gradient.
     */
    float dc = ci - pi;
    float db = pi - bi;
    float dx = ci - bi;
    float lenX = fabsf(dx);
    float lenX_clamped = lenX > 1e-5f ? lenX : 1e-5f;
    float dX = dx * weight;
    float maxD = fabsf(dc) > fabsf(db) ? fabsf(dc) : fabsf(db);
    float s = maxD > 1e-5f ? fabsf(dx) / maxD : 0.0f;
    s = fsr1_clampf(s, 0.0f, 1.0f);
    *dirX += dX;
    *len += (s * s) * weight;
    (void)lob;
    (void)clp;
    (void)lenX_clamped;
}

static inline void easu_set(
    float *dirX, float *dirY, float *len,
    float w,
    float lA, float lB, float lC, float lD, float lE
) {
    /*
     * 5-tap cross around center lC:
     *       lA (top)
     *  lB   lC   lD
     *       lE (bottom)
     */
    float lenX = fabsf(lD - lB);
    float dir_x = lD - lB;
    float maxX = fabsf(lD - lC) > fabsf(lC - lB) ? fabsf(lD - lC) : fabsf(lC - lB);
    float sx = maxX > 1e-5f ? fsr1_clampf(lenX / maxX, 0.0f, 1.0f) : 0.0f;
    *dirX += dir_x * w;
    *len += (sx * sx) * w;

    float lenY = fabsf(lE - lA);
    float dir_y = lE - lA;
    float maxY = fabsf(lE - lC) > fabsf(lC - lA) ? fabsf(lE - lC) : fabsf(lC - lA);
    float sy = maxY > 1e-5f ? fsr1_clampf(lenY / maxY, 0.0f, 1.0f) : 0.0f;
    *dirY += dir_y * w;
    *len += (sy * sy) * w;
    (void)easu_tap_dir;
}

/*
 * 12-tap elliptical Lanczos-2 approximation kernel from AMD FidelityFX FSR1 EASU:
 *   w(d2) = (25/16 * (2/5 * d2 - 1)^2 - 9/16) * (lob * d2 - 1)^2
 * where d2 is clamped to [0, clp] so negative lobes remain bounded.
 */
static inline float easu_lanczos_weight(float off_x, float off_y, float dirX, float dirY,
                                        float lob, float clp, float stretch_x, float stretch_y) {
    /* Rotate offset into edge-aligned coordinate frame */
    float rx = off_x * dirX + off_y * dirY;
    float ry = off_x * (-dirY) + off_y * dirX;
    rx *= stretch_x;
    ry *= stretch_y;
    float d2 = rx * rx + ry * ry;
    if (d2 > clp) d2 = clp;
    float wB = 0.4f * d2 - 1.0f;
    float wA = lob * d2 - 1.0f;
    wB *= wB;
    wA *= wA;
    wB = (25.0f / 16.0f) * wB - (9.0f / 16.0f);
    return wB * wA;
}

static inline v128_t load_texel(const FsrFrame *src, int32_t x, int32_t y) {
    int32_t cx = fsr1_clampi(x, 0, src->width - 1);
    int32_t cy = fsr1_clampi(y, 0, src->height - 1);
    return wasm_v128_load(&src->rgba[(size_t)(cy * src->width + cx) * 4u]);
}

void fsr1_easu_upscale(const FsrFrame *src, FsrFrame *dst) {
    const float scaleX = (float)src->width / (float)dst->width;
    const float scaleY = (float)src->height / (float)dst->height;

    for (int32_t dy = 0; dy < dst->height; dy++) {
        float fy_src = ((float)dy + 0.5f) * scaleY - 0.5f;
        int32_t iy = (int32_t)floorf(fy_src);
        float py = fy_src - (float)iy;

        for (int32_t dx = 0; dx < dst->width; dx++) {
            float fx_src = ((float)dx + 0.5f) * scaleX - 0.5f;
            int32_t ix = (int32_t)floorf(fx_src);
            float px = fx_src - (float)ix;

            /*
             * 12-tap EASU footprint (4x4 minus the 4 outer corners):
             *       b   c
             *   e   f   g   h
             *   i   j   k   l
             *       n   o
             */
            v128_t tb = load_texel(src, ix + 0, iy - 1);
            v128_t tc = load_texel(src, ix + 1, iy - 1);
            v128_t te = load_texel(src, ix - 1, iy + 0);
            v128_t tf = load_texel(src, ix + 0, iy + 0);
            v128_t tg = load_texel(src, ix + 1, iy + 0);
            v128_t th = load_texel(src, ix + 2, iy + 0);
            v128_t ti = load_texel(src, ix - 1, iy + 1);
            v128_t tj = load_texel(src, ix + 0, iy + 1);
            v128_t tk = load_texel(src, ix + 1, iy + 1);
            v128_t tl = load_texel(src, ix + 2, iy + 1);
            v128_t tn = load_texel(src, ix + 0, iy + 2);
            v128_t to = load_texel(src, ix + 1, iy + 2);

            float lb = fsr1_luma(tb), lc = fsr1_luma(tc);
            float le = fsr1_luma(te), lf = fsr1_luma(tf), lg = fsr1_luma(tg), lh = fsr1_luma(th);
            float li = fsr1_luma(ti), lj = fsr1_luma(tj), lk = fsr1_luma(tk), ll = fsr1_luma(tl);
            float ln = fsr1_luma(tn), lo = fsr1_luma(to);

            /* Accumulate bilinearly-weighted edge direction and feature strength */
            float dirX = 0.0f, dirY = 0.0f, len = 0.0f;
            float w00 = (1.0f - px) * (1.0f - py);
            float w10 = px * (1.0f - py);
            float w01 = (1.0f - px) * py;
            float w11 = px * py;

            easu_set(&dirX, &dirY, &len, w00, lb, le, lf, lg, lj);
            easu_set(&dirX, &dirY, &len, w10, lc, lf, lg, lh, lk);
            easu_set(&dirX, &dirY, &len, w01, lf, li, lj, lk, ln);
            easu_set(&dirX, &dirY, &len, w11, lg, lj, lk, ll, lo);

            /* Normalize edge direction; default to horizontal when flat */
            float dir2 = dirX * dirX + dirY * dirY;
            int32_t flat = dir2 < 1e-6f;
            float inv_dir = flat ? 1.0f : (1.0f / sqrtf(dir2));
            dirX = flat ? 1.0f : dirX * inv_dir;
            dirY = flat ? 0.0f : dirY * inv_dir;

            /* Compute anisotropy stretch & Lanczos negative-lobe sharpness */
            len = len * 0.5f;
            len *= len;
            float stretch = 1.0f / (fabsf(dirX) > fabsf(dirY) ? fabsf(dirX) : fabsf(dirY));
            float stretch_x = 1.0f + (stretch - 1.0f) * len;
            float stretch_y = 1.0f - 0.5f * len;
            float lob = 0.5f + ((1.0f / 4.0f - 0.04f) - 0.5f) * len;
            float clp = 1.0f / lob;

            /* Evaluate 12-tap elliptical Lanczos directional kernel */
            float wb = easu_lanczos_weight( 0.0f - px, -1.0f - py, dirX, dirY, lob, clp, stretch_x, stretch_y);
            float wc = easu_lanczos_weight( 1.0f - px, -1.0f - py, dirX, dirY, lob, clp, stretch_x, stretch_y);
            float we = easu_lanczos_weight(-1.0f - px,  0.0f - py, dirX, dirY, lob, clp, stretch_x, stretch_y);
            float wf = easu_lanczos_weight( 0.0f - px,  0.0f - py, dirX, dirY, lob, clp, stretch_x, stretch_y);
            float wg = easu_lanczos_weight( 1.0f - px,  0.0f - py, dirX, dirY, lob, clp, stretch_x, stretch_y);
            float wh = easu_lanczos_weight( 2.0f - px,  0.0f - py, dirX, dirY, lob, clp, stretch_x, stretch_y);
            float wi = easu_lanczos_weight(-1.0f - px,  1.0f - py, dirX, dirY, lob, clp, stretch_x, stretch_y);
            float wj = easu_lanczos_weight( 0.0f - px,  1.0f - py, dirX, dirY, lob, clp, stretch_x, stretch_y);
            float wk = easu_lanczos_weight( 1.0f - px,  1.0f - py, dirX, dirY, lob, clp, stretch_x, stretch_y);
            float wl = easu_lanczos_weight( 2.0f - px,  1.0f - py, dirX, dirY, lob, clp, stretch_x, stretch_y);
            float wn = easu_lanczos_weight( 0.0f - px,  2.0f - py, dirX, dirY, lob, clp, stretch_x, stretch_y);
            float wo = easu_lanczos_weight( 1.0f - px,  2.0f - py, dirX, dirY, lob, clp, stretch_x, stretch_y);

            float wsum = wb + wc + we + wf + wg + wh + wi + wj + wk + wl + wn + wo;
            float inv_wsum = fabsf(wsum) > 1e-6f ? (1.0f / wsum) : 1.0f;

            v128_t acc = wasm_f32x4_mul(tb, wasm_f32x4_splat(wb));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(tc, wasm_f32x4_splat(wc)));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(te, wasm_f32x4_splat(we)));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(tf, wasm_f32x4_splat(wf)));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(tg, wasm_f32x4_splat(wg)));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(th, wasm_f32x4_splat(wh)));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(ti, wasm_f32x4_splat(wi)));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(tj, wasm_f32x4_splat(wj)));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(tk, wasm_f32x4_splat(wk)));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(tl, wasm_f32x4_splat(wl)));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(tn, wasm_f32x4_splat(wn)));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(to, wasm_f32x4_splat(wo)));
            acc = wasm_f32x4_mul(acc, wasm_f32x4_splat(inv_wsum));

            /* Anti-ringing clamp against the 4 nearest central texels (f, g, j, k) */
            v128_t min4 = wasm_f32x4_min(wasm_f32x4_min(tf, tg), wasm_f32x4_min(tj, tk));
            v128_t max4 = wasm_f32x4_max(wasm_f32x4_max(tf, tg), wasm_f32x4_max(tj, tk));
            acc = wasm_f32x4_min(wasm_f32x4_max(acc, min4), max4);

            wasm_v128_store(&dst->rgba[(size_t)(dy * dst->width + dx) * 4u], acc);
        }
    }
}

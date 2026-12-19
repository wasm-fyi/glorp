#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <wasm_simd128.h>

static inline int32_t mirror_index(int32_t idx, int32_t len) {
    if (idx < 0) {
        idx = -idx;
        if (idx >= len) idx = len - 1;
    } else if (idx >= len) {
        idx = 2 * len - 2 - idx;
        if (idx < 0) idx = 0;
    }
    return idx;
}

/* Compute X^2, Y^2, X*Y planes 4 pixels per iteration via Wasm SIMD128 f32x4 */
void ssim_products_simd(
    const float *x,
    const float *y,
    float *xx,
    float *yy,
    float *xy,
    int32_t count
) {
    int32_t i = 0;
    for (; i + 3 < count; i += 4) {
        v128_t vx = wasm_v128_load(x + i);
        v128_t vy = wasm_v128_load(y + i);
        wasm_v128_store(xx + i, wasm_f32x4_mul(vx, vx));
        wasm_v128_store(yy + i, wasm_f32x4_mul(vy, vy));
        wasm_v128_store(xy + i, wasm_f32x4_mul(vx, vy));
    }
    for (; i < count; ++i) {
        float a = x[i];
        float b = y[i];
        xx[i] = a * a;
        yy[i] = b * b;
        xy[i] = a * b;
    }
}

/* 11-tap separable horizontal Gaussian convolution with symmetric reflection padding */
void ssim_gauss11_horiz_simd(
    const float *src,
    float *dst,
    int32_t w,
    int32_t h,
    const float *k11
) {
    v128_t kw[11];
    for (int t = 0; t < 11; ++t) {
        kw[t] = wasm_f32x4_splat(k11[t]);
    }

    for (int32_t y = 0; y < h; ++y) {
        const float *row = src + y * w;
        float *out = dst + y * w;

        int32_t left_end = (w < 5) ? w : 5;
        for (int32_t x = 0; x < left_end; ++x) {
            float acc = 0.0f;
            for (int32_t t = -5; t <= 5; ++t) {
                acc += row[mirror_index(x + t, w)] * k11[t + 5];
            }
            out[x] = acc;
        }

        int32_t x = 5;
        int32_t simd_limit = w - 5 - 3;
        for (; x < simd_limit; x += 4) {
            v128_t acc = wasm_f32x4_mul(wasm_v128_load(row + x - 5), kw[0]);
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(row + x - 4), kw[1]));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(row + x - 3), kw[2]));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(row + x - 2), kw[3]));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(row + x - 1), kw[4]));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(row + x),     kw[5]));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(row + x + 1), kw[6]));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(row + x + 2), kw[7]));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(row + x + 3), kw[8]));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(row + x + 4), kw[9]));
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(row + x + 5), kw[10]));
            wasm_v128_store(out + x, acc);
        }

        for (; x < w; ++x) {
            float acc = 0.0f;
            for (int32_t t = -5; t <= 5; ++t) {
                acc += row[mirror_index(x + t, w)] * k11[t + 5];
            }
            out[x] = acc;
        }
    }
}

/* Fused 11-tap vertical Gaussian pass + SIMD sliding-window covariance & SSIM/CS map evaluation.
 * Computes local (L, CS, SSIM) per pixel in f32x4 SIMD128, writes ssim_map,
 * and returns aggregate sums [sum_l, sum_cs, sum_ssim] in out_sums[3].
 */
void ssim_gauss11_vert_and_map_simd(
    const float *hx,
    const float *hy,
    const float *hxx,
    const float *hyy,
    const float *hxy,
    int32_t w,
    int32_t h,
    const float *k11,
    float c1,
    float c2,
    float *ssim_map,
    double *out_sums
) {
    v128_t kw[11];
    for (int t = 0; t < 11; ++t) {
        kw[t] = wasm_f32x4_splat(k11[t]);
    }
    v128_t vc1 = wasm_f32x4_splat(c1);
    v128_t vc2 = wasm_f32x4_splat(c2);
    v128_t vtwo = wasm_f32x4_splat(2.0f);
    v128_t vzero = wasm_f32x4_splat(0.0f);

    double sum_l = 0.0;
    double sum_cs = 0.0;
    double sum_ssim = 0.0;

    for (int32_t y = 0; y < h; ++y) {
        int32_t ry[11];
        for (int32_t t = -5; t <= 5; ++t) {
            ry[t + 5] = mirror_index(y + t, h) * w;
        }

        float *map_row = ssim_map + y * w;
        int32_t x = 0;

        for (; x + 3 < w; x += 4) {
            v128_t mx  = wasm_f32x4_splat(0.0f);
            v128_t my  = wasm_f32x4_splat(0.0f);
            v128_t mxx = wasm_f32x4_splat(0.0f);
            v128_t myy = wasm_f32x4_splat(0.0f);
            v128_t mxy = wasm_f32x4_splat(0.0f);

            for (int t = 0; t < 11; ++t) {
                int32_t off = ry[t] + x;
                v128_t wt = kw[t];
                mx  = wasm_f32x4_add(mx,  wasm_f32x4_mul(wasm_v128_load(hx  + off), wt));
                my  = wasm_f32x4_add(my,  wasm_f32x4_mul(wasm_v128_load(hy  + off), wt));
                mxx = wasm_f32x4_add(mxx, wasm_f32x4_mul(wasm_v128_load(hxx + off), wt));
                myy = wasm_f32x4_add(myy, wasm_f32x4_mul(wasm_v128_load(hyy + off), wt));
                mxy = wasm_f32x4_add(mxy, wasm_f32x4_mul(wasm_v128_load(hxy + off), wt));
            }

            v128_t mx2 = wasm_f32x4_mul(mx, mx);
            v128_t my2 = wasm_f32x4_mul(my, my);
            v128_t mxmy = wasm_f32x4_mul(mx, my);

            v128_t sx2 = wasm_f32x4_max(vzero, wasm_f32x4_sub(mxx, mx2));
            v128_t sy2 = wasm_f32x4_max(vzero, wasm_f32x4_sub(myy, my2));
            v128_t sxy = wasm_f32x4_sub(mxy, mxmy);

            v128_t l_num = wasm_f32x4_add(wasm_f32x4_mul(vtwo, mxmy), vc1);
            v128_t l_den = wasm_f32x4_add(wasm_f32x4_add(mx2, my2), vc1);
            v128_t l_val = wasm_f32x4_div(l_num, l_den);

            v128_t cs_num = wasm_f32x4_add(wasm_f32x4_mul(vtwo, sxy), vc2);
            v128_t cs_den = wasm_f32x4_add(wasm_f32x4_add(sx2, sy2), vc2);
            v128_t cs_val = wasm_f32x4_div(cs_num, cs_den);

            v128_t ssim_val = wasm_f32x4_mul(l_val, cs_val);
            wasm_v128_store(map_row + x, ssim_val);

            sum_l += (double)wasm_f32x4_extract_lane(l_val, 0)
                   + (double)wasm_f32x4_extract_lane(l_val, 1)
                   + (double)wasm_f32x4_extract_lane(l_val, 2)
                   + (double)wasm_f32x4_extract_lane(l_val, 3);
            sum_cs += (double)wasm_f32x4_extract_lane(cs_val, 0)
                    + (double)wasm_f32x4_extract_lane(cs_val, 1)
                    + (double)wasm_f32x4_extract_lane(cs_val, 2)
                    + (double)wasm_f32x4_extract_lane(cs_val, 3);
            sum_ssim += (double)wasm_f32x4_extract_lane(ssim_val, 0)
                      + (double)wasm_f32x4_extract_lane(ssim_val, 1)
                      + (double)wasm_f32x4_extract_lane(ssim_val, 2)
                      + (double)wasm_f32x4_extract_lane(ssim_val, 3);
        }

        for (; x < w; ++x) {
            float mx = 0.0f, my = 0.0f, mxx = 0.0f, myy = 0.0f, mxy = 0.0f;
            for (int t = 0; t < 11; ++t) {
                int32_t off = ry[t] + x;
                float wt = k11[t];
                mx  += hx[off]  * wt;
                my  += hy[off]  * wt;
                mxx += hxx[off] * wt;
                myy += hyy[off] * wt;
                mxy += hxy[off] * wt;
            }
            float sx2 = mxx - mx * mx;
            float sy2 = myy - my * my;
            if (sx2 < 0.0f) sx2 = 0.0f;
            if (sy2 < 0.0f) sy2 = 0.0f;
            float sxy = mxy - mx * my;
            float l_val = (2.0f * mx * my + c1) / (mx * mx + my * my + c1);
            float cs_val = (2.0f * sxy + c2) / (sx2 + sy2 + c2);
            float ssim_val = l_val * cs_val;
            map_row[x] = ssim_val;
            sum_l += (double)l_val;
            sum_cs += (double)cs_val;
            sum_ssim += (double)ssim_val;
        }
    }

    out_sums[0] = sum_l;
    out_sums[1] = sum_cs;
    out_sums[2] = sum_ssim;
}

/* 2x anti-aliased pyramid downsampler (2x2 box filter per Wang et al. 2003 MS-SSIM) */
void ssim_downsample2x_simd(
    const float *src,
    float *dst,
    int32_t src_w,
    int32_t src_h
) {
    int32_t dst_w = src_w >> 1;
    int32_t dst_h = src_h >> 1;
    v128_t vquarter = wasm_f32x4_splat(0.25f);

    for (int32_t y = 0; y < dst_h; ++y) {
        const float *r0 = src + (2 * y) * src_w;
        const float *r1 = r0 + src_w;
        float *out = dst + y * dst_w;

        int32_t x = 0;
        for (; x + 3 < dst_w; x += 4) {
            int32_t sx = x * 2;
            v128_t a0 = wasm_v128_load(r0 + sx);
            v128_t a1 = wasm_v128_load(r0 + sx + 4);
            v128_t b0 = wasm_v128_load(r1 + sx);
            v128_t b1 = wasm_v128_load(r1 + sx + 4);

            v128_t s0 = wasm_f32x4_add(a0, b0);
            v128_t s1 = wasm_f32x4_add(a1, b1);

            v128_t evens = wasm_i32x4_shuffle(s0, s1, 0, 2, 4, 6);
            v128_t odds  = wasm_i32x4_shuffle(s0, s1, 1, 3, 5, 7);
            v128_t avg   = wasm_f32x4_mul(wasm_f32x4_add(evens, odds), vquarter);
            wasm_v128_store(out + x, avg);
        }
        for (; x < dst_w; ++x) {
            int32_t sx = x * 2;
            out[x] = 0.25f * (r0[sx] + r0[sx + 1] + r1[sx] + r1[sx + 1]);
        }
    }
}

void ssim_copy_plane_bulk(float *dst, const float *src, int32_t count) {
    memcpy(dst, src, (size_t)count * sizeof(float));
}

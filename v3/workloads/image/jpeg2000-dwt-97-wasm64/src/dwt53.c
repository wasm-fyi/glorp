#include "dwt.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>

static inline int32_t floor_div2(int32_t x) {
    return x >> 1;
}

static inline int32_t floor_div4(int32_t x) {
    return x >> 2;
}

static void dwt53_fwd_1d(const int32_t *in, int32_t *low, int32_t *high, int n) {
    int half = n >> 1;
    // Predict step: d[i] = x[2i+1] - floor((x[2i] + x[2i+2]) / 2)
    for (int i = 0; i < half; i++) {
        int32_t l = in[2 * i];
        int32_t r = (2 * i + 2 < n) ? in[2 * i + 2] : in[2 * i];
        high[i] = in[2 * i + 1] - floor_div2(l + r);
    }
    // Update step: s[i] = x[2i] + floor((d[i-1] + d[i] + 2) / 4)
    for (int i = 0; i < half; i++) {
        int32_t dl = (i > 0) ? high[i - 1] : high[0];
        int32_t dr = high[i];
        low[i] = in[2 * i] + floor_div4(dl + dr + 2);
    }
}

static void dwt53_inv_1d(const int32_t *low, const int32_t *high, int32_t *out, int n) {
    int half = n >> 1;
    // Undo update: x[2i] = s[i] - floor((d[i-1] + d[i] + 2) / 4)
    for (int i = 0; i < half; i++) {
        int32_t dl = (i > 0) ? high[i - 1] : high[0];
        int32_t dr = high[i];
        out[2 * i] = low[i] - floor_div4(dl + dr + 2);
    }
    // Undo predict: x[2i+1] = d[i] + floor((x[2i] + x[2i+2]) / 2)
    for (int i = 0; i < half; i++) {
        int32_t l = out[2 * i];
        int32_t r = (2 * i + 2 < n) ? out[2 * i + 2] : out[2 * i];
        out[2 * i + 1] = high[i] + floor_div2(l + r);
    }
}

static void dwt53_fwd_cols_simd(int32_t *plane, int stride, int w, int h) {
    int half = h >> 1;
    int32_t *tmp = (int32_t *)glorp_malloc((size_t)h * (size_t)w * sizeof(int32_t));
    const v128_t two = wasm_i32x4_splat(2);

    // Predict step across 4 columns at a time
    for (int i = 0; i < half; i++) {
        int r0 = (2 * i) * stride;
        int r1 = (2 * i + 1) * stride;
        int r2 = ((2 * i + 2 < h) ? (2 * i + 2) : (2 * i)) * stride;
        int dst = (half + i) * w;
        for (int x = 0; x < w; x += 4) {
            v128_t vl = wasm_v128_load(plane + r0 + x);
            v128_t vm = wasm_v128_load(plane + r1 + x);
            v128_t vr = wasm_v128_load(plane + r2 + x);
            v128_t pred = wasm_i32x4_shr(wasm_i32x4_add(vl, vr), 1);
            wasm_v128_store(tmp + dst + x, wasm_i32x4_sub(vm, pred));
        }
    }
    // Update step across 4 columns at a time
    for (int i = 0; i < half; i++) {
        int r_even = (2 * i) * stride;
        int dl_off = (half + (i > 0 ? i - 1 : 0)) * w;
        int dr_off = (half + i) * w;
        int dst = i * w;
        for (int x = 0; x < w; x += 4) {
            v128_t ve = wasm_v128_load(plane + r_even + x);
            v128_t dl = wasm_v128_load(tmp + dl_off + x);
            v128_t dr = wasm_v128_load(tmp + dr_off + x);
            v128_t upd = wasm_i32x4_shr(wasm_i32x4_add(wasm_i32x4_add(dl, dr), two), 2);
            wasm_v128_store(tmp + dst + x, wasm_i32x4_add(ve, upd));
        }
    }
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x += 4) {
            wasm_v128_store(plane + y * stride + x, wasm_v128_load(tmp + y * w + x));
        }
    }
}

static void dwt53_inv_cols_simd(int32_t *plane, int stride, int w, int h) {
    int half = h >> 1;
    int32_t *tmp = (int32_t *)glorp_malloc((size_t)h * (size_t)w * sizeof(int32_t));
    const v128_t two = wasm_i32x4_splat(2);

    // Undo update -> reconstruct even rows
    for (int i = 0; i < half; i++) {
        int dl_off = (half + (i > 0 ? i - 1 : 0)) * stride;
        int dr_off = (half + i) * stride;
        int s_off  = i * stride;
        int dst = (2 * i) * w;
        for (int x = 0; x < w; x += 4) {
            v128_t vs = wasm_v128_load(plane + s_off + x);
            v128_t dl = wasm_v128_load(plane + dl_off + x);
            v128_t dr = wasm_v128_load(plane + dr_off + x);
            v128_t upd = wasm_i32x4_shr(wasm_i32x4_add(wasm_i32x4_add(dl, dr), two), 2);
            wasm_v128_store(tmp + dst + x, wasm_i32x4_sub(vs, upd));
        }
    }
    // Undo predict -> reconstruct odd rows
    for (int i = 0; i < half; i++) {
        int r0 = (2 * i) * w;
        int r2 = ((2 * i + 2 < h) ? (2 * i + 2) : (2 * i)) * w;
        int d_off = (half + i) * stride;
        int dst = (2 * i + 1) * w;
        for (int x = 0; x < w; x += 4) {
            v128_t vl = wasm_v128_load(tmp + r0 + x);
            v128_t vr = wasm_v128_load(tmp + r2 + x);
            v128_t vd = wasm_v128_load(plane + d_off + x);
            v128_t pred = wasm_i32x4_shr(wasm_i32x4_add(vl, vr), 1);
            wasm_v128_store(tmp + dst + x, wasm_i32x4_add(vd, pred));
        }
    }
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x += 4) {
            wasm_v128_store(plane + y * stride + x, wasm_v128_load(tmp + y * w + x));
        }
    }
}

void dwt53_forward_2d(int32_t *plane, int stride, int width, int height, int levels) {
    int32_t row_buf[DWT_W];
    for (int lvl = 0; lvl < levels; lvl++) {
        int w = width >> lvl;
        int h = height >> lvl;
        int half_w = w >> 1;
        for (int y = 0; y < h; y++) {
            int32_t *row = plane + y * stride;
            for (int x = 0; x < w; x++) row_buf[x] = row[x];
            dwt53_fwd_1d(row_buf, row, row + half_w, w);
        }
        dwt53_fwd_cols_simd(plane, stride, w, h);
    }
}

void dwt53_inverse_2d(int32_t *plane, int stride, int width, int height, int levels) {
    int32_t row_buf[DWT_W];
    for (int lvl = levels - 1; lvl >= 0; lvl--) {
        int w = width >> lvl;
        int h = height >> lvl;
        int half_w = w >> 1;
        dwt53_inv_cols_simd(plane, stride, w, h);
        for (int y = 0; y < h; y++) {
            int32_t *row = plane + y * stride;
            for (int x = 0; x < w; x++) row_buf[x] = row[x];
            dwt53_inv_1d(row_buf, row_buf + half_w, row, w);
        }
    }
}

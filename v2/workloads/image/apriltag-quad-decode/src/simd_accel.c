#include <wasm_simd128.h>
#include <stdint.h>
#include <stddef.h>

float april_sqrtf(float x) {
    return x > 0.0f ? __builtin_sqrtf(x) : 0.0f;
}

/* 2x2 box-filter decimation using Wasm SIMD128 */
void april_decimate2x_simd(const uint8_t *src, uint8_t *dst, int32_t w, int32_t h) {
    int32_t dw = w / 2;
    int32_t dh = h / 2;
    for (int32_t y = 0; y < dh; y++) {
        const uint8_t *r0 = src + (y * 2) * w;
        const uint8_t *r1 = r0 + w;
        uint8_t *out = dst + y * dw;
        int32_t x = 0;
        for (; x + 8 <= dw; x += 8) {
            v128_t a = wasm_v128_load(r0 + x * 2);
            v128_t b = wasm_v128_load(r1 + x * 2);
            v128_t avg_v = wasm_u8x16_avgr(a, b);
            v128_t even = wasm_i8x16_shuffle(avg_v, avg_v, 0,2,4,6,8,10,12,14, 0,0,0,0,0,0,0,0);
            v128_t odd  = wasm_i8x16_shuffle(avg_v, avg_v, 1,3,5,7,9,11,13,15, 0,0,0,0,0,0,0,0);
            v128_t res  = wasm_u8x16_avgr(even, odd);
            uint64_t lo64 = (uint64_t)wasm_i64x2_extract_lane(res, 0);
            for (int k = 0; k < 8; k++) {
                out[x + k] = (uint8_t)((lo64 >> (k * 8)) & 0xFFu);
            }
        }
        for (; x < dw; x++) {
            uint32_t s = (uint32_t)r0[x * 2] + r0[x * 2 + 1] + r1[x * 2] + r1[x * 2 + 1];
            out[x] = (uint8_t)(s >> 2);
        }
    }
}

/* SIMD128 tile min/max adaptive thresholding:
 * Outputs 0x01 for white, 0xFF for black, 0x7F for low-contrast */
void april_adaptive_thresh_simd(const uint8_t *gray, uint8_t *out, int32_t w, int32_t h) {
    const int32_t tw = w / 4;
    const int32_t th = h / 4;
    uint8_t tmin[64 * 64];
    uint8_t tmax[64 * 64];

    for (int32_t ty = 0; ty < th; ty++) {
        for (int32_t tx = 0; tx < tw; tx++) {
            uint8_t mn = 255, mx = 0;
            for (int32_t dy = 0; dy < 4; dy++) {
                const uint8_t *p = gray + (ty * 4 + dy) * w + tx * 4;
                for (int32_t dx = 0; dx < 4; dx++) {
                    uint8_t v = p[dx];
                    if (v < mn) mn = v;
                    if (v > mx) mx = v;
                }
            }
            tmin[ty * tw + tx] = mn;
            tmax[ty * tw + tx] = mx;
        }
    }

    for (int32_t ty = 0; ty < th; ty++) {
        for (int32_t tx = 0; tx < tw; tx++) {
            uint8_t mn = 255, mx = 0;
            for (int32_t oy = -1; oy <= 1; oy++) {
                int32_t ny = ty + oy;
                if (ny < 0) ny = 0;
                if (ny >= th) ny = th - 1;
                for (int32_t ox = -1; ox <= 1; ox++) {
                    int32_t nx = tx + ox;
                    if (nx < 0) nx = 0;
                    if (nx >= tw) nx = tw - 1;
                    uint8_t a = tmin[ny * tw + nx];
                    uint8_t b = tmax[ny * tw + nx];
                    if (a < mn) mn = a;
                    if (b > mx) mx = b;
                }
            }
            uint8_t thr = (uint8_t)(((uint32_t)mn + (uint32_t)mx) >> 1);
            int32_t low_contrast = (mx - mn) < 24;
            for (int32_t dy = 0; dy < 4; dy++) {
                const uint8_t *gp = gray + (ty * 4 + dy) * w + tx * 4;
                uint8_t *op = out + (ty * 4 + dy) * w + tx * 4;
                for (int32_t dx = 0; dx < 4; dx++) {
                    if (low_contrast) {
                        op[dx] = 127;
                    } else {
                        op[dx] = (gp[dx] > thr) ? 255 : 0;
                    }
                }
            }
        }
    }
}

uint64_t april_simd_digest(const uint8_t *data, size_t len, uint32_t seed) {
    v128_t acc0 = wasm_i32x4_make((int32_t)0x9E3779B9u, (int32_t)0x85EBCA6Bu,
                                  (int32_t)0xC2B2AE35u, (int32_t)0x27D4EB2Fu);
    v128_t acc1 = wasm_i32x4_make((int32_t)0x165667B1u, (int32_t)0x243F6A88u,
                                  (int32_t)0x85A308D3u, (int32_t)0x13198A2Eu);
    v128_t vseed = wasm_i32x4_splat((int32_t)seed);
    v128_t mult = wasm_i32x4_make(0x01000193, 0x1B873593, 0x2C1B3C6D, 0x297A2D39);
    acc0 = wasm_v128_xor(acc0, vseed);
    acc1 = wasm_i32x4_add(acc1, vseed);

    size_t i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(data + i);
        v128_t x = wasm_v128_xor(acc0, v);
        acc0 = wasm_i32x4_add(wasm_i32x4_mul(x, mult), wasm_i32x4_shr(acc1, 7));
        acc1 = wasm_v128_xor(wasm_i32x4_shl(acc1, 5), acc0);
    }

    uint32_t l0 = (uint32_t)wasm_i32x4_extract_lane(acc0, 0) ^ (uint32_t)wasm_i32x4_extract_lane(acc1, 3);
    uint32_t l1 = (uint32_t)wasm_i32x4_extract_lane(acc0, 1) ^ (uint32_t)wasm_i32x4_extract_lane(acc1, 2);
    uint32_t l2 = (uint32_t)wasm_i32x4_extract_lane(acc0, 2) ^ (uint32_t)wasm_i32x4_extract_lane(acc1, 1);
    uint32_t l3 = (uint32_t)wasm_i32x4_extract_lane(acc0, 3) ^ (uint32_t)wasm_i32x4_extract_lane(acc1, 0);

    uint64_t hi = ((uint64_t)l0 << 32) | (uint64_t)l1;
    uint64_t lo = ((uint64_t)l2 << 32) | (uint64_t)l3;
    return hi ^ (lo * 0x9E3779B97F4A7C15ULL);
}

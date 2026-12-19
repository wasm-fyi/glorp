#include <stdint.h>
#include <math.h>
#include <wasm_simd128.h>

typedef struct {
    float srcX;
    float srcY;
    float dx;
    float dy;
    float dz;
} FaceLutEntry;

double glorp_sqrt(double x) {
    return __builtin_sqrt(x);
}

static inline void catmull_rom_weights(float t, float w[4]) {
    float t2 = t * t;
    float t3 = t2 * t;
    w[0] = 0.5f * (-t + 2.0f * t2 - t3);
    w[1] = 0.5f * (2.0f - 5.0f * t2 + 3.0f * t3);
    w[2] = 0.5f * (t + 4.0f * t2 - 3.0f * t3);
    w[3] = 0.5f * (-t2 + t3);
}

static inline int32_t wrap_x(int32_t x, int32_t w) {
    int32_t r = x % w;
    return r < 0 ? r + w : r;
}

static inline int32_t clamp_y(int32_t y, int32_t h) {
    if (y < 0) return 0;
    if (y >= h) return h - 1;
    return y;
}

/* SIMD128 4x4 Catmull-Rom bicubic RGBA sampler from equirectangular source */
void sample_erp_bicubic_face_simd(
    const uint8_t *erp_rgba,
    int32_t erp_w,
    int32_t erp_h,
    const FaceLutEntry *lut,
    uint8_t *face_out,
    int32_t face_pixels
) {
    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_max  = wasm_f32x4_splat(255.0f);
    const v128_t v_half = wasm_f32x4_splat(0.5f);

    for (int32_t p = 0; p < face_pixels; ++p) {
        float sx = lut[p].srcX;
        float sy = lut[p].srcY;
        int32_t ix = (int32_t)floorf(sx);
        int32_t iy = (int32_t)floorf(sy);
        float fx = sx - (float)ix;
        float fy = sy - (float)iy;

        float wx[4], wy[4];
        catmull_rom_weights(fx, wx);
        catmull_rom_weights(fy, wy);

        int32_t xs[4];
        for (int k = 0; k < 4; ++k) {
            xs[k] = wrap_x(ix + k - 1, erp_w);
        }

        v128_t acc = wasm_f32x4_splat(0.0f);
        for (int m = 0; m < 4; ++m) {
            int32_t ry = clamp_y(iy + m - 1, erp_h);
            const uint8_t *row = erp_rgba + ry * erp_w * 4;
            v128_t row_acc = wasm_f32x4_splat(0.0f);

            for (int k = 0; k < 4; ++k) {
                const uint8_t *px = row + xs[k] * 4;
                v128_t rgba = wasm_f32x4_make(
                    (float)px[0], (float)px[1], (float)px[2], (float)px[3]
                );
                row_acc = wasm_f32x4_add(row_acc, wasm_f32x4_mul(rgba, wasm_f32x4_splat(wx[k])));
            }
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(row_acc, wasm_f32x4_splat(wy[m])));
        }

        /* Saturating float-to-int conversion via wasm_i32x4_trunc_sat_f32x4 */
        v128_t clamped = wasm_f32x4_pmin(v_max, wasm_f32x4_pmax(v_zero, wasm_f32x4_add(acc, v_half)));
        v128_t ints = wasm_i32x4_trunc_sat_f32x4(clamped);

        uint8_t *dst = face_out + p * 4;
        dst[0] = (uint8_t)wasm_i32x4_extract_lane(ints, 0);
        dst[1] = (uint8_t)wasm_i32x4_extract_lane(ints, 1);
        dst[2] = (uint8_t)wasm_i32x4_extract_lane(ints, 2);
        dst[3] = 255;
    }
}

#include <stdint.h>
#include <wasm_simd128.h>

/* Vectorized 8x8 orthonormal 2D FDCT & IDCT using relaxed SIMD FMA */
static void transpose_8x8(const float *in, float *out) {
    for (int r = 0; r < 8; r++) {
        for (int c = 0; c < 8; c++) {
            out[c * 8 + r] = in[r * 8 + c];
        }
    }
}

/* Precomputed orthonormal 8x8 DCT-II basis matrix C[u][x] */
static void fdct_1d_rows_simd(const float *in, float *out, const float *basis) {
    for (int r = 0; r < 8; r++) {
        const float *row = in + r * 8;
        v128_t r_lo = wasm_v128_load(row);
        v128_t r_hi = wasm_v128_load(row + 4);
        for (int u = 0; u < 8; u++) {
            const float *b = basis + u * 8;
            v128_t b_lo = wasm_v128_load(b);
            v128_t b_hi = wasm_v128_load(b + 4);
            v128_t acc = wasm_f32x4_mul(r_lo, b_lo);
            acc = wasm_f32x4_relaxed_madd(r_hi, b_hi, acc);
            out[r * 8 + u] = wasm_f32x4_extract_lane(acc, 0)
                           + wasm_f32x4_extract_lane(acc, 1)
                           + wasm_f32x4_extract_lane(acc, 2)
                           + wasm_f32x4_extract_lane(acc, 3);
        }
    }
}

void prores_fdct8x8_simd(const int16_t *src_10bit, int32_t stride,
                         int32_t *coeff_out, const float *dct_basis) {
    float buf_a[64], buf_t[64], buf_b[64];
    /* Center 10-bit samples around mid-gray 512 */
    for (int y = 0; y < 8; y++) {
        for (int x = 0; x < 8; x++) {
            buf_a[y * 8 + x] = (float)(src_10bit[y * stride + x] - 512);
        }
    }
    fdct_1d_rows_simd(buf_a, buf_b, dct_basis);
    transpose_8x8(buf_b, buf_t);
    fdct_1d_rows_simd(buf_t, buf_b, dct_basis);
    transpose_8x8(buf_b, buf_a);

    for (int i = 0; i < 64; i++) {
        float v = buf_a[i];
        coeff_out[i] = (v >= 0.0f) ? (int32_t)(v + 0.5f) : (int32_t)(v - 0.5f);
    }
}

void prores_idct8x8_simd(const int32_t *coeff_in, int16_t *dst_10bit,
                         int32_t stride, const float *idct_basis) {
    float buf_a[64], buf_t[64], buf_b[64];
    for (int i = 0; i < 64; i++) {
        buf_a[i] = (float)coeff_in[i];
    }
    fdct_1d_rows_simd(buf_a, buf_b, idct_basis);
    transpose_8x8(buf_b, buf_t);
    fdct_1d_rows_simd(buf_t, buf_b, idct_basis);
    transpose_8x8(buf_b, buf_a);

    for (int y = 0; y < 8; y++) {
        for (int x = 0; x < 8; x++) {
            float v = buf_a[y * 8 + x] + 512.0f;
            int32_t iv = (v >= 0.0f) ? (int32_t)(v + 0.5f) : 0;
            if (iv < 4) iv = 4;
            if (iv > 1019) iv = 1019;
            dst_10bit[y * stride + x] = (int16_t)iv;
        }
    }
}

#include "quant.hpp"

namespace ml {

static inline v128_t requant_i32x4(v128_t acc, v128_t v_mul, v128_t v_round, int32_t shift, v128_t v_zp) {
    // Use 32-bit saturating-safe fixed-point multiply-shift (accumulators fit in [-2^20, 2^20] and mul in [1, 1024])
    v128_t prod = wasm_i32x4_mul(acc, v_mul);
    v128_t rnd = wasm_i32x4_add(prod, v_round);
    v128_t shifted = wasm_i32x4_shr(rnd, static_cast<uint32_t>(shift));
    return wasm_i32x4_add(shifted, v_zp);
}

void qgemm_int8(
    const int8_t* __restrict__ A,
    const int8_t* __restrict__ B,
    const int32_t* __restrict__ bias,
    int8_t* __restrict__ C,
    int32_t M,
    int32_t N,
    int32_t K,
    const QuantParams& qp) {

    const v128_t v_mul = wasm_i32x4_splat(qp.mul);
    const v128_t v_round = wasm_i32x4_splat(1 << (qp.shift - 1));
    const v128_t v_zp = wasm_i32x4_splat(qp.zp_out);
    const v128_t v_min = wasm_i8x16_splat(qp.act_min);
    const v128_t v_max = wasm_i8x16_splat(qp.act_max);

    for (int32_t m = 0; m < M; ++m) {
        const int8_t* a_row = A + m * K;
        int8_t* c_row = C + m * N;

        // Process 16 output channels at a time to pack directly into a single i8x16 store
        for (int32_t n = 0; n < N; n += 16) {
            int32_t acc_block[16];

            // Compute 4 output channels simultaneously per inner loop for register reuse of A
            for (int32_t nb = 0; nb < 16; nb += 4) {
                const int32_t ch = n + nb;
                const int8_t* b0 = B + (ch + 0) * K;
                const int8_t* b1 = B + (ch + 1) * K;
                const int8_t* b2 = B + (ch + 2) * K;
                const int8_t* b3 = B + (ch + 3) * K;

                v128_t sum0 = wasm_i32x4_const_splat(0);
                v128_t sum1 = wasm_i32x4_const_splat(0);
                v128_t sum2 = wasm_i32x4_const_splat(0);
                v128_t sum3 = wasm_i32x4_const_splat(0);

                for (int32_t k = 0; k < K; k += 16) {
                    v128_t va = wasm_v128_load(a_row + k);
                    v128_t va_lo = wasm_i16x8_extend_low_i8x16(va);
                    v128_t va_hi = wasm_i16x8_extend_high_i8x16(va);

                    v128_t vb0 = wasm_v128_load(b0 + k);
                    sum0 = wasm_i32x4_add(sum0, wasm_i32x4_dot_i16x8(va_lo, wasm_i16x8_extend_low_i8x16(vb0)));
                    sum0 = wasm_i32x4_add(sum0, wasm_i32x4_dot_i16x8(va_hi, wasm_i16x8_extend_high_i8x16(vb0)));

                    v128_t vb1 = wasm_v128_load(b1 + k);
                    sum1 = wasm_i32x4_add(sum1, wasm_i32x4_dot_i16x8(va_lo, wasm_i16x8_extend_low_i8x16(vb1)));
                    sum1 = wasm_i32x4_add(sum1, wasm_i32x4_dot_i16x8(va_hi, wasm_i16x8_extend_high_i8x16(vb1)));

                    v128_t vb2 = wasm_v128_load(b2 + k);
                    sum2 = wasm_i32x4_add(sum2, wasm_i32x4_dot_i16x8(va_lo, wasm_i16x8_extend_low_i8x16(vb2)));
                    sum2 = wasm_i32x4_add(sum2, wasm_i32x4_dot_i16x8(va_hi, wasm_i16x8_extend_high_i8x16(vb2)));

                    v128_t vb3 = wasm_v128_load(b3 + k);
                    sum3 = wasm_i32x4_add(sum3, wasm_i32x4_dot_i16x8(va_lo, wasm_i16x8_extend_low_i8x16(vb3)));
                    sum3 = wasm_i32x4_add(sum3, wasm_i32x4_dot_i16x8(va_hi, wasm_i16x8_extend_high_i8x16(vb3)));
                }

                acc_block[nb + 0] = hsum_i32x4(sum0) + bias[ch + 0];
                acc_block[nb + 1] = hsum_i32x4(sum1) + bias[ch + 1];
                acc_block[nb + 2] = hsum_i32x4(sum2) + bias[ch + 2];
                acc_block[nb + 3] = hsum_i32x4(sum3) + bias[ch + 3];
            }

            // Vectorized requantization + narrowing + ReLU6 clamp across all 16 output channels
            v128_t q0 = requant_i32x4(wasm_v128_load(acc_block + 0), v_mul, v_round, qp.shift, v_zp);
            v128_t q1 = requant_i32x4(wasm_v128_load(acc_block + 4), v_mul, v_round, qp.shift, v_zp);
            v128_t q2 = requant_i32x4(wasm_v128_load(acc_block + 8), v_mul, v_round, qp.shift, v_zp);
            v128_t q3 = requant_i32x4(wasm_v128_load(acc_block + 12), v_mul, v_round, qp.shift, v_zp);

            v128_t n01 = wasm_i16x8_narrow_i32x4(q0, q1);
            v128_t n23 = wasm_i16x8_narrow_i32x4(q2, q3);
            v128_t packed = wasm_i8x16_narrow_i16x8(n01, n23);
            packed = wasm_i8x16_max(packed, v_min);
            packed = wasm_i8x16_min(packed, v_max);
            wasm_v128_store(c_row + n, packed);
        }
    }
}

void qresidual_add_relu6(
    const int8_t* __restrict__ a,
    const int8_t* __restrict__ b,
    int8_t* __restrict__ dst,
    int32_t len,
    int8_t act_min,
    int8_t act_max) {

    const v128_t v_min = wasm_i8x16_splat(act_min);
    const v128_t v_max = wasm_i8x16_splat(act_max);

    for (int32_t i = 0; i < len; i += 16) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);

        // Widen to i16x8 to avoid overflow on signed add, then average with rounding and narrow back
        v128_t lo = wasm_i16x8_add(wasm_i16x8_extend_low_i8x16(va), wasm_i16x8_extend_low_i8x16(vb));
        v128_t hi = wasm_i16x8_add(wasm_i16x8_extend_high_i8x16(va), wasm_i16x8_extend_high_i8x16(vb));

        lo = wasm_i16x8_shr(wasm_i16x8_add(lo, wasm_i16x8_const_splat(1)), 1);
        hi = wasm_i16x8_shr(wasm_i16x8_add(hi, wasm_i16x8_const_splat(1)), 1);

        v128_t res = wasm_i8x16_narrow_i16x8(lo, hi);
        res = wasm_i8x16_max(res, v_min);
        res = wasm_i8x16_min(res, v_max);
        wasm_v128_store(dst + i, res);
    }
}

} // namespace ml

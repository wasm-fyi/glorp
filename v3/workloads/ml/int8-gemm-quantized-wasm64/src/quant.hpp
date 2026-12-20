#pragma once

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

namespace ml {

struct QuantParams {
    int32_t mul;      // Q15 fixed-point requantization multiplier
    int32_t shift;    // right shift after multiply
    int32_t zp_out;   // output zero-point
    int8_t  act_min;  // quantized activation clamp min (e.g. 0 for ReLU6, -128 for linear)
    int8_t  act_max;  // quantized activation clamp max (e.g. 96 for ReLU6, 127 for linear)
};

struct XorShift32 {
    uint32_t state;
    explicit constexpr XorShift32(uint32_t seed) : state(seed) {}

    inline uint32_t next_u32() {
        uint32_t x = state;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        state = x;
        return x;
    }

    inline int8_t next_i8_range(int32_t lo, int32_t hi) {
        uint32_t span = static_cast<uint32_t>(hi - lo + 1);
        return static_cast<int8_t>(lo + static_cast<int32_t>(next_u32() % span));
    }
};

inline int32_t hsum_i32x4(v128_t v) {
    v128_t hi = wasm_i32x4_shuffle(v, v, 2, 3, 0, 1);
    v128_t s1 = wasm_i32x4_add(v, hi);
    v128_t s2 = wasm_i32x4_shuffle(s1, s1, 1, 0, 3, 2);
    return wasm_i32x4_extract_lane(wasm_i32x4_add(s1, s2), 0);
}

inline int8_t requant_scalar(int32_t acc, const QuantParams& qp) {
    int64_t scaled = static_cast<int64_t>(acc) * static_cast<int64_t>(qp.mul);
    int64_t rounded = (scaled + (1LL << (qp.shift - 1))) >> qp.shift;
    int32_t val = static_cast<int32_t>(rounded) + qp.zp_out;
    if (val < qp.act_min) val = qp.act_min;
    if (val > qp.act_max) val = qp.act_max;
    return static_cast<int8_t>(val);
}

inline uint32_t fnv1a_update(uint32_t h, uint32_t v) {
    h ^= v & 0xFFu;
    h *= 16777619u;
    h ^= (v >> 8) & 0xFFu;
    h *= 16777619u;
    h ^= (v >> 16) & 0xFFu;
    h *= 16777619u;
    h ^= (v >> 24) & 0xFFu;
    h *= 16777619u;
    return h;
}

// Quantized int8 GEMM:
//   A: [M x K] row-major int8 activations (K must be multiple of 16)
//   B: [N x K] row-major int8 weights (each output channel row contiguous, N multiple of 16)
//   bias: [N] int32 per-channel biases
//   C: [M x N] row-major int8 quantized outputs with fused activation clamp (e.g. ReLU6)
void qgemm_int8(
    const int8_t* __restrict__ A,
    const int8_t* __restrict__ B,
    const int32_t* __restrict__ bias,
    int8_t* __restrict__ C,
    int32_t M,
    int32_t N,
    int32_t K,
    const QuantParams& qp);

// Quantized residual add + ReLU6 requantization using SIMD128:
//   dst[i] = clamp((a[i] + b[i]) >> 1, act_min, act_max)
void qresidual_add_relu6(
    const int8_t* __restrict__ a,
    const int8_t* __restrict__ b,
    int8_t* __restrict__ dst,
    int32_t len,
    int8_t act_min,
    int8_t act_max);

} // namespace ml

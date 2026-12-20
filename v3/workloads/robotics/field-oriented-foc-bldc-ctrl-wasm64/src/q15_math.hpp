#pragma once

#include <stdint.h>
#include <math.h>

namespace foc {

using q15_t = int16_t;
using q31_t = int32_t;

// Q15 constants (scale = 32768)
constexpr q15_t Q15_MAX = 32767;
constexpr q15_t Q15_MIN = -32768;
constexpr q15_t Q15_HALF = 16384;
constexpr q15_t Q15_INV_SQRT3 = 18919;   // round(32768 / sqrt(3))
constexpr q15_t Q15_SQRT3_DIV2 = 28378;  // round(32768 * sqrt(3) / 2)
constexpr q15_t Q15_V_CIRCLE_MAX = 18918; // max linear SVPWM radius = 1/sqrt(3)

constexpr uint32_t TRIG_LUT_BITS = 10;
constexpr uint32_t TRIG_LUT_SIZE = 1u << TRIG_LUT_BITS; // 1024 entries for [0, 2*pi)

struct TrigLut {
    q15_t sin_tbl[TRIG_LUT_SIZE];
};

inline q15_t sat_q15(q31_t x) {
    if (x > Q15_MAX) return Q15_MAX;
    if (x < Q15_MIN) return Q15_MIN;
    return static_cast<q15_t>(x);
}

inline q15_t mul_q15(q15_t a, q15_t b) {
    q31_t p = static_cast<q31_t>(a) * static_cast<q31_t>(b);
    return sat_q15((p + 16384) >> 15);
}

inline q15_t float_to_q15(double x) {
    if (x >= 0.999969482421875) return Q15_MAX;
    if (x <= -1.0) return Q15_MIN;
    double scaled = x * 32768.0;
    q31_t r = static_cast<q31_t>(scaled >= 0.0 ? (scaled + 0.5) : (scaled - 0.5));
    return sat_q15(r);
}

inline double q15_to_float(q15_t x) {
    return static_cast<double>(x) / 32768.0;
}

inline void init_trig_lut(TrigLut& lut) {
    constexpr double two_pi = 6.28318530717958647692;
    for (uint32_t i = 0; i < TRIG_LUT_SIZE; ++i) {
        double ang = two_pi * static_cast<double>(i) / static_cast<double>(TRIG_LUT_SIZE);
        lut.sin_tbl[i] = float_to_q15(sin(ang));
    }
}

// Angle in [0, 65535] maps linearly to [0, 2*pi)
inline void sin_cos_q15(const TrigLut& lut, uint16_t angle_u16, q15_t& sin_out, q15_t& cos_out) {
    uint32_t idx0 = (static_cast<uint32_t>(angle_u16) >> (16u - TRIG_LUT_BITS)) & (TRIG_LUT_SIZE - 1u);
    uint32_t idx1 = (idx0 + 1u) & (TRIG_LUT_SIZE - 1u);
    uint32_t frac = static_cast<uint32_t>(angle_u16) & ((1u << (16u - TRIG_LUT_BITS)) - 1u);

    q31_t s0 = lut.sin_tbl[idx0];
    q31_t s1 = lut.sin_tbl[idx1];
    sin_out = sat_q15(s0 + (((s1 - s0) * static_cast<q31_t>(frac)) >> (16u - TRIG_LUT_BITS)));

    uint32_t c_idx0 = (idx0 + (TRIG_LUT_SIZE >> 2)) & (TRIG_LUT_SIZE - 1u);
    uint32_t c_idx1 = (c_idx0 + 1u) & (TRIG_LUT_SIZE - 1u);
    q31_t c0 = lut.sin_tbl[c_idx0];
    q31_t c1 = lut.sin_tbl[c_idx1];
    cos_out = sat_q15(c0 + (((c1 - c0) * static_cast<q31_t>(frac)) >> (16u - TRIG_LUT_BITS)));
}

// Integer square root for Q30 -> Q15 vector magnitude limiting
inline uint32_t isqrt32(uint32_t n) {
    uint32_t x = n;
    uint32_t c = 0;
    uint32_t d = 1u << 30;
    while (d > n) d >>= 2;
    while (d != 0) {
        if (x >= c + d) {
            x -= c + d;
            c = (c >> 1) + d;
        } else {
            c >>= 1;
        }
        d >>= 2;
    }
    return c;
}

} // namespace foc

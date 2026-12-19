#ifndef POSE_GRAPH_SE2_HPP
#define POSE_GRAPH_SE2_HPP

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include <wasm_simd128.h>

namespace slam2d {

static constexpr double kPi = 3.14159265358979323846;
static constexpr double kTwoPi = 6.28318530717958647692;

struct Pose2 {
    double x;
    double y;
    double theta;
};

static inline double wrap_pi(double a) {
    while (a > kPi) a -= kTwoPi;
    while (a < -kPi) a += kTwoPi;
    return a;
}

static inline Pose2 se2_compose(const Pose2 &a, const Pose2 &b) {
    double c = cos(a.theta);
    double s = sin(a.theta);
    return Pose2{
        a.x + c * b.x - s * b.y,
        a.y + s * b.x + c * b.y,
        wrap_pi(a.theta + b.theta)
    };
}

static inline Pose2 se2_between(const Pose2 &a, const Pose2 &b) {
    double dx = b.x - a.x;
    double dy = b.y - a.y;
    double c = cos(a.theta);
    double s = sin(a.theta);
    return Pose2{
        c * dx + s * dy,
        -s * dx + c * dy,
        wrap_pi(b.theta - a.theta)
    };
}

/* Relaxed-SIMD 4-wide f32 fused multiply-add dot helper used in residual scoring */
static inline float relaxed_dot4(const float *a, const float *b) {
    v128_t va = wasm_v128_load(a);
    v128_t vb = wasm_v128_load(b);
    v128_t prod = wasm_f32x4_relaxed_madd(va, vb, wasm_f32x4_splat(0.0f));
    float out[4];
    wasm_v128_store(out, prod);
    return (out[0] + out[1]) + (out[2] + out[3]);
}

} // namespace slam2d

#endif

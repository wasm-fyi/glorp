#ifndef HYPERDUAL_HPP
#define HYPERDUAL_HPP

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

// 4-component Hyper-Dual number (f, f1, f2, f12) over {1, eps1, eps2, eps1*eps2}
// with eps1^2 = eps2^2 = 0 and eps1*eps2 != 0.
// Computes exact machine-precision 1st and 2nd directional derivatives simultaneously.
struct alignas(16) HDual {
    double f;
    double f1;
    double f2;
    double f12;

    constexpr HDual() : f(0.0), f1(0.0), f2(0.0), f12(0.0) {}
    constexpr HDual(double v) : f(v), f1(0.0), f2(0.0), f12(0.0) {}
    constexpr HDual(double v, double d1, double d2, double d12)
        : f(v), f1(d1), f2(d2), f12(d12) {}
};

static inline HDual operator+(const HDual &a, const HDual &b) {
    v128_t a0 = wasm_v128_load(&a.f);
    v128_t a1 = wasm_v128_load(&a.f2);
    v128_t b0 = wasm_v128_load(&b.f);
    v128_t b1 = wasm_v128_load(&b.f2);
    HDual r;
    wasm_v128_store(&r.f, wasm_f64x2_add(a0, b0));
    wasm_v128_store(&r.f2, wasm_f64x2_add(a1, b1));
    return r;
}

static inline HDual operator-(const HDual &a, const HDual &b) {
    v128_t a0 = wasm_v128_load(&a.f);
    v128_t a1 = wasm_v128_load(&a.f2);
    v128_t b0 = wasm_v128_load(&b.f);
    v128_t b1 = wasm_v128_load(&b.f2);
    HDual r;
    wasm_v128_store(&r.f, wasm_f64x2_sub(a0, b0));
    wasm_v128_store(&r.f2, wasm_f64x2_sub(a1, b1));
    return r;
}

static inline HDual operator-(const HDual &a) {
    return HDual(-a.f, -a.f1, -a.f2, -a.f12);
}

static inline HDual operator*(const HDual &a, const HDual &b) {
    return HDual(
        a.f * b.f,
        a.f * b.f1 + a.f1 * b.f,
        a.f * b.f2 + a.f2 * b.f,
        a.f * b.f12 + a.f1 * b.f2 + a.f2 * b.f1 + a.f12 * b.f
    );
}

static inline HDual operator*(double s, const HDual &a) {
    return HDual(s * a.f, s * a.f1, s * a.f2, s * a.f12);
}

static inline HDual operator/(const HDual &a, const HDual &b) {
    double inv = 1.0 / b.f;
    double inv2 = inv * inv;
    double inv3 = inv2 * inv;
    double q = a.f * inv;
    double q1 = (a.f1 * b.f - a.f * b.f1) * inv2;
    double q2 = (a.f2 * b.f - a.f * b.f2) * inv2;
    double q12 = (a.f12 * b.f - a.f * b.f12) * inv2
                 - (a.f1 * b.f2 + a.f2 * b.f1) * inv2
                 + 2.0 * a.f * b.f1 * b.f2 * inv3;
    return HDual(q, q1, q2, q12);
}

static inline HDual hd_sin(const HDual &u) {
    double s = sin(u.f);
    double c = cos(u.f);
    return HDual(s, c * u.f1, c * u.f2, c * u.f12 - s * u.f1 * u.f2);
}

static inline HDual hd_cos(const HDual &u) {
    double s = sin(u.f);
    double c = cos(u.f);
    return HDual(c, -s * u.f1, -s * u.f2, -s * u.f12 - c * u.f1 * u.f2);
}

static inline HDual hd_sqrt(const HDual &u) {
    double r = sqrt(u.f);
    double gp = 0.5 / r;
    double gpp = -0.25 / (r * u.f);
    return HDual(r, gp * u.f1, gp * u.f2, gp * u.f12 + gpp * u.f1 * u.f2);
}

static inline HDual hd_exp(const HDual &u) {
    double e = exp(u.f);
    return HDual(e, e * u.f1, e * u.f2, e * (u.f12 + u.f1 * u.f2));
}

struct IkTarget {
    double p_des[3];
    double R_des[9];
    double q_init[6];
};

struct IkResult {
    double q_sol[6];
    double final_loss;
    double pos_err;
    double grad_norm;
    int32_t iters;
    int32_t exn_fallbacks;
    uint32_t hess_fp;
};

extern "C" {
__attribute__((import_module("ik_exn"), import_name("ik_chol_6x6_guarded")))
int32_t ik_chol_6x6_guarded(const double *H_ptr, double *L_ptr, double lambda);
}

double ik_eval_loss_hd(const HDual q[6], const IkTarget *target);
void ik_eval_grad_hess(const double q[6], const IkTarget *target,
                       double *out_loss, double grad[6], double hess[36],
                       double *out_pos_err);
void ik_solve_newton(const IkTarget *target, IkResult *res);

#endif // HYPERDUAL_HPP

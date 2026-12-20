#pragma once

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include <wasm_simd128.h>

namespace fmm {

// Expansion order P = 16 gives ~10^-7 to 10^-10 relative accuracy for well-separated 2D boxes.
static constexpr int FMM_ORDER = 16;
static constexpr int FMM_TERMS = FMM_ORDER + 1;

struct alignas(16) Complex {
    double re;
    double im;

    constexpr Complex() : re(0.0), im(0.0) {}
    constexpr Complex(double r, double i) : re(r), im(i) {}

    inline Complex operator+(const Complex &o) const { return {re + o.re, im + o.im}; }
    inline Complex operator-(const Complex &o) const { return {re - o.re, im - o.im}; }
    inline Complex operator-() const { return {-re, -im}; }
    inline Complex operator*(double s) const { return {re * s, im * s}; }
    inline Complex operator*(const Complex &o) const {
        return {re * o.re - im * o.im, re * o.im + im * o.re};
    }
    inline Complex &operator+=(const Complex &o) {
        re += o.re;
        im += o.im;
        return *this;
    }
    inline Complex &operator-=(const Complex &o) {
        re -= o.re;
        im -= o.im;
        return *this;
    }
    inline double norm2() const { return re * re + im * im; }
};

inline Complex c_inv(const Complex &z) {
    double d = z.re * z.re + z.im * z.im;
    double inv_d = 1.0 / d;
    return {z.re * inv_d, -z.im * inv_d};
}

inline Complex c_log(const Complex &z) {
    double r2 = z.re * z.re + z.im * z.im;
    return {0.5 * log(r2), atan2(z.im, z.re)};
}

// SIMD128 f64x2 complex arithmetic: lane 0 = re, lane 1 = im
inline v128_t v_load_c(const Complex &c) {
    return wasm_v128_load(&c.re);
}

inline void v_store_c(Complex &c, v128_t v) {
    wasm_v128_store(&c.re, v);
}

// Complex multiply using wasm f64x2 SIMD128:
// a = [ar, ai], b = [br, bi]
// a_re = [ar, ar], a_im = [ai, ai], b_swap = [-bi, br]
// prod = a_re * b + a_im * b_swap = [ar*br - ai*bi, ar*bi + ai*br]
inline v128_t simd_cmul(v128_t a, v128_t b) {
    v128_t a_re = wasm_i64x2_shuffle(a, a, 0, 0);
    v128_t a_im = wasm_i64x2_shuffle(a, a, 1, 1);
    v128_t b_sw = wasm_i64x2_shuffle(b, b, 1, 0);
    v128_t sign = wasm_f64x2_make(-1.0, 1.0);
    v128_t p1 = wasm_f64x2_mul(a_re, b);
    v128_t p2 = wasm_f64x2_mul(a_im, wasm_f64x2_mul(b_sw, sign));
    return wasm_f64x2_add(p1, p2);
}

inline v128_t simd_cscale(v128_t a, double s) {
    return wasm_f64x2_mul(a, wasm_f64x2_splat(s));
}

// Precomputed tables: binomial coefficients up to 2*FMM_ORDER, reciprocals 1/k
struct FmmTables {
    double binom[2 * FMM_ORDER + 1][2 * FMM_ORDER + 1];
    double inv_k[FMM_ORDER + 1];
    double alt_sign[FMM_ORDER + 1];

    void init() {
        for (int n = 0; n <= 2 * FMM_ORDER; ++n) {
            for (int k = 0; k <= 2 * FMM_ORDER; ++k) {
                binom[n][k] = 0.0;
            }
            binom[n][0] = 1.0;
            for (int k = 1; k <= n; ++k) {
                binom[n][k] = binom[n - 1][k - 1] + binom[n - 1][k];
            }
        }
        inv_k[0] = 0.0;
        for (int k = 1; k <= FMM_ORDER; ++k) {
            inv_k[k] = 1.0 / static_cast<double>(k);
        }
        for (int k = 0; k <= FMM_ORDER; ++k) {
            alt_sign[k] = (k & 1) ? -1.0 : 1.0;
        }
    }
};

} // namespace fmm

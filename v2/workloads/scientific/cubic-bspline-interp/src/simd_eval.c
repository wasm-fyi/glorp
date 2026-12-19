#include <wasm_simd128.h>
#include <stdint.h>

// SIMD128 f64x2 batch evaluation of two cubic B-spline spans simultaneously:
// Evaluates (val, d1) using 4 basis weights & 4 control points per point.
double simd_bspline_dot_pair(
    const double *w0, const double *c0,
    const double *w1, const double *c1,
    double *out0, double *out1
) {
    v128_t a0 = wasm_f64x2_mul(wasm_v128_load(&w0[0]), wasm_v128_load(&c0[0]));
    v128_t b0 = wasm_f64x2_mul(wasm_v128_load(&w0[2]), wasm_v128_load(&c0[2]));
    v128_t s0 = wasm_f64x2_add(a0, b0);
    double r0 = wasm_f64x2_extract_lane(s0, 0) + wasm_f64x2_extract_lane(s0, 1);

    v128_t a1 = wasm_f64x2_mul(wasm_v128_load(&w1[0]), wasm_v128_load(&c1[0]));
    v128_t b1 = wasm_f64x2_mul(wasm_v128_load(&w1[2]), wasm_v128_load(&c1[2]));
    v128_t s1 = wasm_f64x2_add(a1, b1);
    double r1 = wasm_f64x2_extract_lane(s1, 0) + wasm_f64x2_extract_lane(s1, 1);

    *out0 = r0;
    *out1 = r1;
    return r0 * r0 + r1 * r1;
}

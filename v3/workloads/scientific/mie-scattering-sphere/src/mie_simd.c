#include "mie.h"
#include <wasm_simd128.h>

static void downward_d_rec(
    cpx_t *d_arr,
    int n,
    double inv_z_re,
    double inv_z_im,
    double cur_re,
    double cur_im
) {
    if (n <= 1) {
        return;
    }
    double fn = (double)n;
    double nz_re = fn * inv_z_re;
    double nz_im = fn * inv_z_im;
    double sum_re = cur_re + nz_re;
    double sum_im = cur_im + nz_im;
    double denom = sum_re * sum_re + sum_im * sum_im;
    double inv_re = sum_re / denom;
    double inv_im = -sum_im / denom;
    double next_re = nz_re - inv_re;
    double next_im = nz_im - inv_im;
    d_arr[n - 1].re = next_re;
    d_arr[n - 1].im = next_im;

    __attribute__((musttail)) return downward_d_rec(d_arr, n - 1, inv_z_re, inv_z_im, next_re, next_im);
}

void mie_downward_d_tail(
    cpx_t *d_arr,
    int n,
    double inv_z_re,
    double inv_z_im,
    double cur_re,
    double cur_im
) {
    downward_d_rec(d_arr, n, inv_z_re, inv_z_im, cur_re, cur_im);
}

/* Accumulates S1(theta) and S2(theta) across all scattering angles using
 * Wasm 3.0 relaxed-SIMD (f64x2 relaxed_madd + i64x2 relaxed_laneselect). */
void mie_simd_accum_angles(
    int nang,
    double fn_coef,
    double an_re, double an_im,
    double bn_re, double bn_im,
    const double *pi_arr,
    const double *tau_arr,
    double *s1_re, double *s1_im,
    double *s2_re, double *s2_im
) {
    const v128_t v_can_re = wasm_f64x2_splat(fn_coef * an_re);
    const v128_t v_can_im = wasm_f64x2_splat(fn_coef * an_im);
    const v128_t v_cbn_re = wasm_f64x2_splat(fn_coef * bn_re);
    const v128_t v_cbn_im = wasm_f64x2_splat(fn_coef * bn_im);
    const v128_t mask = wasm_i64x2_splat(-1LL);

    int j = 0;
    for (; j + 1 < nang; j += 2) {
        v128_t vp = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&pi_arr[j]), wasm_f64x2_splat(0.0), mask);
        v128_t vt = wasm_i64x2_relaxed_laneselect(wasm_v128_load(&tau_arr[j]), wasm_f64x2_splat(0.0), mask);

        v128_t s1r = wasm_v128_load(&s1_re[j]);
        v128_t s1i = wasm_v128_load(&s1_im[j]);
        v128_t s2r = wasm_v128_load(&s2_re[j]);
        v128_t s2i = wasm_v128_load(&s2_im[j]);

        s1r = wasm_f64x2_relaxed_madd(v_can_re, vp, wasm_f64x2_relaxed_madd(v_cbn_re, vt, s1r));
        s1i = wasm_f64x2_relaxed_madd(v_can_im, vp, wasm_f64x2_relaxed_madd(v_cbn_im, vt, s1i));
        s2r = wasm_f64x2_relaxed_madd(v_can_re, vt, wasm_f64x2_relaxed_madd(v_cbn_re, vp, s2r));
        s2i = wasm_f64x2_relaxed_madd(v_can_im, vt, wasm_f64x2_relaxed_madd(v_cbn_im, vp, s2i));

        wasm_v128_store(&s1_re[j], s1r);
        wasm_v128_store(&s1_im[j], s1i);
        wasm_v128_store(&s2_re[j], s2r);
        wasm_v128_store(&s2_im[j], s2i);
    }

    if (j < nang) {
        double p = pi_arr[j];
        double t = tau_arr[j];
        s1_re[j] += fn_coef * (an_re * p + bn_re * t);
        s1_im[j] += fn_coef * (an_im * p + bn_im * t);
        s2_re[j] += fn_coef * (an_re * t + bn_re * p);
        s2_im[j] += fn_coef * (an_im * t + bn_im * p);
    }
}

double mie_simd_phase_quadrature(const double *p11, const double *sin_theta, int nang, double dtheta) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int j = 0;
    for (; j + 1 < nang; j += 2) {
        v128_t vp = wasm_v128_load(&p11[j]);
        v128_t vs = wasm_v128_load(&sin_theta[j]);
        acc = wasm_f64x2_relaxed_madd(vp, vs, acc);
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (j < nang) {
        sum += p11[j] * sin_theta[j];
    }
    return sum * dtheta;
}

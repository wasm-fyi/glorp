#include <wasm_simd128.h>
#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include "glorp_shim.h"
#include "xxhash.h"

/* Computes 5th-order Jiang-Shu WENO-HJ backward (phi_x^-) and forward (phi_x^+)
 * derivatives along a single grid row using Wasm 3.0 relaxed-SIMD (f64x2).
 * `row` has stride 1 and padded indices [0 .. nx + 5], interior cells [3 .. nx + 2].
 */
void weno5_row_x_simd(
    const double *row,
    int nx,
    double inv_dx,
    double *out_dx_minus,
    double *out_dx_plus
) {
    const v128_t c13_12 = wasm_f64x2_splat(13.0 / 12.0);
    const v128_t c025 = wasm_f64x2_splat(0.25);
    const v128_t c2 = wasm_f64x2_splat(2.0);
    const v128_t c3 = wasm_f64x2_splat(3.0);
    const v128_t c4 = wasm_f64x2_splat(4.0);
    const v128_t c_eps = wasm_f64x2_splat(1e-6);
    const v128_t w0 = wasm_f64x2_splat(0.1);
    const v128_t w1 = wasm_f64x2_splat(0.6);
    const v128_t w2 = wasm_f64x2_splat(0.3);
    const v128_t mask = wasm_i64x2_splat(-1LL);

    const v128_t k_1_3 = wasm_f64x2_splat(1.0 / 3.0);
    const v128_t k_7_6 = wasm_f64x2_splat(-7.0 / 6.0);
    const v128_t k_11_6 = wasm_f64x2_splat(11.0 / 6.0);
    const v128_t k_m1_6 = wasm_f64x2_splat(-1.0 / 6.0);
    const v128_t k_5_6 = wasm_f64x2_splat(5.0 / 6.0);
    const v128_t k_1_3_b = wasm_f64x2_splat(1.0 / 3.0);

    int j = 0;
    for (; j + 1 < nx; j += 2) {
        int i = j + 3;
        /* Backward divided differences v1..v5 for phi_x^- */
        v128_t p_m3 = wasm_v128_load(&row[i - 3]);
        v128_t p_m2 = wasm_v128_load(&row[i - 2]);
        v128_t p_m1 = wasm_v128_load(&row[i - 1]);
        v128_t p_0  = wasm_v128_load(&row[i]);
        v128_t p_p1 = wasm_v128_load(&row[i + 1]);
        v128_t p_p2 = wasm_v128_load(&row[i + 2]);
        v128_t p_p3 = wasm_v128_load(&row[i + 3]);

        v128_t v_inv = wasm_f64x2_splat(inv_dx);
        v128_t dm2 = wasm_f64x2_mul(wasm_f64x2_sub(p_m2, p_m3), v_inv);
        v128_t dm1 = wasm_f64x2_mul(wasm_f64x2_sub(p_m1, p_m2), v_inv);
        v128_t d0  = wasm_f64x2_mul(wasm_f64x2_sub(p_0,  p_m1), v_inv);
        v128_t dp1 = wasm_f64x2_mul(wasm_f64x2_sub(p_p1, p_0),  v_inv);
        v128_t dp2 = wasm_f64x2_mul(wasm_f64x2_sub(p_p2, p_p1), v_inv);
        v128_t dp3 = wasm_f64x2_mul(wasm_f64x2_sub(p_p3, p_p2), v_inv);

        /* --- Left-biased WENO5 (phi_x^-) using (dm2, dm1, d0, dp1, dp2) --- */
        v128_t s0a = wasm_f64x2_add(wasm_f64x2_sub(dm2, wasm_f64x2_mul(c2, dm1)), d0);
        v128_t s0b = wasm_f64x2_add(wasm_f64x2_sub(dm2, wasm_f64x2_mul(c4, dm1)), wasm_f64x2_mul(c3, d0));
        v128_t b0 = wasm_f64x2_relaxed_madd(c13_12, wasm_f64x2_mul(s0a, s0a), wasm_f64x2_mul(c025, wasm_f64x2_mul(s0b, s0b)));

        v128_t s1a = wasm_f64x2_add(wasm_f64x2_sub(dm1, wasm_f64x2_mul(c2, d0)), dp1);
        v128_t s1b = wasm_f64x2_sub(dm1, dp1);
        v128_t b1 = wasm_f64x2_relaxed_madd(c13_12, wasm_f64x2_mul(s1a, s1a), wasm_f64x2_mul(c025, wasm_f64x2_mul(s1b, s1b)));

        v128_t s2a = wasm_f64x2_add(wasm_f64x2_sub(d0, wasm_f64x2_mul(c2, dp1)), dp2);
        v128_t s2b = wasm_f64x2_add(wasm_f64x2_sub(wasm_f64x2_mul(c3, d0), wasm_f64x2_mul(c4, dp1)), dp2);
        v128_t b2 = wasm_f64x2_relaxed_madd(c13_12, wasm_f64x2_mul(s2a, s2a), wasm_f64x2_mul(c025, wasm_f64x2_mul(s2b, s2b)));

        v128_t d0_e = wasm_f64x2_add(b0, c_eps);
        v128_t d1_e = wasm_f64x2_add(b1, c_eps);
        v128_t d2_e = wasm_f64x2_add(b2, c_eps);
        v128_t a0 = wasm_f64x2_div(w0, wasm_f64x2_mul(d0_e, d0_e));
        v128_t a1 = wasm_f64x2_div(w1, wasm_f64x2_mul(d1_e, d1_e));
        v128_t a2 = wasm_f64x2_div(w2, wasm_f64x2_mul(d2_e, d2_e));
        v128_t inv_asum = wasm_f64x2_div(wasm_f64x2_splat(1.0), wasm_f64x2_add(a0, wasm_f64x2_add(a1, a2)));

        v128_t q0 = wasm_f64x2_relaxed_madd(k_1_3, dm2, wasm_f64x2_relaxed_madd(k_7_6, dm1, wasm_f64x2_mul(k_11_6, d0)));
        v128_t q1 = wasm_f64x2_relaxed_madd(k_m1_6, dm1, wasm_f64x2_relaxed_madd(k_5_6, d0, wasm_f64x2_mul(k_1_3_b, dp1)));
        v128_t q2 = wasm_f64x2_relaxed_madd(k_1_3_b, d0, wasm_f64x2_relaxed_madd(k_5_6, dp1, wasm_f64x2_mul(k_m1_6, dp2)));

        v128_t phi_m = wasm_f64x2_mul(
            inv_asum,
            wasm_f64x2_relaxed_madd(a0, q0, wasm_f64x2_relaxed_madd(a1, q1, wasm_f64x2_mul(a2, q2)))
        );
        phi_m = wasm_i64x2_relaxed_laneselect(phi_m, wasm_f64x2_splat(0.0), mask);
        wasm_v128_store(&out_dx_minus[j], phi_m);

        /* --- Right-biased WENO5 (phi_x^+) using mirrored (dp3, dp2, dp1, d0, dm1) --- */
        v128_t r0a = wasm_f64x2_add(wasm_f64x2_sub(dp3, wasm_f64x2_mul(c2, dp2)), dp1);
        v128_t r0b = wasm_f64x2_add(wasm_f64x2_sub(dp3, wasm_f64x2_mul(c4, dp2)), wasm_f64x2_mul(c3, dp1));
        v128_t rb0 = wasm_f64x2_relaxed_madd(c13_12, wasm_f64x2_mul(r0a, r0a), wasm_f64x2_mul(c025, wasm_f64x2_mul(r0b, r0b)));

        v128_t r1a = wasm_f64x2_add(wasm_f64x2_sub(dp2, wasm_f64x2_mul(c2, dp1)), d0);
        v128_t r1b = wasm_f64x2_sub(dp2, d0);
        v128_t rb1 = wasm_f64x2_relaxed_madd(c13_12, wasm_f64x2_mul(r1a, r1a), wasm_f64x2_mul(c025, wasm_f64x2_mul(r1b, r1b)));

        v128_t r2a = wasm_f64x2_add(wasm_f64x2_sub(dp1, wasm_f64x2_mul(c2, d0)), dm1);
        v128_t r2b = wasm_f64x2_add(wasm_f64x2_sub(wasm_f64x2_mul(c3, dp1), wasm_f64x2_mul(c4, d0)), dm1);
        v128_t rb2 = wasm_f64x2_relaxed_madd(c13_12, wasm_f64x2_mul(r2a, r2a), wasm_f64x2_mul(c025, wasm_f64x2_mul(r2b, r2b)));

        v128_t rd0_e = wasm_f64x2_add(rb0, c_eps);
        v128_t rd1_e = wasm_f64x2_add(rb1, c_eps);
        v128_t rd2_e = wasm_f64x2_add(rb2, c_eps);
        v128_t ra0 = wasm_f64x2_div(w0, wasm_f64x2_mul(rd0_e, rd0_e));
        v128_t ra1 = wasm_f64x2_div(w1, wasm_f64x2_mul(rd1_e, rd1_e));
        v128_t ra2 = wasm_f64x2_div(w2, wasm_f64x2_mul(rd2_e, rd2_e));
        v128_t rinv = wasm_f64x2_div(wasm_f64x2_splat(1.0), wasm_f64x2_add(ra0, wasm_f64x2_add(ra1, ra2)));

        v128_t rq0 = wasm_f64x2_relaxed_madd(k_1_3, dp3, wasm_f64x2_relaxed_madd(k_7_6, dp2, wasm_f64x2_mul(k_11_6, dp1)));
        v128_t rq1 = wasm_f64x2_relaxed_madd(k_m1_6, dp2, wasm_f64x2_relaxed_madd(k_5_6, dp1, wasm_f64x2_mul(k_1_3_b, d0)));
        v128_t rq2 = wasm_f64x2_relaxed_madd(k_1_3_b, dp1, wasm_f64x2_relaxed_madd(k_5_6, d0, wasm_f64x2_mul(k_m1_6, dm1)));

        v128_t phi_p = wasm_f64x2_mul(
            rinv,
            wasm_f64x2_relaxed_madd(ra0, rq0, wasm_f64x2_relaxed_madd(ra1, rq1, wasm_f64x2_mul(ra2, rq2)))
        );
        wasm_v128_store(&out_dx_plus[j], phi_p);
    }

    if (j < nx) {
        int i = j + 3;
        double dm2 = (row[i - 2] - row[i - 3]) * inv_dx;
        double dm1 = (row[i - 1] - row[i - 2]) * inv_dx;
        double d0  = (row[i]     - row[i - 1]) * inv_dx;
        double dp1 = (row[i + 1] - row[i])     * inv_dx;
        double dp2 = (row[i + 2] - row[i + 1]) * inv_dx;
        double dp3 = (row[i + 3] - row[i + 2]) * inv_dx;

        double b0 = (13.0 / 12.0) * (dm2 - 2.0 * dm1 + d0) * (dm2 - 2.0 * dm1 + d0)
                  + 0.25 * (dm2 - 4.0 * dm1 + 3.0 * d0) * (dm2 - 4.0 * dm1 + 3.0 * d0);
        double b1 = (13.0 / 12.0) * (dm1 - 2.0 * d0 + dp1) * (dm1 - 2.0 * d0 + dp1)
                  + 0.25 * (dm1 - dp1) * (dm1 - dp1);
        double b2 = (13.0 / 12.0) * (d0 - 2.0 * dp1 + dp2) * (d0 - 2.0 * dp1 + dp2)
                  + 0.25 * (3.0 * d0 - 4.0 * dp1 + dp2) * (3.0 * d0 - 4.0 * dp1 + dp2);
        double a0 = 0.1 / ((b0 + 1e-6) * (b0 + 1e-6));
        double a1 = 0.6 / ((b1 + 1e-6) * (b1 + 1e-6));
        double a2 = 0.3 / ((b2 + 1e-6) * (b2 + 1e-6));
        double q0 = (1.0 / 3.0) * dm2 - (7.0 / 6.0) * dm1 + (11.0 / 6.0) * d0;
        double q1 = (-1.0 / 6.0) * dm1 + (5.0 / 6.0) * d0 + (1.0 / 3.0) * dp1;
        double q2 = (1.0 / 3.0) * d0 + (5.0 / 6.0) * dp1 - (1.0 / 6.0) * dp2;
        out_dx_minus[j] = (a0 * q0 + a1 * q1 + a2 * q2) / (a0 + a1 + a2);

        double rb0 = (13.0 / 12.0) * (dp3 - 2.0 * dp2 + dp1) * (dp3 - 2.0 * dp2 + dp1)
                   + 0.25 * (dp3 - 4.0 * dp2 + 3.0 * dp1) * (dp3 - 4.0 * dp2 + 3.0 * dp1);
        double rb1 = (13.0 / 12.0) * (dp2 - 2.0 * dp1 + d0) * (dp2 - 2.0 * dp1 + d0)
                   + 0.25 * (dp2 - d0) * (dp2 - d0);
        double rb2 = (13.0 / 12.0) * (dp1 - 2.0 * d0 + dm1) * (dp1 - 2.0 * d0 + dm1)
                   + 0.25 * (3.0 * dp1 - 4.0 * d0 + dm1) * (3.0 * dp1 - 4.0 * d0 + dm1);
        double ra0 = 0.1 / ((rb0 + 1e-6) * (rb0 + 1e-6));
        double ra1 = 0.6 / ((rb1 + 1e-6) * (rb1 + 1e-6));
        double ra2 = 0.3 / ((rb2 + 1e-6) * (rb2 + 1e-6));
        double rq0 = (1.0 / 3.0) * dp3 - (7.0 / 6.0) * dp2 + (11.0 / 6.0) * dp1;
        double rq1 = (-1.0 / 6.0) * dp2 + (5.0 / 6.0) * dp1 + (1.0 / 3.0) * d0;
        double rq2 = (1.0 / 3.0) * dp1 + (5.0 / 6.0) * d0 - (1.0 / 6.0) * dm1;
        out_dx_plus[j] = (ra0 * rq0 + ra1 * rq1 + ra2 * rq2) / (ra0 + ra1 + ra2);
    }
}

/* Tail-recursive narrow-band eikonal residual ||grad(phi)| - 1|_L2 accumulator
 * using Wasm 3.0 musttail. */
static double eikonal_band_tail(
    const double *phi,
    int stride,
    int nx,
    int ny,
    int idx,
    int total,
    double inv_2dx,
    double band_width,
    double sum_sq,
    uint32_t count
) {
    if (idx >= total) {
        return count > 0 ? sqrt(sum_sq / (double)count) : 0.0;
    }
    int iy = idx / nx;
    int ix = idx - iy * nx;
    int py = iy + 3;
    int px = ix + 3;
    double c = phi[py * stride + px];
    double next_sum = sum_sq;
    uint32_t next_cnt = count;
    if (fabs(c) <= band_width) {
        double gx = (phi[py * stride + px + 1] - phi[py * stride + px - 1]) * inv_2dx;
        double gy = (phi[(py + 1) * stride + px] - phi[(py - 1) * stride + px]) * inv_2dx;
        double err = sqrt(gx * gx + gy * gy) - 1.0;
        next_sum += err * err;
        next_cnt += 1u;
    }
    __attribute__((musttail)) return eikonal_band_tail(
        phi, stride, nx, ny, idx + 1, total, inv_2dx, band_width, next_sum, next_cnt
    );
}

double weno_eikonal_band_rms(
    const double *phi,
    int stride,
    int nx,
    int ny,
    double dx,
    double band_width
) {
    return eikonal_band_tail(phi, stride, nx, ny, 0, nx * ny, 0.5 / dx, band_width, 0.0, 0u);
}

uint64_t weno_xxh64(const void *data, size_t len, uint64_t seed) {
    return (uint64_t)XXH64(data, len, (XXH64_hash_t)seed);
}

_Noreturn void weno_trap(void) {
    __builtin_trap();
}

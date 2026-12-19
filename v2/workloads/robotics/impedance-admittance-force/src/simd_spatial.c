#include <stdint.h>
#include <wasm_simd128.h>

/*
 * SIMD128 6x6 matrix-vector product: out[i] = sum_{j=0..5} M[i*6 + j] * v[j]
 * Uses wasm_f64x2_t lanes over padded 8-column rows or 3x f64x2 chunks.
 */
void simd_mat6_vec(const double *M, const double *v, double *out) {
    v128_t v01 = wasm_v128_load(v + 0);
    v128_t v23 = wasm_v128_load(v + 2);
    v128_t v45 = wasm_v128_load(v + 4);

    for (int i = 0; i < 6; ++i) {
        const double *row = M + i * 6;
        v128_t m01 = wasm_v128_load(row + 0);
        v128_t m23 = wasm_v128_load(row + 2);
        v128_t m45 = wasm_v128_load(row + 4);

        v128_t acc = wasm_f64x2_mul(m01, v01);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(m23, v23));
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(m45, v45));

        out[i] = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    }
}

/*
 * SIMD128 6x6 block-diagonal congruence transform for spatial stiffness/damping:
 *   K_world = Rb * diag(kdiag[0..5]) * Rb^T, where Rb = blkdiag(R, R).
 * R is 3x3 row-major; K_out is 6x6 row-major.
 */
void simd_rotate_spatial_diag(const double *R, const double *kdiag, double *K_out) {
    /* Zero 36 doubles (18 v128 stores) */
    v128_t vzero = wasm_f64x2_splat(0.0);
    for (int i = 0; i < 36; i += 2) {
        wasm_v128_store(K_out + i, vzero);
    }

    /* Upper-left 3x3 block: R * diag(kdiag[0..2]) * R^T */
    v128_t kt = wasm_v128_load(kdiag + 0);
    double k0 = wasm_f64x2_extract_lane(kt, 0);
    double k1 = wasm_f64x2_extract_lane(kt, 1);
    double k2 = kdiag[2];

    for (int i = 0; i < 3; ++i) {
        double r0 = R[i * 3 + 0] * k0;
        double r1 = R[i * 3 + 1] * k1;
        double r2 = R[i * 3 + 2] * k2;
        for (int j = 0; j < 3; ++j) {
            K_out[i * 6 + j] = r0 * R[j * 3 + 0] + r1 * R[j * 3 + 1] + r2 * R[j * 3 + 2];
        }
    }

    /* Lower-right 3x3 block: R * diag(kdiag[3..5]) * R^T */
    double kr0 = kdiag[3];
    double kr1 = kdiag[4];
    double kr2 = kdiag[5];
    for (int i = 0; i < 3; ++i) {
        double r0 = R[i * 3 + 0] * kr0;
        double r1 = R[i * 3 + 1] * kr1;
        double r2 = R[i * 3 + 2] * kr2;
        for (int j = 0; j < 3; ++j) {
            K_out[(i + 3) * 6 + (j + 3)] =
                r0 * R[j * 3 + 0] + r1 * R[j * 3 + 1] + r2 * R[j * 3 + 2];
        }
    }
}

/*
 * SIMD128 wrench combination:
 *   f_cmd[i] = -K_err[i] - D_vel[i] + f_ff[i], clamped to +/- max_wrench[i].
 */
void simd_combine_clamp_wrench(
    const double *k_err,
    const double *d_vel,
    const double *f_ff,
    const double *max_w,
    double *f_cmd
) {
    for (int i = 0; i < 6; i += 2) {
        v128_t vk = wasm_v128_load(k_err + i);
        v128_t vd = wasm_v128_load(d_vel + i);
        v128_t vf = wasm_v128_load(f_ff + i);
        v128_t vm = wasm_v128_load(max_w + i);
        v128_t vnegm = wasm_f64x2_neg(vm);

        v128_t w = wasm_f64x2_sub(vf, wasm_f64x2_add(vk, vd));
        w = wasm_f64x2_min(wasm_f64x2_max(w, vnegm), vm);
        wasm_v128_store(f_cmd + i, w);
    }
}

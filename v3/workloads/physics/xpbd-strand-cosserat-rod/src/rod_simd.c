#include "cosserat.h"
#include <wasm_simd128.h>

/* Vectorized Darboux quaternion double-cover sign selection (+1 or -1)
 * using Wasm 3.0 relaxed-SIMD i64x2_relaxed_laneselect.
 */
void rod_simd_hemisphere_sign(
    const double *darboux_curr,
    const double *darboux_rest,
    double *signs_out,
    int n_joints
) {
    v128_t v_pos = wasm_f64x2_splat(1.0);
    v128_t v_neg = wasm_f64x2_splat(-1.0);
    v128_t v_zero = wasm_f64x2_splat(0.0);

    int j = 0;
    for (; j + 1 < n_joints; j += 2) {
        double d0 = darboux_curr[j * 3 + 0] * darboux_rest[j * 3 + 0] +
                    darboux_curr[j * 3 + 1] * darboux_rest[j * 3 + 1] +
                    darboux_curr[j * 3 + 2] * darboux_rest[j * 3 + 2];
        double d1 = darboux_curr[(j + 1) * 3 + 0] * darboux_rest[(j + 1) * 3 + 0] +
                    darboux_curr[(j + 1) * 3 + 1] * darboux_rest[(j + 1) * 3 + 1] +
                    darboux_curr[(j + 1) * 3 + 2] * darboux_rest[(j + 1) * 3 + 2];
        v128_t vd = wasm_f64x2_make(d0, d1);
        v128_t mask = wasm_f64x2_ge(vd, v_zero);
        v128_t res = wasm_i64x2_relaxed_laneselect(v_pos, v_neg, mask);
        wasm_v128_store(&signs_out[j], res);
    }
    if (j < n_joints) {
        double d0 = darboux_curr[j * 3 + 0] * darboux_rest[j * 3 + 0] +
                    darboux_curr[j * 3 + 1] * darboux_rest[j * 3 + 1] +
                    darboux_curr[j * 3 + 2] * darboux_rest[j * 3 + 2];
        signs_out[j] = (d0 >= 0.0) ? 1.0 : -1.0;
    }
}

/* Predicts free-particle positions while masking pinned/kinematic particles (inv_mass == 0)
 * using Wasm 3.0 relaxed-SIMD i64x2_relaxed_laneselect.
 */
void rod_simd_predict_positions(
    RodVec3 *pos,
    RodVec3 *prev_pos,
    RodVec3 *vel,
    const double *inv_mass,
    RodVec3 gravity,
    double dt,
    int n_nodes
) {
    v128_t v_zero = wasm_f64x2_splat(0.0);
    for (int i = 0; i < n_nodes; i++) {
        prev_pos[i] = pos[i];
        int64_t m64 = (inv_mass[i] > 0.0) ? -1LL : 0LL;
        v128_t mask = wasm_i64x2_splat(m64);

        v128_t v_xy = wasm_v128_load(&vel[i].x);
        v128_t g_xy = wasm_f64x2_make(gravity.x * dt, gravity.y * dt);
        v128_t upd_xy = wasm_i64x2_relaxed_laneselect(wasm_f64x2_add(v_xy, g_xy), v_zero, mask);
        wasm_v128_store(&vel[i].x, upd_xy);
        if (inv_mass[i] > 0.0) {
            vel[i].z += gravity.z * dt;
            pos[i].x += vel[i].x * dt;
            pos[i].y += vel[i].y * dt;
            pos[i].z += vel[i].z * dt;
        }
    }
}

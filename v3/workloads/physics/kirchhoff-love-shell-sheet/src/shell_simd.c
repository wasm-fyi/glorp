#include <stdint.h>
#include <wasm_simd128.h>

/* Symplectic Velocity-Verlet / Rayleigh-damped integrator using Wasm 3.0 relaxed-simd FMA */
void shell_simd_integrate(
    double *pos_xyz,
    double *vel_xyz,
    const double *frc_xyz,
    const double *mass,
    const uint8_t *pinned,
    const double *pin_xyz,
    int32_t n_verts,
    double dt,
    double damping,
    double gravity_z
) {
    v128_t v_damp = wasm_f64x2_splat(damping);
    v128_t v_dt = wasm_f64x2_splat(dt);

    for (int32_t i = 0; i < n_verts; i++) {
        int32_t base = i * 3;
        if (pinned[i]) {
            pos_xyz[base + 0] = pin_xyz[base + 0];
            pos_xyz[base + 1] = pin_xyz[base + 1];
            pos_xyz[base + 2] = pin_xyz[base + 2];
            vel_xyz[base + 0] = 0.0;
            vel_xyz[base + 1] = 0.0;
            vel_xyz[base + 2] = 0.0;
            continue;
        }
        double inv_m = 1.0 / (mass[i] > 1e-12 ? mass[i] : 1e-12);
        v128_t v_dt_invm = wasm_f64x2_splat(dt * inv_m);

        /* x, y components via f64x2.relaxed_madd */
        v128_t v_xy = wasm_v128_load(&vel_xyz[base]);
        v128_t f_xy = wasm_v128_load(&frc_xyz[base]);
        v128_t p_xy = wasm_v128_load(&pos_xyz[base]);

        v_xy = wasm_f64x2_mul(v_xy, v_damp);
        v_xy = wasm_f64x2_relaxed_madd(f_xy, v_dt_invm, v_xy);
        p_xy = wasm_f64x2_relaxed_madd(v_xy, v_dt, p_xy);

        wasm_v128_store(&vel_xyz[base], v_xy);
        wasm_v128_store(&pos_xyz[base], p_xy);

        /* z component with gravity */
        double vz = vel_xyz[base + 2] * damping + (frc_xyz[base + 2] * inv_m + gravity_z) * dt;
        vel_xyz[base + 2] = vz;
        pos_xyz[base + 2] += vz * dt;
    }
}

__attribute__((noinline))
static double tail_kinetic_rec(const double *vel_xyz, const double *mass, int32_t idx, int32_t n, double acc) {
    if (idx >= n) return acc;
    int32_t b = idx * 3;
    double v2 = vel_xyz[b] * vel_xyz[b] + vel_xyz[b + 1] * vel_xyz[b + 1] + vel_xyz[b + 2] * vel_xyz[b + 2];
    __attribute__((musttail))
    return tail_kinetic_rec(vel_xyz, mass, idx + 1, n, acc + 0.5 * mass[idx] * v2);
}

double shell_kinetic_energy(const double *vel_xyz, const double *mass, int32_t n_verts) {
    return tail_kinetic_rec(vel_xyz, mass, 0, n_verts, 0.0);
}

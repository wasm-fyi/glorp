#include "sim.h"

void sim_compute_diagnostics(const ParticleSystem *ps, SimDiagnostics *diag) {
    double ke = 0.0;
    double pe = 0.0;
    double px = 0.0, py = 0.0, pz = 0.0;
    double lx = 0.0, ly = 0.0, lz = 0.0;

    for (int32_t i = 0; i < ps->n; i++) {
        double m = (double)ps->mass[i];
        double vx = (double)ps->vx[i];
        double vy = (double)ps->vy[i];
        double vz = (double)ps->vz[i];
        double rx = (double)ps->px[i];
        double ry = (double)ps->py[i];
        double rz = (double)ps->pz[i];

        ke += 0.5 * m * (vx * vx + vy * vy + vz * vz);
        pe += 0.5 * m * (double)ps->pot[i];
        px += m * vx;
        py += m * vy;
        pz += m * vz;
        lx += m * (ry * vz - rz * vy);
        ly += m * (rz * vx - rx * vz);
        lz += m * (rx * vy - ry * vx);
    }

    diag->kinetic_energy = ke;
    diag->potential_energy = pe;
    diag->total_energy = ke + pe;
    diag->virial_ratio = (pe < -1e-9) ? (2.0 * ke / (-pe)) : 0.0;
    diag->mom_x = px;
    diag->mom_y = py;
    diag->mom_z = pz;
    diag->ang_x = lx;
    diag->ang_y = ly;
    diag->ang_z = lz;
}

static void sim_kick_simd(ParticleSystem *ps, float half_dt) {
    v128_t hdt = wasm_f32x4_splat(half_dt);
    for (int32_t i = 0; i < ps->n; i += 4) {
        v128_t vx = wasm_f32x4_add(wasm_v128_load(ps->vx + i), wasm_f32x4_mul(wasm_v128_load(ps->ax + i), hdt));
        v128_t vy = wasm_f32x4_add(wasm_v128_load(ps->vy + i), wasm_f32x4_mul(wasm_v128_load(ps->ay + i), hdt));
        v128_t vz = wasm_f32x4_add(wasm_v128_load(ps->vz + i), wasm_f32x4_mul(wasm_v128_load(ps->az + i), hdt));
        wasm_v128_store(ps->vx + i, vx);
        wasm_v128_store(ps->vy + i, vy);
        wasm_v128_store(ps->vz + i, vz);
    }
}

static void sim_drift_simd(ParticleSystem *ps, float dt) {
    v128_t vdt = wasm_f32x4_splat(dt);
    for (int32_t i = 0; i < ps->n; i += 4) {
        v128_t px = wasm_f32x4_add(wasm_v128_load(ps->px + i), wasm_f32x4_mul(wasm_v128_load(ps->vx + i), vdt));
        v128_t py = wasm_f32x4_add(wasm_v128_load(ps->py + i), wasm_f32x4_mul(wasm_v128_load(ps->vy + i), vdt));
        v128_t pz = wasm_f32x4_add(wasm_v128_load(ps->pz + i), wasm_f32x4_mul(wasm_v128_load(ps->vz + i), vdt));
        wasm_v128_store(ps->px + i, px);
        wasm_v128_store(ps->py + i, py);
        wasm_v128_store(ps->pz + i, pz);
    }
}

/* Symplectic Kick-Drift-Kick (KDK) Velocity Verlet integration over `steps` timesteps. */
void sim_run_leapfrog(ParticleSystem *ps, Octree *tree, int32_t steps, float dt,
                      SimDiagnostics *init_diag, SimDiagnostics *final_diag) {
    uint64_t quad_evals = 0;
    uint64_t leaf_evals = 0;

    /* Initial octree build and force evaluation at t = 0 */
    sim_build_octree(ps, tree);
    sim_compute_gravity_bh(ps, tree, &quad_evals, &leaf_evals);
    sim_compute_diagnostics(ps, init_diag);
    init_diag->rms_rel_force_err = sim_verify_direct_accuracy(ps, 64);

    float half_dt = 0.5f * dt;
    for (int32_t s = 0; s < steps; s++) {
        /* 1. Half-kick v(t + dt/2) = v(t) + (dt/2) * a(t) */
        sim_kick_simd(ps, half_dt);
        /* 2. Full-drift x(t + dt) = x(t) + dt * v(t + dt/2) */
        sim_drift_simd(ps, dt);
        /* 3. Rebuild 3D Morton-ordered octree & evaluate quadrupole gravity a(t + dt) */
        sim_build_octree(ps, tree);
        sim_compute_gravity_bh(ps, tree, &quad_evals, &leaf_evals);
        /* 4. Half-kick v(t + dt) = v(t + dt/2) + (dt/2) * a(t + dt) */
        sim_kick_simd(ps, half_dt);
    }

    sim_compute_diagnostics(ps, final_diag);
    final_diag->quad_evals = quad_evals;
    final_diag->leaf_evals = leaf_evals;
    final_diag->rms_rel_force_err = sim_verify_direct_accuracy(ps, 64);
}

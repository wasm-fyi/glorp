#include "nbody.h"
#include <math.h>
#include <wasm_simd128.h>

void nbody_compute_accel_simd(NBodySoA *s) {
    const v128_t eps2_v = wasm_f64x2_splat(NBODY_EPS2);

    for (int i = 0; i < NBODY_COUNT; ++i) {
        const v128_t xi = wasm_f64x2_splat(s->px[i]);
        const v128_t yi = wasm_f64x2_splat(s->py[i]);
        const v128_t zi = wasm_f64x2_splat(s->pz[i]);

        v128_t acc_x = wasm_f64x2_splat(0.0);
        v128_t acc_y = wasm_f64x2_splat(0.0);
        v128_t acc_z = wasm_f64x2_splat(0.0);

        for (int j = 0; j < NBODY_COUNT; j += 2) {
            v128_t xj = wasm_v128_load(&s->px[j]);
            v128_t yj = wasm_v128_load(&s->py[j]);
            v128_t zj = wasm_v128_load(&s->pz[j]);
            v128_t mj = wasm_v128_load(&s->mass[j]);

            v128_t dx = wasm_f64x2_sub(xj, xi);
            v128_t dy = wasm_f64x2_sub(yj, yi);
            v128_t dz = wasm_f64x2_sub(zj, zi);

            v128_t r2 = wasm_f64x2_add(
                wasm_f64x2_add(wasm_f64x2_mul(dx, dx), wasm_f64x2_mul(dy, dy)),
                wasm_f64x2_add(wasm_f64x2_mul(dz, dz), eps2_v)
            );
            v128_t r = wasm_f64x2_sqrt(r2);
            v128_t inv_r3 = wasm_f64x2_div(mj, wasm_f64x2_mul(r2, r));

            // Self-interaction (dx=dy=dz=0) contributes 0 naturally
            acc_x = wasm_f64x2_add(acc_x, wasm_f64x2_mul(dx, inv_r3));
            acc_y = wasm_f64x2_add(acc_y, wasm_f64x2_mul(dy, inv_r3));
            acc_z = wasm_f64x2_add(acc_z, wasm_f64x2_mul(dz, inv_r3));
        }

        s->ax[i] = wasm_f64x2_extract_lane(acc_x, 0) + wasm_f64x2_extract_lane(acc_x, 1);
        s->ay[i] = wasm_f64x2_extract_lane(acc_y, 0) + wasm_f64x2_extract_lane(acc_y, 1);
        s->az[i] = wasm_f64x2_extract_lane(acc_z, 0) + wasm_f64x2_extract_lane(acc_z, 1);
    }
}

void nbody_step_verlet_simd(NBodySoA *s, double dt) {
    const v128_t half_dt = wasm_f64x2_splat(0.5 * dt);
    const v128_t dt_v = wasm_f64x2_splat(dt);

    // Kick-drift: v += 0.5*dt*a, x += dt*v
    for (int i = 0; i < NBODY_COUNT; i += 2) {
        v128_t vx = wasm_f64x2_add(wasm_v128_load(&s->vx[i]), wasm_f64x2_mul(half_dt, wasm_v128_load(&s->ax[i])));
        v128_t vy = wasm_f64x2_add(wasm_v128_load(&s->vy[i]), wasm_f64x2_mul(half_dt, wasm_v128_load(&s->ay[i])));
        v128_t vz = wasm_f64x2_add(wasm_v128_load(&s->vz[i]), wasm_f64x2_mul(half_dt, wasm_v128_load(&s->az[i])));

        wasm_v128_store(&s->vx[i], vx);
        wasm_v128_store(&s->vy[i], vy);
        wasm_v128_store(&s->vz[i], vz);

        wasm_v128_store(&s->px[i], wasm_f64x2_add(wasm_v128_load(&s->px[i]), wasm_f64x2_mul(dt_v, vx)));
        wasm_v128_store(&s->py[i], wasm_f64x2_add(wasm_v128_load(&s->py[i]), wasm_f64x2_mul(dt_v, vy)));
        wasm_v128_store(&s->pz[i], wasm_f64x2_add(wasm_v128_load(&s->pz[i]), wasm_f64x2_mul(dt_v, vz)));
    }

    nbody_compute_accel_simd(s);

    // Second half-kick: v += 0.5*dt*a_new
    for (int i = 0; i < NBODY_COUNT; i += 2) {
        wasm_v128_store(&s->vx[i], wasm_f64x2_add(wasm_v128_load(&s->vx[i]), wasm_f64x2_mul(half_dt, wasm_v128_load(&s->ax[i]))));
        wasm_v128_store(&s->vy[i], wasm_f64x2_add(wasm_v128_load(&s->vy[i]), wasm_f64x2_mul(half_dt, wasm_v128_load(&s->ay[i]))));
        wasm_v128_store(&s->vz[i], wasm_f64x2_add(wasm_v128_load(&s->vz[i]), wasm_f64x2_mul(half_dt, wasm_v128_load(&s->az[i]))));
    }
}

NBodyInvariants nbody_invariants(const NBodySoA *s) {
    NBodyInvariants inv = {0.0, 0.0, 0.0, 0.0, 0.0, 0.0};
    for (int i = 0; i < NBODY_COUNT; ++i) {
        double m = s->mass[i];
        double vx = s->vx[i], vy = s->vy[i], vz = s->vz[i];
        double px = s->px[i], py = s->py[i], pz = s->pz[i];
        inv.kinetic += 0.5 * m * (vx * vx + vy * vy + vz * vz);
        inv.lx += m * (py * vz - pz * vy);
        inv.ly += m * (pz * vx - px * vz);
        inv.lz += m * (px * vy - py * vx);

        for (int j = i + 1; j < NBODY_COUNT; ++j) {
            double dx = s->px[j] - px;
            double dy = s->py[j] - py;
            double dz = s->pz[j] - pz;
            double r = sqrt(dx * dx + dy * dy + dz * dz + NBODY_EPS2);
            inv.potential -= (m * s->mass[j]) / r;
        }
    }
    inv.total_energy = inv.kinetic + inv.potential;
    return inv;
}

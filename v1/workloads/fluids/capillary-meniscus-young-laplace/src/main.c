#include "young_laplace.h"
#include "glorp_shim.h"
#include <math.h>

static inline uint64_t hash_f64(uint64_t h, double x) {
    int64_t q = (x >= 0.0) ? (int64_t)(x * 1e6 + 0.5) : (int64_t)(x * 1e6 - 0.5);
    return glorp_fnv1a64_u64(h, (uint64_t)q);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();

    /* 1. Exact spherical cap limit verification (Bo = 0, R = 1 => b = 1) */
    {
        ShootingConfig cfg = {
            .regime = REGIME_SESSILE_DROP,
            .bond = 0.0,
            .apex_curv = 1.0,
            .target_angle = M_PI * 0.5, /* Hemisphere */
            .target_radius = 0.0,
            .bridge_height = 0.0,
            .ds = 0.002,
            .max_steps = 2000
        };
        DropProfileResult hemi;
        yl_integrate_drop(&cfg, &hemi);
        double exact_vol = (2.0 / 3.0) * M_PI;
        double exact_area = 2.0 * M_PI;
        if (fabs(hemi.volume - exact_vol) > 1e-3 || fabs(hemi.surface_area - exact_area) > 1e-3) {
            return 0xDEAD0001ULL;
        }
        if (fabs(hemi.r_end - 1.0) > 1e-3 || fabs(hemi.z_end - 1.0) > 1e-3) {
            return 0xDEAD0002ULL;
        }
        h = glorp_fnv1a64_u64(h, hemi.profile_hash);
        h = hash_f64(h, hemi.volume);
    }

    /* 2. Sessile droplet shooting across Bond numbers and contact angles */
    const double sessile_bonds[4] = { 0.25, 0.80, 1.80, 3.20 };
    const double sessile_angles[3] = { 1.10, 1.75, 2.35 };
    const double target_vols[3] = { 0.85, 1.40, 2.10 };

    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 3; j++) {
            double b_sol = 0.0;
            DropProfileResult res;
            if (!yl_shoot_sessile_for_volume(sessile_bonds[i], sessile_angles[j], target_vols[j], &b_sol, &res)) {
                return 0xDEAD0100ULL | (uint64_t)(i * 16 + j);
            }
            if (res.laplace_residual > 1e-6) {
                return 0xDEAD0200ULL | (uint64_t)(i * 16 + j);
            }
            h = glorp_fnv1a64_u64(h, res.profile_hash);
            h = hash_f64(h, b_sol);
            h = hash_f64(h, res.max_radius);
            h = hash_f64(h, res.z_end);
        }
    }

    /* 3. Pendant meniscus shooting for capillary tensiometry */
    const double pendant_bonds[4] = { 0.15, 0.35, 0.60, 0.90 };
    const double needle_radii[3] = { 0.42, 0.50, 0.58 };
    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 3; j++) {
            double b_sol = 0.0;
            DropProfileResult res;
            if (!yl_shoot_pendant_to_radius(pendant_bonds[i], needle_radii[j], 1.15, &b_sol, &res)) {
                return 0xDEAD0300ULL | (uint64_t)(i * 16 + j);
            }
            h = glorp_fnv1a64_u64(h, res.profile_hash);
            h = hash_f64(h, b_sol);
            h = hash_f64(h, res.volume);
            h = hash_f64(h, res.max_radius);
        }
    }

    /* 4. Axisymmetric liquid bridges between parallel plates */
    const double bridge_r0[3] = { 0.85, 0.95, 1.05 };
    const double bridge_r1[3] = { 0.80, 0.95, 1.10 };
    const double bridge_bo[2] = { 0.0, 0.35 };
    for (int i = 0; i < 3; i++) {
        for (int k = 0; k < 2; k++) {
            double phi0 = 0.0;
            DropProfileResult res;
            if (!yl_shoot_liquid_bridge(bridge_r0[i], bridge_r1[i], 0.90, bridge_bo[k], &phi0, &res)) {
                return 0xDEAD0400ULL | (uint64_t)(i * 16 + k);
            }
            h = glorp_fnv1a64_u64(h, res.profile_hash);
            h = hash_f64(h, phi0);
            h = hash_f64(h, res.neck_radius);
            h = hash_f64(h, res.volume);
        }
    }

    return h;
}

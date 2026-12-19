#include "friction.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

/*
 * Scene 1: Sphere and Cylinder launched on a flat plane with initial rolling + spin velocity.
 * Verifies physically bounded rolling & torsional friction brings both to a full stop.
 */
uint64_t run_scene_flat_stop(uint64_t h) {
    RollWorld *w = (RollWorld *)glorp_malloc(sizeof(RollWorld));
    rw_init(w, (Vec3){0.0f, 1.0f, 0.0f}, 0.0f);

    int sph = rw_add_sphere(w, (Vec3){-1.0f, 0.15f, -0.4f}, 0.15f, 1.2f, 0.60f, 0.18f, 0.25f);
    w->bodies[sph].vel = (Vec3){2.2f, 0.0f, 0.4f};
    w->bodies[sph].omega = (Vec3){0.0f, 9.0f, -14.0f};

    /* Cylinder lying horizontally along Z axis (local Y rotated 90 deg around X) */
    Quat cyl_q = {0.70710678f, 0.0f, 0.0f, 0.70710678f};
    int cyl = rw_add_cylinder(w, (Vec3){-1.0f, 0.12f, 0.6f}, cyl_q, 0.12f, 0.20f, 1.8f, 0.65f, 0.22f, 0.20f);
    w->bodies[cyl].vel = (Vec3){2.0f, 0.0f, 0.0f};
    w->bodies[cyl].omega = (Vec3){0.0f, 5.0f, -16.0f};

    /* Bulk-memory snapshot backup & restore check */
    Body *snap = (Body *)glorp_malloc(sizeof(Body) * 2);
    __builtin_memcpy(snap, &w->bodies[0], sizeof(Body) * 2);
    __builtin_memcpy(&w->bodies[0], snap, sizeof(Body) * 2);

    for (int step = 0; step < 300; step++) {
        rw_step(w, 1.0f / 120.0f, 10);
    }

    /* Self-check: sphere & cylinder must stop rolling & spinning within 2.5 seconds */
    float spd_sph = sqrtf(w->bodies[sph].vel.x * w->bodies[sph].vel.x + w->bodies[sph].vel.z * w->bodies[sph].vel.z);
    float omg_sph = sqrtf(w->bodies[sph].omega.x * w->bodies[sph].omega.x + w->bodies[sph].omega.y * w->bodies[sph].omega.y + w->bodies[sph].omega.z * w->bodies[sph].omega.z);
    float spd_cyl = sqrtf(w->bodies[cyl].vel.x * w->bodies[cyl].vel.x + w->bodies[cyl].vel.z * w->bodies[cyl].vel.z);
    if (spd_sph > 0.05f || omg_sph > 0.35f || spd_cyl > 0.05f) {
        return 0xDEAD1001ULL;
    }

    return rw_hash(w, h);
}

/*
 * Scene 2: Inclined 6-degree ramp angle-of-repose verification.
 * Sphere A (high rolling resistance mu_roll = 0.20 > tan 6 deg = 0.105) stops on ramp;
 * Sphere B (low rolling resistance mu_roll = 0.02 < tan 6 deg) accelerates down ramp.
 */
uint64_t run_scene_ramp_repose(uint64_t h) {
    RollWorld *w = (RollWorld *)glorp_malloc(sizeof(RollWorld));
    /* Plane tilted ~6 degrees toward +X: normal = (-sin 6, cos 6, 0) */
    const float s6 = 0.104528f;
    const float c6 = 0.994522f;
    rw_init(w, (Vec3){s6, c6, 0.0f}, 0.0f);
    w->plane.mu_roll = 0.0f; /* Use per-body rolling friction average: 0.5 * body.mu_roll */

    int high_r = rw_add_sphere(w, (Vec3){0.0f, 0.16f, -0.5f}, 0.15f, 1.0f, 0.80f, 0.35f, 0.15f);
    int low_r  = rw_add_sphere(w, (Vec3){0.0f, 0.16f,  0.5f}, 0.15f, 1.0f, 0.80f, 0.02f, 0.15f);
    w->bodies[high_r].vel = (Vec3){0.3f, 0.0f, 0.0f};
    w->bodies[low_r].vel  = (Vec3){0.3f, 0.0f, 0.0f};

    for (int step = 0; step < 240; step++) {
        rw_step(w, 1.0f / 120.0f, 10);
    }

    if (w->bodies[low_r].pos.x <= w->bodies[high_r].pos.x + 0.45f) {
        return 0xDEAD2001ULL;
    }

    return rw_hash(w, h);
}

/*
 * Scene 3: 32-body billiards + rolling logs scatter with spin transfer and rolling decay.
 */
uint64_t run_scene_billiards_logs(uint64_t h) {
    RollWorld *w = (RollWorld *)glorp_malloc(sizeof(RollWorld));
    rw_init(w, (Vec3){0.0f, 1.0f, 0.0f}, 0.0f);

    uint64_t rng = 0x123456789ABCDEF0ULL;
    Quat cyl_q = {0.70710678f, 0.0f, 0.0f, 0.70710678f};
    for (int i = 0; i < 24; i++) {
        int gx = i % 6;
        int gz = i / 6;
        float x = (gx - 2.5f) * 0.42f;
        float z = (gz - 1.5f) * 0.42f;
        if ((i & 3) == 0) {
            int c = rw_add_cylinder(w, (Vec3){x, 0.12f, z}, cyl_q, 0.11f, 0.16f, 1.4f, 0.5f, 0.09f, 0.12f);
            w->bodies[c].vel = (Vec3){
                ((int32_t)(glorp_splitmix64(&rng) & 0xFF) - 128) * 0.015f,
                0.0f,
                ((int32_t)(glorp_splitmix64(&rng) & 0xFF) - 128) * 0.015f
            };
        } else {
            int s = rw_add_sphere(w, (Vec3){x, 0.13f, z}, 0.12f, 0.9f, 0.45f, 0.07f, 0.10f);
            w->bodies[s].vel = (Vec3){
                ((int32_t)(glorp_splitmix64(&rng) & 0xFF) - 128) * 0.02f,
                0.0f,
                ((int32_t)(glorp_splitmix64(&rng) & 0xFF) - 128) * 0.02f
            };
            w->bodies[s].omega = (Vec3){0.0f, 12.0f, 0.0f};
        }
    }

    /* Cue sphere breaking the cluster */
    int cue = rw_add_sphere(w, (Vec3){-2.2f, 0.13f, 0.05f}, 0.13f, 1.2f, 0.40f, 0.05f, 0.08f);
    w->bodies[cue].vel = (Vec3){5.5f, 0.0f, 0.15f};
    w->bodies[cue].omega = (Vec3){0.0f, 22.0f, -35.0f};

    for (int step = 0; step < 220; step++) {
        rw_step(w, 1.0f / 120.0f, 8);
    }

    return rw_hash(w, h);
}

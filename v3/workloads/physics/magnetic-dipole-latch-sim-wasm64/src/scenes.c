#include "dipole.h"
#include "glorp_shim.h"
#include <math.h>

/*
 * Scene 1: Polarized 4-dipole magnetic connector latch.
 * Fixed receptacle at origin with 4 quadrupole magnets (+Z/-Z alternating)
 * and a misaligned approaching plug housing. Verifies self-alignment and
 * stable latched equilibrium.
 */
uint64_t run_scene_connector_latch(uint64_t h) {
    MagWorld *w = (MagWorld *)glorp_malloc(sizeof(MagWorld));
    mag_world_init(w, 0.00004f);
    w->contact_k = 180000.0f;
    w->contact_c = 1800.0f;

    int rec = mag_add_body(w, (Vec3){0.0f, 0.0f, 0.0f}, (Quat){0, 0, 0, 1}, 0.0f, 0.025f, 1);
    const float off = 0.08f;
    const float m_str = 1.5f;
    /* Alternating poles around Z face (+Z, -Z, +Z, -Z) so only correct 0-deg orientation latches */
    mag_add_dipole(w, rec, (Vec3){ off,  off, 0.02f}, (Vec3){0, 0,  m_str}, 0.022f);
    mag_add_dipole(w, rec, (Vec3){-off,  off, 0.02f}, (Vec3){0, 0, -m_str}, 0.022f);
    mag_add_dipole(w, rec, (Vec3){-off, -off, 0.02f}, (Vec3){0, 0,  m_str}, 0.022f);
    mag_add_dipole(w, rec, (Vec3){ off, -off, 0.02f}, (Vec3){0, 0, -m_str}, 0.022f);

    Quat init_q = quat_from_axis_angle((Vec3){0.3f, 0.8f, 0.5f}, 0.25f);
    int plug = mag_add_body(w, (Vec3){0.015f, -0.010f, 0.120f}, init_q, 0.40f, 0.025f, 0);
    w->bodies[plug].inv_inertia = 1.0f / (0.4f * 0.40f * 0.12f * 0.12f);
    w->bodies[plug].lin_damp = 5.0f;
    w->bodies[plug].ang_damp = 8.0f;
    mag_add_dipole(w, plug, (Vec3){ off,  off, -0.02f}, (Vec3){0, 0,  m_str}, 0.022f);
    mag_add_dipole(w, plug, (Vec3){-off,  off, -0.02f}, (Vec3){0, 0, -m_str}, 0.022f);
    mag_add_dipole(w, plug, (Vec3){-off, -off, -0.02f}, (Vec3){0, 0,  m_str}, 0.022f);
    mag_add_dipole(w, plug, (Vec3){ off, -off, -0.02f}, (Vec3){0, 0, -m_str}, 0.022f);

    for (int step = 0; step < 600; step++) {
        mag_step_6dof(w, 0.001f, -10.0f);
    }

    /* Self-check: plug should have snapped onto receptacle face and aligned Z axes */
    Vec3 z_plug = quat_rotate(w->bodies[plug].quat, (Vec3){0, 0, 1});
    if (w->bodies[plug].pos.z > 0.105f) return 0xDEAD1001ULL;
    if (w->bodies[plug].pos.z < 0.03f) return 0xDEAD1002ULL;
    if (z_plug.z < 0.90f) return 0xDEAD1003ULL;

    mag_sync_dipoles(w);
    return mag_hash_world(w, h);
}

/*
 * Scene 2: 16-element linear Halbach array + floating 4-dipole carriage.
 * Halbach rotation sequence rotates moments by 90 deg per element along X,
 * augmenting magnetic flux on the +Y side while canceling it on the -Y side.
 */
uint64_t run_scene_halbach_array(uint64_t h) {
    MagWorld *w = (MagWorld *)glorp_malloc(sizeof(MagWorld));
    mag_world_init(w, 0.0005f);

    int stator = mag_add_body(w, (Vec3){0.0f, 0.0f, 0.0f}, (Quat){0, 0, 0, 1}, 0.0f, 0.04f, 1);
    const float pitch = 0.07f;
    const float pi_half = 1.57079632679f;
    for (int k = 0; k < 16; k++) {
        float x = (k - 7.5f) * pitch;
        float theta = k * pi_half;
        Vec3 m = {1.4f * cosf(theta), 1.4f * sinf(theta), 0.0f};
        mag_add_dipole(w, stator, (Vec3){x, 0.0f, 0.0f}, m, 0.024f);
    }

    /* Carriage gliding above the high-flux side (+Y) */
    int car_top = mag_add_body(w, (Vec3){-0.18f, 0.13f, 0.01f}, quat_from_axis_angle((Vec3){0, 0, 1}, 0.15f), 0.25f, 0.04f, 0);
    w->bodies[car_top].vel = (Vec3){0.35f, 0.0f, 0.0f};
    w->bodies[car_top].lin_damp = 1.2f;
    w->bodies[car_top].ang_damp = 2.0f;
    for (int k = 0; k < 4; k++) {
        float x = (k - 1.5f) * pitch;
        float theta = k * pi_half;
        Vec3 m = {1.1f * cosf(theta), 1.1f * sinf(theta), 0.0f};
        mag_add_dipole(w, car_top, (Vec3){x, 0.0f, 0.0f}, m, 0.020f);
    }

    /* Probe dipole on canceled -Y side */
    int probe_bot = mag_add_body(w, (Vec3){0.0f, -0.15f, 0.0f}, (Quat){0, 0, 0, 1}, 0.15f, 0.025f, 0);
    mag_add_dipole(w, probe_bot, (Vec3){0, 0, 0}, (Vec3){0, 1.0f, 0}, 0.020f);

    /* Measure field magnitude asymmetry before dynamic run */
    mag_sync_dipoles(w);
    mag_compute_dipole_pairs_simd(&w->soa, w->mu0_over_4pi, w->contact_k, w->contact_c);
    float b_top = sqrtf(w->soa.bx[16]*w->soa.bx[16] + w->soa.by[16]*w->soa.by[16] + w->soa.bz[16]*w->soa.bz[16]);
    float b_bot = sqrtf(w->soa.bx[20]*w->soa.bx[20] + w->soa.by[20]*w->soa.by[20] + w->soa.bz[20]*w->soa.bz[20]);
    if (b_top <= b_bot * 2.5f) {
        return 0xDEAD2001ULL;
    }

    for (int step = 0; step < 240; step++) {
        mag_step_6dof(w, 0.002f, -1.0f);
    }

    mag_sync_dipoles(w);
    return mag_hash_world(w, h);
}

/*
 * Scene 3: 32-dipole free 6-DOF spherical magnets self-assembling into chains/rings.
 */
uint64_t run_scene_dipole_cluster(uint64_t h) {
    MagWorld *w = (MagWorld *)glorp_malloc(sizeof(MagWorld));
    mag_world_init(w, 0.0004f);

    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    for (int i = 0; i < 32; i++) {
        int ix = i & 3;
        int iy = (i >> 2) & 3;
        int iz = (i >> 4) & 1;
        float jx = ((int32_t)(glorp_splitmix64(&rng) & 0xFF) - 128) * 0.00018f;
        float jy = ((int32_t)(glorp_splitmix64(&rng) & 0xFF) - 128) * 0.00018f;
        float jz = ((int32_t)(glorp_splitmix64(&rng) & 0xFF) - 128) * 0.00018f;
        Vec3 pos = {
            (ix - 1.5f) * 0.095f + jx,
            0.12f + iy * 0.095f + jy,
            (iz - 0.5f) * 0.095f + jz
        };
        float ang = (float)(glorp_splitmix64(&rng) & 0x3FF) * (6.28318f / 1024.0f);
        Vec3 axis = {
            (float)((int32_t)(glorp_splitmix64(&rng) & 0xFF) - 128),
            (float)((int32_t)(glorp_splitmix64(&rng) & 0xFF) - 128),
            (float)((int32_t)(glorp_splitmix64(&rng) & 0xFF) - 128)
        };
        Quat q = quat_from_axis_angle(axis, ang);
        int bid = mag_add_body(w, pos, q, 0.08f, 0.032f, 0);
        w->bodies[bid].lin_damp = 2.8f;
        w->bodies[bid].ang_damp = 3.5f;
        mag_add_dipole(w, bid, (Vec3){0, 0, 0}, (Vec3){0, 0, 1.15f}, 0.032f);
    }

    for (int step = 0; step < 180; step++) {
        /* Gentle centering confinement so cluster stays coherent */
        for (int b = 0; b < w->num_bodies; b++) {
            w->bodies[b].vel.y -= 1.2f * 0.002f;
        }
        mag_step_6dof(w, 0.002f, 0.0f);
    }

    mag_sync_dipoles(w);
    return mag_hash_world(w, h);
}

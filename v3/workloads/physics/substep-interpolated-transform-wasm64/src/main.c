#include "glorp_shim.h"
#include "transform.h"
#include <math.h>

static inline uint64_t q64(double v, double scale) {
    double x = v * scale;
    double r = (x >= 0.0) ? floor(x + 0.5) : ceil(x - 0.5);
    return (uint64_t)(int64_t)r;
}

static void seed_world(SubstepWorld *w, uint32_t count) {
    world_init(w, count, 1.0 / 120.0, 0.05);
    uint64_t rng = 0x243f6a8885a308d3ULL;
    for (uint32_t i = 0; i < count; i++) {
        double u0 = (double)(glorp_splitmix64(&rng) & 0xFFFF) / 65536.0;
        double u1 = (double)(glorp_splitmix64(&rng) & 0xFFFF) / 65536.0;
        double u2 = (double)(glorp_splitmix64(&rng) & 0xFFFF) / 65536.0;
        Pose p;
        p.pos = (Vec3){(u0 - 0.5) * 6.0, 1.0 + u1 * 4.0, (u2 - 0.5) * 6.0};
        p.orient = quat_normalize((Quat){u0 - 0.5, u1 - 0.5, u2 - 0.5, 1.0});
        w->prev_poses[i] = p;
        w->curr_poses[i] = p;
        w->dyn[i].vel = (Vec3){(u1 - 0.5) * 3.0, (u2 - 0.5) * 2.0, (u0 - 0.5) * 3.0};
        w->dyn[i].ang_vel = (Vec3){(u0 - 0.5) * 6.0, (u2 - 0.5) * 5.0, (u1 - 0.5) * 7.0};
        w->dyn[i].inv_mass = 1.0 / (0.5 + u0 * 2.0);
        w->dyn[i].spring_k = 1.5 + u1 * 2.0;
        w->dyn[i].damping = 0.08;
    }
}

static int verify_kats(uint64_t *h) {
    // KAT 1: Shortest-arc quaternion slerp with antipodal double-cover
    Quat id = {0.0, 0.0, 0.0, 1.0};
    double s45 = sin(M_PI / 4.0);
    double c45 = cos(M_PI / 4.0);
    Quat rot90z = {0.0, 0.0, s45, c45};
    Quat rot90z_neg = {0.0, 0.0, -s45, -c45}; // same orientation, opposite hemisphere

    Quat mid_a = quat_slerp_shortest(id, rot90z, 0.5);
    Quat mid_b = quat_slerp_shortest(id, rot90z_neg, 0.5);
    double exp_z = sin(M_PI / 8.0);
    double exp_w = cos(M_PI / 8.0);
    if (fabs(mid_a.z - exp_z) > 1e-12 || fabs(mid_a.w - exp_w) > 1e-12) return 0;
    if (fabs(mid_b.z - exp_z) > 1e-12 || fabs(mid_b.w - exp_w) > 1e-12) return 0;

    // KAT 2: Fixed-dt determinism regardless of frame jitter (total time = 0.25s = 30 ticks)
    SubstepWorld w_unif, w_jitt;
    seed_world(&w_unif, 4);
    seed_world(&w_jitt, 4);

    double alpha_u = 0.0, alpha_j = 0.0;
    for (int f = 0; f < 15; f++) {
        world_step_frame(&w_unif, 1.0 / 60.0, &alpha_u);
    }
    const double jitter_dts[12] = {
        0.011, 0.029, 0.007, 0.031, 0.019, 0.028,
        0.014, 0.021, 0.035, 0.009, 0.022, 0.024
    }; // sum = 0.250s = 30 * (1/120)s
    for (int f = 0; f < 12; f++) {
        world_step_frame(&w_jitt, jitter_dts[f], &alpha_j);
    }
    for (uint32_t i = 0; i < 4; i++) {
        if (fabs(w_unif.curr_poses[i].pos.x - w_jitt.curr_poses[i].pos.x) > 1e-12) return 0;
        if (fabs(w_unif.curr_poses[i].orient.w - w_jitt.curr_poses[i].orient.w) > 1e-12) return 0;
    }

    *h = glorp_fnv1a64_u64(*h, q64(mid_a.z, 1e9));
    *h = glorp_fnv1a64_u64(*h, q64(w_jitt.curr_poses[0].pos.x, 65536.0));
    return 1;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();

    if (!verify_kats(&h)) {
        return 0xDEAD0001ULL;
    }

    const uint32_t BODY_COUNT = 64;
    SubstepWorld world;
    seed_world(&world, BODY_COUNT);
    Mat4 *render_mats = (Mat4 *)glorp_malloc(sizeof(Mat4) * BODY_COUNT);

    uint64_t rng = 0xdeadbeefcafebabeULL;
    for (uint32_t frame = 0; frame < 96; frame++) {
        // Variable frame delta between 5ms and 38ms
        double u = (double)(glorp_splitmix64(&rng) & 0xFFFF) / 65536.0;
        double frame_dt = 0.005 + u * 0.033;
        double alpha = 0.0;
        uint32_t ticks = world_step_frame(&world, frame_dt, &alpha);
        world_interpolate_matrices(&world, alpha, render_mats);

        h = glorp_fnv1a64_u64(h, (uint64_t)ticks);
        h = glorp_fnv1a64_u64(h, q64(alpha, 65536.0));
        if ((frame & 7u) == 7u) {
            for (uint32_t i = 0; i < BODY_COUNT; i++) {
                // Verify rotation submatrix column 0 unit norm and fold matrix elements
                const Mat4 *M = &render_mats[i];
                double norm0 = M->m[0] * M->m[0] + M->m[1] * M->m[1] + M->m[2] * M->m[2];
                if (fabs(norm0 - 1.0) > 1e-6) return 0xDEAD0002ULL;
                h = glorp_fnv1a64_u64(h, q64(M->m[0], 65536.0));
                h = glorp_fnv1a64_u64(h, q64(M->m[5], 65536.0));
                h = glorp_fnv1a64_u64(h, q64(M->m[12], 65536.0));
                h = glorp_fnv1a64_u64(h, q64(M->m[13], 65536.0));
                h = glorp_fnv1a64_u64(h, q64(M->m[14], 65536.0));
            }
        }
    }

    return h;
}

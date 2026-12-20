#include "glorp_shim.h"
#include "simplex_curl.h"
#include "particle_pool.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static int verify_simplex_and_divergence_free(void) {
    /* 1. Verify analytic gradient of 3D simplex noise matches central differences */
    const double eps = 1e-5;
    Vec3d ag;
    (void)simplex3d_grad(1.37, -0.82, 2.15, &ag);

    Vec3d dummy;
    double fx1 = simplex3d_grad(1.37 + eps, -0.82, 2.15, &dummy);
    double fx0 = simplex3d_grad(1.37 - eps, -0.82, 2.15, &dummy);
    double fy1 = simplex3d_grad(1.37, -0.82 + eps, 2.15, &dummy);
    double fy0 = simplex3d_grad(1.37, -0.82 - eps, 2.15, &dummy);
    double fz1 = simplex3d_grad(1.37, -0.82, 2.15 + eps, &dummy);
    double fz0 = simplex3d_grad(1.37, -0.82, 2.15 - eps, &dummy);

    double num_gx = (fx1 - fx0) / (2.0 * eps);
    double num_gy = (fy1 - fy0) / (2.0 * eps);
    double num_gz = (fz1 - fz0) / (2.0 * eps);
    if (fabs(ag.x - num_gx) > 1e-4 || fabs(ag.y - num_gy) > 1e-4 || fabs(ag.z - num_gz) > 1e-4) {
        return 0;
    }

    /* 2. Verify curl-noise velocity field is divergence-free (including obstacle ramp zone) */
    static const double pts[4][3] = {
        { 1.45,  2.80, -0.95},
        {-1.10,  1.60,  0.85},
        { 0.72,  2.35,  0.72}, /* inside obstacle modulation band */
        {-0.25,  4.10,  1.50}
    };
    const double h = 1e-4;
    for (int i = 0; i < 4; i++) {
        double x = pts[i][0], y = pts[i][1], z = pts[i][2];
        Vec3d uxp = curl_noise_velocity(x + h, y, z, 0.75);
        Vec3d uxm = curl_noise_velocity(x - h, y, z, 0.75);
        Vec3d uyp = curl_noise_velocity(x, y + h, z, 0.75);
        Vec3d uym = curl_noise_velocity(x, y - h, z, 0.75);
        Vec3d uzp = curl_noise_velocity(x, y, z + h, 0.75);
        Vec3d uzm = curl_noise_velocity(x, y, z - h, 0.75);

        double div = (uxp.x - uxm.x + uyp.y - uym.y + uzp.z - uzm.z) / (2.0 * h);
        if (fabs(div) > 1e-4) {
            return 0;
        }
    }
    return 1;
}

static inline int64_t quantize_d(double x, double scale) {
    if (x > 1000.0) x = 1000.0;
    else if (x < -1000.0) x = -1000.0;
    return (int64_t)(x * scale);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_simplex_and_divergence_free()) {
        return 0xDEAD000800000001ULL;
    }

    ParticlePool *pool = pool_create(NUM_PARTICLES, 0xCAFEBABE12345678ULL);
    if (!pool || !pool->items) {
        return 0xDEAD000800000002ULL;
    }

    const double dt = 0.025;
    const uint32_t num_steps = 48u;
    for (uint32_t step = 0; step < num_steps; step++) {
        pool_advect_rk2(pool, (double)step * dt, dt);
    }

    int64_t *qbuf = (int64_t *)glorp_malloc((size_t)pool->count * 7u * sizeof(int64_t));
    if (!qbuf) {
        return 0xDEAD000800000003ULL;
    }

    for (uint32_t i = 0; i < pool->count; i++) {
        const Particle *p = &pool->items[i];
        size_t o = (size_t)i * 7u;
        qbuf[o + 0] = quantize_d(p->px, 100000.0);
        qbuf[o + 1] = quantize_d(p->py, 100000.0);
        qbuf[o + 2] = quantize_d(p->pz, 100000.0);
        qbuf[o + 3] = quantize_d(p->vx, 100000.0);
        qbuf[o + 4] = quantize_d(p->vy, 100000.0);
        qbuf[o + 5] = quantize_d(p->vz, 100000.0);
        qbuf[o + 6] = (int64_t)p->respawns;
    }

    return (uint64_t)XXH64(qbuf, (size_t)pool->count * 7u * sizeof(int64_t), 0x9E3779B97F4A7C15ULL);
}

#include "sim.h"
#include <math.h>
#include <string.h>

static inline float rng_f32(uint64_t *st) {
    uint64_t z = glorp_splitmix64(st);
    return (float)((z >> 40) & 0xFFFFFFu) * (1.0f / 16777216.0f);
}

static void *alloc_aligned16(size_t bytes) {
    void *p = glorp_malloc(bytes + 16u);
    uintptr_t addr = ((uintptr_t)p + 15u) & ~(uintptr_t)15u;
    return (void *)addr;
}

void sim_alloc_system(ParticleSystem *ps, Octree *tree) {
    ps->n = N_PARTICLES;
    size_t fbytes = (size_t)N_PARTICLES * sizeof(float);
    size_t ubytes = (size_t)N_PARTICLES * sizeof(uint32_t);

    ps->px        = (float *)alloc_aligned16(fbytes);
    ps->py        = (float *)alloc_aligned16(fbytes);
    ps->pz        = (float *)alloc_aligned16(fbytes);
    ps->vx        = (float *)alloc_aligned16(fbytes);
    ps->vy        = (float *)alloc_aligned16(fbytes);
    ps->vz        = (float *)alloc_aligned16(fbytes);
    ps->ax        = (float *)alloc_aligned16(fbytes);
    ps->ay        = (float *)alloc_aligned16(fbytes);
    ps->az        = (float *)alloc_aligned16(fbytes);
    ps->mass      = (float *)alloc_aligned16(fbytes);
    ps->pot       = (float *)alloc_aligned16(fbytes);
    ps->morton    = (uint32_t *)alloc_aligned16(ubytes);
    ps->order     = (uint32_t *)alloc_aligned16(ubytes);
    ps->order_tmp = (uint32_t *)alloc_aligned16(ubytes);
    ps->scratch   = (float *)alloc_aligned16(fbytes);

    tree->nodes = (OctreeNode *)alloc_aligned16((size_t)MAX_NODES * sizeof(OctreeNode));
    tree->node_count = 0;
    tree->max_depth = 0;
}

/* Populate one Plummer-core + rotating exponential disk galaxy of `count` stars. */
static void populate_galaxy(
    ParticleSystem *ps,
    int32_t offset,
    int32_t count,
    float cx, float cy, float cz,
    float bvx, float bvy, float bvz,
    float total_mass,
    float scale_a,
    float tilt_rad,
    float spin_sign,
    uint64_t *rng
) {
    float ct = (float)cos((double)tilt_rad);
    float st = (float)sin((double)tilt_rad);
    float m_star = total_mass / (float)count;

    for (int32_t k = 0; k < count; k++) {
        int32_t idx = offset + k;
        /* Plummer radial cumulative distribution: r = a / sqrt(u^(-2/3) - 1) */
        float u = 0.02f + 0.94f * rng_f32(rng);
        float u_inv_23 = (float)pow((double)u, -0.6666666667);
        float r = scale_a / sim_sqrtf(u_inv_23 - 1.0f);
        if (r > scale_a * 4.5f) r = scale_a * 4.5f;

        float phi = 6.28318530718f * rng_f32(rng);
        float cphi = (float)cos((double)phi);
        float sphi = (float)sin((double)phi);

        float lx, ly, lz;
        float v_tan;

        if ((k & 3) == 0) {
            /* 25% spherical Plummer bulge */
            float cos_th = 2.0f * rng_f32(rng) - 1.0f;
            float sin_th = sim_sqrtf(1.0f - cos_th * cos_th);
            lx = r * sin_th * cphi;
            ly = r * sin_th * sphi;
            lz = r * cos_th;
            /* Enclosed Plummer mass M(<r) = M * r^3 / (r^2 + a^2)^(3/2) */
            float r2a2 = r * r + scale_a * scale_a;
            float m_enc = total_mass * (r * r * r) / (r2a2 * sim_sqrtf(r2a2));
            v_tan = 0.68f * sim_sqrtf(GRAV_G * m_enc / (r + 0.12f));
        } else {
            /* 75% flattened rotating galactic disk */
            float z_thick = 0.14f * scale_a * (rng_f32(rng) + rng_f32(rng) - 1.0f);
            lx = r * cphi;
            ly = r * sphi;
            lz = z_thick;
            float r2a2 = r * r + scale_a * scale_a;
            float m_enc = total_mass * (r * r * r) / (r2a2 * sim_sqrtf(r2a2));
            v_tan = 0.92f * sim_sqrtf(GRAV_G * m_enc / (r + 0.15f));
        }

        /* Tangential velocity in disk plane + small velocity dispersion */
        float lvx = -spin_sign * v_tan * sphi + 0.04f * (rng_f32(rng) - 0.5f);
        float lvy =  spin_sign * v_tan * cphi + 0.04f * (rng_f32(rng) - 0.5f);
        float lvz =  0.03f * (rng_f32(rng) - 0.5f);

        /* Tilt galaxy plane around X axis */
        float rx = lx;
        float ry = ly * ct - lz * st;
        float rz = ly * st + lz * ct;

        float rvx = lvx;
        float rvy = lvy * ct - lvz * st;
        float rvz = lvy * st + lvz * ct;

        ps->px[idx] = cx + rx;
        ps->py[idx] = cy + ry;
        ps->pz[idx] = cz + rz;
        ps->vx[idx] = bvx + rvx;
        ps->vy[idx] = bvy + rvy;
        ps->vz[idx] = bvz + rvz;
        ps->ax[idx] = 0.0f;
        ps->ay[idx] = 0.0f;
        ps->az[idx] = 0.0f;
        ps->mass[idx] = m_star * (0.85f + 0.30f * rng_f32(rng));
        ps->pot[idx] = 0.0f;
    }
}

void sim_init_colliding_galaxies(ParticleSystem *ps) {
    uint64_t rng = 0x4241524E45534855ULL;
    int32_t half = ps->n / 2;

    populate_galaxy(ps, 0, half,
                    -3.4f, -1.15f,  0.35f,
                     0.34f,  0.19f, -0.05f,
                    12.0f, 1.35f, 0.32f, 1.0f, &rng);

    populate_galaxy(ps, half, ps->n - half,
                     3.4f,  1.15f, -0.35f,
                    -0.34f, -0.19f,  0.05f,
                    10.5f, 1.25f, -0.48f, -1.0f, &rng);

    /* Center system COM at origin and zero total linear momentum */
    double tot_m = 0.0;
    double cx = 0.0, cy = 0.0, cz = 0.0;
    double vx = 0.0, vy = 0.0, vz = 0.0;
    for (int32_t i = 0; i < ps->n; i++) {
        double m = (double)ps->mass[i];
        tot_m += m;
        cx += m * (double)ps->px[i];
        cy += m * (double)ps->py[i];
        cz += m * (double)ps->pz[i];
        vx += m * (double)ps->vx[i];
        vy += m * (double)ps->vy[i];
        vz += m * (double)ps->vz[i];
    }
    float fcx = (float)(cx / tot_m);
    float fcy = (float)(cy / tot_m);
    float fcz = (float)(cz / tot_m);
    float fvx = (float)(vx / tot_m);
    float fvy = (float)(vy / tot_m);
    float fvz = (float)(vz / tot_m);

    for (int32_t i = 0; i < ps->n; i++) {
        ps->px[i] -= fcx;
        ps->py[i] -= fcy;
        ps->pz[i] -= fcz;
        ps->vx[i] -= fvx;
        ps->vy[i] -= fvy;
        ps->vz[i] -= fvz;
    }
}

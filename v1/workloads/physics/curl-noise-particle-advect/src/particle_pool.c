#include "particle_pool.h"
#include "simplex_curl.h"
#include "glorp_shim.h"
#include <math.h>

static inline double rand_unit(uint64_t *rng) {
    uint64_t z = glorp_splitmix64(rng) >> 11;
    return (double)z * (1.0 / 9007199254740992.0);
}

static void spawn_particle(Particle *p, uint32_t idx, uint64_t *rng) {
    double r = 0.65 * sqrt(rand_unit(rng));
    double theta = 6.283185307179586 * rand_unit(rng);
    p->px = r * cos(theta);
    p->py = 0.15 + 0.35 * rand_unit(rng);
    p->pz = r * sin(theta);

    p->vx = 0.15 * (rand_unit(rng) - 0.5);
    p->vy = 0.45 + 0.40 * rand_unit(rng);
    p->vz = 0.15 * (rand_unit(rng) - 0.5);

    p->kind = idx % 3u;
    if (p->kind == 0u) {
        /* Dust: tightly entrained, long lifetime, near-neutral buoyancy */
        p->drag_rate = 14.0;
        p->buoyancy_y = 0.18;
        p->lifetime = 1.6 + 0.6 * rand_unit(rng);
    } else if (p->kind == 1u) {
        /* Spark: fast inertial lag, upward thermal draft, shorter lifetime */
        p->drag_rate = 6.5;
        p->buoyancy_y = 0.95;
        p->lifetime = 0.8 + 0.5 * rand_unit(rng);
    } else {
        /* Ember: heavy inertial particle with convective lift */
        p->drag_rate = 4.2;
        p->buoyancy_y = 0.52;
        p->lifetime = 1.2 + 0.7 * rand_unit(rng);
    }
    p->age = 0.0;
}

ParticlePool *pool_create(uint32_t count, uint64_t seed) {
    ParticlePool *pool = (ParticlePool *)glorp_calloc(1u, sizeof(ParticlePool));
    pool->items = (Particle *)glorp_calloc(count, sizeof(Particle));
    pool->count = count;
    pool->rng = seed;

    for (uint32_t i = 0; i < count; i++) {
        spawn_particle(&pool->items[i], i, &pool->rng);
        /* Stagger initial ages so respawns happen smoothly across steps */
        pool->items[i].age = pool->items[i].lifetime * ((double)(i & 15u) / 16.0);
        pool->items[i].respawns = 0u;
    }
    return pool;
}

void pool_advect_rk2(ParticlePool *pool, double t, double dt) {
    const double half_dt = 0.5 * dt;

    for (uint32_t i = 0; i < pool->count; i++) {
        Particle *p = &pool->items[i];

        /* Stage 1: sample divergence-free curl velocity at current state */
        Vec3d u1 = curl_noise_velocity(p->px, p->py, p->pz, t);
        double ax1 = p->drag_rate * (u1.x - p->vx);
        double ay1 = p->drag_rate * (u1.y - p->vy) + p->buoyancy_y;
        double az1 = p->drag_rate * (u1.z - p->vz);

        double mx = p->px + half_dt * p->vx;
        double my = p->py + half_dt * p->vy;
        double mz = p->pz + half_dt * p->vz;
        double mvx = p->vx + half_dt * ax1;
        double mvy = p->vy + half_dt * ay1;
        double mvz = p->vz + half_dt * az1;

        /* Stage 2: midpoint curl velocity and inertial relaxation */
        Vec3d u2 = curl_noise_velocity(mx, my, mz, t + half_dt);
        double ax2 = p->drag_rate * (u2.x - mvx);
        double ay2 = p->drag_rate * (u2.y - mvy) + p->buoyancy_y;
        double az2 = p->drag_rate * (u2.z - mvz);

        p->vx += dt * ax2;
        p->vy += dt * ay2;
        p->vz += dt * az2;
        p->px += dt * mvx;
        p->py += dt * mvy;
        p->pz += dt * mvz;

        p->age += dt;
        if (p->age >= p->lifetime) {
            p->respawns++;
            spawn_particle(p, i, &pool->rng);
        }
    }
}

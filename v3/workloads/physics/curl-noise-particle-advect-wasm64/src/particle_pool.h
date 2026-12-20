#ifndef PARTICLE_POOL_H
#define PARTICLE_POOL_H

#include <stdint.h>

#define NUM_PARTICLES 1024u

typedef struct {
    double px, py, pz;
    double vx, vy, vz;
    double age;
    double lifetime;
    double drag_rate;
    double buoyancy_y;
    uint32_t kind; /* 0 = dust, 1 = spark, 2 = ember */
    uint32_t respawns;
} Particle;

typedef struct {
    Particle *items;
    uint32_t count;
    uint64_t rng;
} ParticlePool;

ParticlePool *pool_create(uint32_t count, uint64_t seed);
void pool_advect_rk2(ParticlePool *pool, double t, double dt);

#endif /* PARTICLE_POOL_H */

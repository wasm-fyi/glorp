#ifndef NBODY_H
#define NBODY_H

#include <stdint.h>
#include <stddef.h>

#define NBODY_COUNT 128
#define NBODY_STEPS 400
#define NBODY_DT 0.005
#define NBODY_EPS2 1e-6

typedef struct {
    double *px;
    double *py;
    double *pz;
    double *vx;
    double *vy;
    double *vz;
    double *ax;
    double *ay;
    double *az;
    double *mass;
} NBodySoA;

typedef struct {
    double kinetic;
    double potential;
    double total_energy;
    double lx;
    double ly;
    double lz;
} NBodyInvariants;

void nbody_alloc(NBodySoA *s);
void nbody_init_solar_system(NBodySoA *s);
void nbody_compute_accel_simd(NBodySoA *s);
void nbody_step_verlet_simd(NBodySoA *s, double dt);
NBodyInvariants nbody_invariants(const NBodySoA *s);

#endif

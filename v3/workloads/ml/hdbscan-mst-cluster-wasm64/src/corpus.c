#include <math.h>
#include "glorp_shim.h"
#include "hdbscan.h"

#define TWO_PI 6.28318530717958647692

static double rand_uniform(uint64_t *rng) {
    uint64_t u = glorp_splitmix64(rng) >> 11;
    return ((double)u + 0.5) * (1.0 / 9007199254740992.0);
}

static double rand_normal(uint64_t *rng) {
    double u1 = rand_uniform(rng);
    if (u1 < 1e-12) u1 = 1e-12;
    double u2 = rand_uniform(rng);
    return sqrt(-2.0 * log(u1)) * cos(TWO_PI * u2);
}

/* 3D variable-density dataset: tight dense core + medium blob + diffuse cluster + uniform noise */
int32_t gen_multidensity_3d(double *pts, uint64_t seed) {
    uint64_t rng = seed;
    int32_t idx = 0;

    /* Cluster 0: tight dense core at (0, 0, 0), sigma=0.14 (100 pts) */
    for (int32_t i = 0; i < 100; i++) {
        pts[idx * 3 + 0] = 0.14 * rand_normal(&rng);
        pts[idx * 3 + 1] = 0.14 * rand_normal(&rng);
        pts[idx * 3 + 2] = 0.14 * rand_normal(&rng);
        idx++;
    }

    /* Cluster 1: medium density cluster at (4.0, 0.5, 0.0), sigma=0.45 (100 pts) */
    for (int32_t i = 0; i < 100; i++) {
        pts[idx * 3 + 0] = 4.0 + 0.45 * rand_normal(&rng);
        pts[idx * 3 + 1] = 0.5 + 0.45 * rand_normal(&rng);
        pts[idx * 3 + 2] = 0.0 + 0.45 * rand_normal(&rng);
        idx++;
    }

    /* Cluster 2: diffuse cluster at (-4.5, 4.0, 3.0), sigma=0.75 (85 pts) */
    for (int32_t i = 0; i < 85; i++) {
        pts[idx * 3 + 0] = -4.5 + 0.75 * rand_normal(&rng);
        pts[idx * 3 + 1] = 4.0 + 0.75 * rand_normal(&rng);
        pts[idx * 3 + 2] = 3.0 + 0.75 * rand_normal(&rng);
        idx++;
    }

    /* 35 far uniform noise points */
    for (int32_t i = 0; i < 35; i++) {
        pts[idx * 3 + 0] = -12.0 + 24.0 * rand_uniform(&rng);
        pts[idx * 3 + 1] = 10.0 + 6.0 * rand_uniform(&rng);
        pts[idx * 3 + 2] = -10.0 + 20.0 * rand_uniform(&rng);
        if ((i & 1) != 0) pts[idx * 3 + 1] = -pts[idx * 3 + 1];
        idx++;
    }

    return idx;
}

/* 2D variable-density curved arc + tight island + diffuse blob + outliers */
int32_t gen_variable_2d(double *pts, uint64_t seed) {
    uint64_t rng = seed;
    int32_t idx = 0;

    /* Tight dense island at (-3, -2), sigma=0.15 (85 pts) */
    for (int32_t i = 0; i < 85; i++) {
        pts[idx * 2 + 0] = -3.0 + 0.15 * rand_normal(&rng);
        pts[idx * 2 + 1] = -2.0 + 0.15 * rand_normal(&rng);
        idx++;
    }

    /* Curved dense arc (85 pts) */
    for (int32_t i = 0; i < 85; i++) {
        double t = 3.14159265358979323846 * ((double)i / 84.0);
        pts[idx * 2 + 0] = 2.0 + 2.2 * cos(t) + 0.12 * rand_normal(&rng);
        pts[idx * 2 + 1] = 1.0 + 2.2 * sin(t) + 0.12 * rand_normal(&rng);
        idx++;
    }

    /* Diffuse blob at (5.0, -3.5), sigma=0.50 (80 pts) */
    for (int32_t i = 0; i < 80; i++) {
        pts[idx * 2 + 0] = 5.0 + 0.50 * rand_normal(&rng);
        pts[idx * 2 + 1] = -3.5 + 0.50 * rand_normal(&rng);
        idx++;
    }

    /* 30 far outliers */
    for (int32_t i = 0; i < 30; i++) {
        pts[idx * 2 + 0] = -10.0 + 22.0 * rand_uniform(&rng);
        pts[idx * 2 + 1] = 8.0 + 5.0 * rand_uniform(&rng);
        if ((i & 1) != 0) pts[idx * 2 + 1] = -pts[idx * 2 + 1];
        idx++;
    }

    return idx;
}

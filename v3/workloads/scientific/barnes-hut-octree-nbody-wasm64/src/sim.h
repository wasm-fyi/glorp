#ifndef SIM_H
#define SIM_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

#define N_PARTICLES 2048
#define LEAF_CAP    8
#define MAX_NODES   4096
#define MAX_DEPTH   14

#define GRAV_G      1.0f
#define SOFT_EPS    0.22f
#define SOFT_EPS2   (SOFT_EPS * SOFT_EPS)
#define BH_THETA    0.65f
#define BH_THETA2   (BH_THETA * BH_THETA)
#define SIM_DT      0.06f
#define SIM_STEPS   14

static inline float sim_sqrtf(float x) {
    if (x <= 0.0f) return 0.0f;
    return wasm_f32x4_extract_lane(wasm_f32x4_sqrt(wasm_f32x4_splat(x)), 0);
}

static inline double sim_sqrtd(double x) {
    if (x <= 0.0) return 0.0;
    return wasm_f64x2_extract_lane(wasm_f64x2_sqrt(wasm_f64x2_splat(x)), 0);
}

static inline float sim_fabsf(float x) {
    return x < 0.0f ? -x : x;
}

typedef struct {
    float *px;
    float *py;
    float *pz;
    float *vx;
    float *vy;
    float *vz;
    float *ax;
    float *ay;
    float *az;
    float *mass;
    float *pot;
    uint32_t *morton;
    uint32_t *order;
    uint32_t *order_tmp;
    float *scratch;
    int32_t n;
} ParticleSystem;

typedef struct {
    float cx, cy, cz;
    float size;
    int32_t child[8];
    int32_t start;
    int32_t count;
    int32_t is_leaf;
    float mass;
    float com_x, com_y, com_z;
    /* Symmetric traceless quadrupole tensor Q_ab = sum m_k (3 dr_a dr_b - |dr|^2 delta_ab) */
    float qxx, qyy, qzz;
    float qxy, qxz, qyz;
} OctreeNode;

typedef struct {
    OctreeNode *nodes;
    int32_t node_count;
    int32_t max_depth;
    float root_min[3];
    float root_max[3];
} Octree;

typedef struct {
    double kinetic_energy;
    double potential_energy;
    double total_energy;
    double virial_ratio;
    double mom_x, mom_y, mom_z;
    double ang_x, ang_y, ang_z;
    uint64_t quad_evals;
    uint64_t leaf_evals;
    double rms_rel_force_err;
} SimDiagnostics;

/* galaxy.c */
void sim_alloc_system(ParticleSystem *ps, Octree *tree);
void sim_init_colliding_galaxies(ParticleSystem *ps);

/* morton.c */
void sim_compute_bounds_simd(const ParticleSystem *ps, float out_min[3], float out_max[3]);
void sim_morton_sort_particles(ParticleSystem *ps, const float bmin[3], const float bmax[3]);

/* octree.c */
void sim_build_octree(ParticleSystem *ps, Octree *tree);

/* gravity.c */
void sim_compute_gravity_bh(ParticleSystem *ps, const Octree *tree,
                            uint64_t *out_quad_evals, uint64_t *out_leaf_evals);
double sim_verify_direct_accuracy(const ParticleSystem *ps, int32_t stride);

/* integrator.c */
void sim_compute_diagnostics(const ParticleSystem *ps, SimDiagnostics *diag);
void sim_run_leapfrog(ParticleSystem *ps, Octree *tree, int32_t steps, float dt,
                      SimDiagnostics *init_diag, SimDiagnostics *final_diag);

#endif /* SIM_H */

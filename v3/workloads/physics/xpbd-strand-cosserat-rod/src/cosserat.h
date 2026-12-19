#pragma once

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include "glorp_shim.h"

typedef struct {
    double x, y, z;
} RodVec3;

typedef struct {
    double w, x, y, z;
} RodQuat;

typedef struct {
    int n_nodes;
    int n_elems;
    RodVec3 *pos;
    RodVec3 *prev_pos;
    RodVec3 *vel;
    double *inv_mass;

    RodQuat *q;
    RodQuat *prev_q;
    RodVec3 *omega;
    double *inv_inertia;

    double *rest_len;
    RodVec3 *rest_darboux; /* intrinsic curvature + torsion vector Omega_0 */

    double alpha_stretch;
    double alpha_shear;
    double alpha_bend;
    double alpha_twist;

    RodVec3 sphere_center;
    double sphere_radius;
    double floor_y;
    int has_sphere;
    int has_floor;
    double max_stretch_limit;
    int overstretch_recoveries;
    double total_bend_energy;
    double total_stretch_energy;
} CosseratRod;

void rod_simd_hemisphere_sign(
    const double *darboux_curr,
    const double *darboux_rest,
    double *signs_out,
    int n_joints
);

void rod_simd_predict_positions(
    RodVec3 *pos,
    RodVec3 *prev_pos,
    RodVec3 *vel,
    const double *inv_mass,
    RodVec3 gravity,
    double dt,
    int n_nodes
);

int32_t cosserat_solve_substep_c(CosseratRod *rod, double dt, int32_t iters);

/* Provided by rod_hints.wat */
void rod_throw_overstretch(int32_t code);
int32_t rod_hint_sphere_cull(double dx, double dy, double dz, double r_limit);
int32_t rod_try_substep(CosseratRod *rod, double dt, int32_t iters);

CosseratRod *create_curly_hair_strand(int strand_id, int n_nodes);
CosseratRod *create_surgical_suture(int n_nodes);
CosseratRod *create_flexible_hose(int n_nodes);

#ifndef CHOMP_H
#define CHOMP_H

#include <stdint.h>
#include <stddef.h>

#define CHOMP_N 44          /* interior waypoints */
#define CHOMP_TOTAL (CHOMP_N + 2)
#define CHOMP_DOF 6
#define CHOMP_SPHERES 9

#define SDF_NX 48
#define SDF_NY 48
#define SDF_NZ 40

typedef struct {
    int nx, ny, nz;
    float voxel_size;
    float origin[3];
    float *dist; /* nx * ny * nz signed distances in meters */
} SdfGrid;

typedef struct {
    float pos[3];
    float radius;
} BodySphere;

/* Build workspace occupancy and run 3D Felzenszwalb-Huttenlocher exact EDT */
SdfGrid *sdf3d_build_scene(int scene_id);

/* Query signed distance and 3D spatial gradient via trilinear interpolation */
void sdf3d_query(const SdfGrid *sdf, float x, float y, float z, float *dist_out, float grad_out[3]);

/* CHOMP piecewise-quadratic obstacle cost c(d) and dc/dd */
void sdf3d_obstacle_cost(float dist, float eps, float *cost_out, float *dc_dd_out);

/* 6-DOF arm forward kinematics: computes sphere centers and 3x6 Jacobians */
void arm_fk_and_jacobians(
    const double q[CHOMP_DOF],
    BodySphere spheres[CHOMP_SPHERES],
    double jac[CHOMP_SPHERES][3][CHOMP_DOF]
);

/* Run CHOMP covariant optimizer on a scenario and return digest + final cost */
uint64_t chomp_solve_scenario(int scene_id);

#endif /* CHOMP_H */

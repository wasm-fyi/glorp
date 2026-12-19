#ifndef DARCY_H
#define DARCY_H

#include <stdint.h>
#include <stdbool.h>

typedef struct {
    int nx;
    int nz;
    double dx;
    double dz;
    double h_left;
    double h_right;
    double *perm;   /* cell permeability K[z * nx + x] (0 = impermeable solid) */
    double *head;   /* hydraulic head h[z * nx + x] */
    double *tx;     /* harmonic x-face transmissivity between (x,z) and (x+1,z), size nx*nz */
    double *tz;     /* harmonic z-face transmissivity between (x,z) and (x,z+1), size nx*nz */
    uint8_t *fixed; /* 1 if Dirichlet head cell, 0 otherwise */
} DarcyGrid;

typedef struct {
    int iters;
    double max_residual;
    double q_in;
    double q_out;
    double q_mid;
    double flux_rel_err;
} DarcySolveStats;

typedef struct {
    int particles_exited;
    double mean_travel_time;
    double min_travel_time;
    double max_travel_time;
    double mean_path_len;
    uint64_t trace_hash;
} StreamlineStats;

DarcyGrid *darcy_create(int nx, int nz, double dx, double dz, double h_left, double h_right);
void darcy_setup_scenario(DarcyGrid *g, int scenario_id);
void darcy_build_harmonic_faces(DarcyGrid *g);
DarcySolveStats darcy_solve_rb_sor(DarcyGrid *g, double omega, double tol, int max_iters);
StreamlineStats darcy_trace_streamlines(const DarcyGrid *g, int num_seeds, double porosity);

#endif

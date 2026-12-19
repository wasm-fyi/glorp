#ifndef TOPPRA_H
#define TOPPRA_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>

#define TOPP_DOF       6
#define TOPP_GRID      160
#define TOPP_MAX_HALF  28

typedef struct {
    double a;
    double b;
    double c;
} HalfPlane2D; /* a*u + b*x + c <= 0 */

typedef struct {
    double x_lo;
    double x_hi;
} Interval1D;

typedef struct {
    double q[TOPP_DOF];
    double qd[TOPP_DOF];
    double qdd[TOPP_DOF];
    double a_dyn[TOPP_DOF];
    double b_dyn[TOPP_DOF];
    double c_dyn[TOPP_DOF];
    double x_vel_max;
} GridPoint;

typedef struct {
    double tau_max[TOPP_DOF];
    double qd_max[TOPP_DOF];
    double qdd_max[TOPP_DOF];
    GridPoint pts[TOPP_GRID + 1];
    Interval1D K[TOPP_GRID + 1];
    double x_opt[TOPP_GRID + 1];
    double u_opt[TOPP_GRID];
    double total_time;
    double peak_vel;
    bool feasible;
} ToppraProblem;

void toppra_build_path_and_dynamics(ToppraProblem *p, int path_id);
bool toppra_solve_reachability(ToppraProblem *p);

/* Wasm 3.0 multi-memory + extended-const polytope bank (src/toppra_mem.wat) */
extern void topp_mem_reset(void);
extern void topp_mem_store_grid(int32_t idx, const Interval1D *k_int, double x_val, double u_val);
extern uint64_t topp_mem_profile_digest(int32_t n_pts);

#endif

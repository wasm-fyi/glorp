#ifndef DDP_H
#define DDP_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include "glorp_shim.h"

#define DDP_MAX_NX 6
#define DDP_MAX_NU 2
#define DDP_MAX_T  140

typedef struct {
    int32_t nx;
    int32_t nu;
    int32_t horizon;
    double  dt;
    double  u_min[DDP_MAX_NU];
    double  u_max[DDP_MAX_NU];
    double  x0[DDP_MAX_NX];
    double  x_goal[DDP_MAX_NX];
    double  obs_x[2];
    double  obs_z[2];
    double  obs_r[2];
    int32_t num_obs;
    int32_t sys_id; /* 0 = cartpole swingup, 1 = planar quadrotor slalom */
} DdpProblem;

typedef struct {
    double *X;    /* (T+1) * nx */
    double *U;    /* T * nu */
    double *X_new;/* (T+1) * nx */
    double *U_new;/* T * nu */
    double *K;    /* T * nu * nx */
    double *k;    /* T * nu */
    double  final_cost;
    double  init_cost;
    double  goal_err;
    int32_t iters_used;
    int32_t accepted_steps;
} DdpWorkspace;

/* WAT branch-hinted Armijo line-search & box control clamping helpers */
int32_t ddp_armijo_accept_hint(double cost_new, double cost_old, double d1, double d2, double alpha);
void    ddp_clamp_box_hint(double *u, const double *umin, const double *umax, int32_t nu);

/* Relaxed-SIMD linear algebra & dynamics */
void ddp_step_dynamics(const DdpProblem *prob, const double *x, const double *u, double *x_next);
double ddp_stage_cost(const DdpProblem *prob, const double *x, const double *u);
double ddp_terminal_cost(const DdpProblem *prob, const double *x);

void ddp_linearize_stage(const DdpProblem *prob, const double *x, const double *u,
                         double *fx, double *fu, double *cx, double *cu,
                         double *cxx, double *cuu, double *cxu,
                         double *fxx_vx, double *fuu_vx, double *fxu_vx, const double *vx);

bool ddp_solve(const DdpProblem *prob, DdpWorkspace *ws, int32_t max_iters);

#endif /* DDP_H */

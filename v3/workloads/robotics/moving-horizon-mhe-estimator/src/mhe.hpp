#ifndef MHE_HPP
#define MHE_HPP

#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"

constexpr int32_t MHE_WINDOW = 10;   /* 10 steps in sliding window */
constexpr int32_t MHE_NX     = 6;    /* [px, pz, theta, vx, vz, dz_dist] */
constexpr int32_t MHE_NU     = 2;    /* [fx_contact, fz_contact] */
constexpr int32_t MHE_NSTEP  = 8;    /* NX + NU per window node */
constexpr int32_t MHE_NV     = MHE_WINDOW * MHE_NSTEP; /* 80 decision variables */

struct MheObs {
    double z_px;
    double z_pz;
    double z_vx;
    double z_vz;
    double z_acc_x;
    double z_acc_z;
    double z_gyro;
    int32_t in_stance;
};

struct MheArrivalCost {
    double x_bar[MHE_NX];
    double Pi[MHE_NX * MHE_NX]; /* prior information matrix */
};

struct MheSolverStats {
    double total_pos_rmse;
    double final_dist_est;
    double final_arrival_trace;
    int32_t total_sqp_iters;
    int32_t active_ineq_hits;
    int32_t marginalizations;
};

extern "C" {
    /* WAT branch-hinted active-set & friction cone classifier */
    int32_t mhe_check_bounds_hint(const double *w, int32_t window, const int32_t *stance_flags,
                                  double mu, double d_min, double d_max, int32_t *active_mask);
    double  mhe_armijo_ratio_hint(double cost_new, double cost_old, double grad_dot_dir, double alpha);
}

void mhe_marginalize_oldest(const double *H_full, const double *g_full,
                            const double *w_curr, MheArrivalCost *arrival);

void mhe_solve_window_sqp(const MheArrivalCost *arrival, const MheObs *obs_win,
                          double dt, double mu_fric, double *w_win,
                          int32_t *out_iters, int32_t *out_ineq_hits);

#endif // MHE_HPP

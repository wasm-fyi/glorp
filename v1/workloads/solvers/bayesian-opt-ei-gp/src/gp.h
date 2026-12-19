#ifndef BAYESIAN_OPT_GP_H
#define BAYESIAN_OPT_GP_H

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include "glorp_shim.h"

#define BO_MAX_DIM 6
#define BO_MAX_OBS 64

typedef struct {
    int dim;
    int n_obs;
    double x_obs[BO_MAX_OBS * BO_MAX_DIM];
    double y_obs[BO_MAX_OBS];
    double y_mean;
    double y_std;
    double lengthscale;
    double signal_var;
    double noise_var;
    double chol_L[BO_MAX_OBS * BO_MAX_OBS];
    double alpha[BO_MAX_OBS];
    double lml;
} GpModel;

double gp_matern52(const double *a, const double *b, int dim, double ls, double sig_var);
int gp_fit(GpModel *gp);
void gp_tune_hyperparams(GpModel *gp);
void gp_predict(const GpModel *gp, const double *x, double *out_mean, double *out_std);

double expected_improvement(const GpModel *gp, const double *x, double best_y, double xi);
double maximize_ei_direct(const GpModel *gp, double best_y, double xi, int max_iters, double *out_x);

typedef double (*bo_obj_fn)(const double *x);

typedef struct {
    const char *name;
    int dim;
    int init_points;
    int bo_iters;
    bo_obj_fn fn;
} BoProblem;

typedef struct {
    double best_y;
    double best_x[BO_MAX_DIM];
    double last_lml;
    double last_ei;
    int total_evals;
} BoSummary;

BoSummary run_bo_problem(const BoProblem *prob);
void get_bo_problems(BoProblem *out_probs, int *out_count);

#endif

#ifndef VEGAS_H
#define VEGAS_H

#include "glorp_shim.h"
#include <math.h>

#define VEGAS_MAX_DIM  8
#define VEGAS_NBINS    50

typedef double (*vegas_fn)(int dim, const double *x, void *userdata);

typedef struct {
    int dim;
    int nbins;
    int n_strata_per_axis;
    int samples_per_stratum;
    double alpha;
    uint64_t rng_state;
    double *xi;      /* [dim * (nbins + 1)] grid edges in [0, 1] */
    double *d_acc;   /* [dim * nbins] accumulated bin variance weights */
    int *d_cnt;      /* [dim * nbins] bin sample counts */
    double *m_wt;    /* [nbins] temporary importance density */
    double *xi_new;  /* [nbins + 1] temporary resampled edges */
} VegasGrid;

typedef struct {
    double estimate;
    double std_err;
    double chi2_per_dof;
    double initial_std_err;
    double final_stage_std_err;
} VegasResult;

VegasGrid *vegas_create(int dim, int nbins, int strata_per_axis, int samples_per_stratum, double alpha, uint64_t seed);
void vegas_run(VegasGrid *vg, vegas_fn fn, void *userdata, int warmup_stages, int eval_stages, VegasResult *out);

/* Test integrands and analytical reference utilities */
double integrand_bimodal_gauss_4d(int dim, const double *x, void *ud);
double exact_bimodal_gauss_4d(void);

double integrand_cauchy_5d(int dim, const double *x, void *ud);
double integrand_coupled_ridge_6d(int dim, const double *x, void *ud);

#endif

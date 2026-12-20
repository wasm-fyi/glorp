#ifndef HMC_H
#define HMC_H

#include "glorp_shim.h"
#include <math.h>

#define HMC_MAX_DIM 16
#define HMC_MAX_CHAINS 2
#define HMC_MAX_SAMPLES 400
#define HMC_LOGREG_N 64
#define HMC_LOGREG_D 8

typedef struct {
    int dim;
    double (*log_prob_grad)(int dim, const double *q, double *grad, const void *ctx);
    const void *ctx;
} TargetModel;

typedef struct {
    double rho;
    double mu[HMC_MAX_DIM];
} Ar1MvnCtx;

typedef struct {
    double sigma_v;
} FunnelCtx;

typedef struct {
    double X[HMC_LOGREG_N * HMC_LOGREG_D];
    int y[HMC_LOGREG_N];
    double prior_inv_var;
} LogRegCtx;

typedef struct {
    double eps;
    double eps_bar;
    double h_bar;
    double mu;
    double gamma;
    double t0;
    double kappa;
    double delta;
} DualAvgState;

typedef struct {
    int count;
    double mean[HMC_MAX_DIM];
    double m2[HMC_MAX_DIM];
} WelfordState;

typedef struct {
    int n_samples;
    int dim;
    double adapted_eps;
    double accept_rate;
    int n_divergent;
    double total_leapfrogs;
    double *samples; /* [n_samples * dim] */
    double inv_mass[HMC_MAX_DIM];
} ChainResult;

typedef struct {
    double mean[HMC_MAX_DIM];
    double var[HMC_MAX_DIM];
    double r_hat[HMC_MAX_DIM];
    double ess[HMC_MAX_DIM];
    double min_ess;
    double max_r_hat;
} ChainDiagnostics;

/* Models */
void init_ar1_mvn_model(TargetModel *m, Ar1MvnCtx *ctx, int dim, double rho);
void init_funnel_model(TargetModel *m, FunnelCtx *ctx, int dim, double sigma_v);
void init_logreg_model(TargetModel *m, LogRegCtx *ctx, uint64_t seed);
bool verify_model_gradients(const TargetModel *m, const double *q_test);

/* Leapfrog & Mass/RNG utilities */
double rand_uniform01(uint64_t *rng);
double rand_normal(uint64_t *rng);
double kinetic_energy(int dim, const double *p, const double *inv_mass);
void leapfrog_step(const TargetModel *m, const double *inv_mass, double *q, double *p, double *grad, double *lp, double eps);
bool verify_leapfrog_reversibility(const TargetModel *m, const double *q0, double eps, int n_steps);

/* Dual Averaging + HMC + NUTS */
void dual_avg_init(DualAvgState *da, double eps0, double delta);
void dual_avg_update(DualAvgState *da, int iter, double alpha);
double find_reasonable_epsilon(const TargetModel *m, const double *q, const double *inv_mass, uint64_t *rng);

void welford_init(WelfordState *w, int dim);
void welford_update(WelfordState *w, const double *x);
void welford_finalize_inv_mass(const WelfordState *w, double *inv_mass);

void run_hmc_chain(
    const TargetModel *m,
    const double *q_init,
    int n_warmup,
    int n_samples,
    int n_leapfrog,
    double target_accept,
    uint64_t seed,
    ChainResult *out
);

void run_nuts_chain(
    const TargetModel *m,
    const double *q_init,
    int n_warmup,
    int n_samples,
    int max_tree_depth,
    double target_accept,
    uint64_t seed,
    ChainResult *out
);

/* Diagnostics */
void compute_multichain_diagnostics(
    const ChainResult *chains,
    int n_chains,
    ChainDiagnostics *out
);

#endif

#ifndef LW_SHRINK_H
#define LW_SHRINK_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    size_t T; /* observations (even) */
    size_t N; /* assets (even) */
    double *returns_col; /* N x T column-major demeaned returns */
    double *sample_cov;  /* N x N */
    double *target_cov;  /* N x N */
    double *shrunk_cov;  /* N x N */
    double delta;        /* optimal shrinkage intensity in [0, 1] */
    double r_bar;        /* average sample correlation */
    double pi_hat;
    double rho_hat;
    double gamma_hat;
} LedoitWolfState;

LedoitWolfState lw_alloc(size_t T, size_t N);
void lw_generate_panel(LedoitWolfState *st, uint64_t seed, double factor_vol, double idio_vol, int n_factors);
void lw_estimate_shrinkage(LedoitWolfState *st);
int lw_solve_gmv_portfolio(const LedoitWolfState *st, double *out_weights, double *out_port_var);
uint64_t lw_quantize_and_hash(const LedoitWolfState *st, const double *weights, double port_var, uint64_t seed);

#endif

#ifndef COINT_HPP
#define COINT_HPP

#include <stddef.h>
#include <stdint.h>

constexpr int MAX_ASSETS = 6;
constexpr int MAX_OBS    = 600;
constexpr int MAX_LAGS   = 4;

struct Matrix {
    int rows;
    int cols;
    double *data;

    double &at(int r, int c) { return data[r * cols + c]; }
    double at(int r, int c) const { return data[r * cols + c]; }
};

Matrix mat_alloc(int r, int c);
void mat_zero(Matrix &m);

// Relaxed-SIMD matrix kernels
void mat_xt_y(const Matrix &X, const Matrix &Y, Matrix &Out, double scale = 1.0);
void mat_mul(const Matrix &A, const Matrix &B, Matrix &Out);
bool cholesky_decomp(const Matrix &A, Matrix &L);
bool invert_spd_from_chol(const Matrix &L, Matrix &Inv);
bool inv_sqrt_spd(const Matrix &A, Matrix &InvSqrt);
void jacobi_eigen_sym(const Matrix &A, double *evals_desc, Matrix &evecs);
bool solve_ols(const Matrix &X, const double *y, double *beta_out, double *resid_out, double *se_beta0_out);

struct AdfResult {
    int best_lag;
    double t_stat;
    double gamma;
    double half_life;
    double aic;
    bool stationary_5pct;
};

AdfResult run_adf_test(const double *series, int n, int max_lags, bool with_trend);
AdfResult run_engle_granger_pair(const double *y, const double *x, int n, int max_lags);

struct JohansenResult {
    int k_assets;
    int t_eff;
    int estimated_rank;
    double eigenvalues[MAX_ASSETS];
    double trace_stats[MAX_ASSETS];
    double max_eig_stats[MAX_ASSETS];
    double beta_top[MAX_ASSETS];
    double alpha_top[MAX_ASSETS];
};

JohansenResult run_johansen_test(const Matrix &prices, int vecm_lags);

#endif

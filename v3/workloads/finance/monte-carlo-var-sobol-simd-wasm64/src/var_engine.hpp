#pragma once

#include "cholesky.hpp"

namespace glorp::qmc {

struct PortfolioBook {
    float delta[NUM_ASSETS];      // Linear dollar exposure per 1-sigma shock or unit move
    float gamma[NUM_ASSETS];      // Quadratic convexity exposure (0.5 * gamma * dr^2)
    float cross_vega[NUM_ASSETS]; // Cross gamma/vega sensitivity to VIX shock (asset 15)
    float vol_annual[NUM_ASSETS]; // Annualized factor volatility
    bool linear_only;
};

struct VarMetrics {
    double var_95;
    double var_99;
    double cvar_95;
    double cvar_99;
    double mean_pnl;
    double std_pnl;
    double comp_var_sum;
    double comp_var[NUM_ASSETS];
};

VarMetrics run_sobol_var_simulation(
    const SobolTable &sobol,
    const CholeskyMatrix &chol,
    const PortfolioBook &book,
    int num_paths,
    int horizon_days);

} // namespace glorp::qmc

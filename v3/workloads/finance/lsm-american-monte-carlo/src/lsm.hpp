#ifndef GLORP_LSM_HPP
#define GLORP_LSM_HPP

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

namespace lsm {

constexpr int MAX_ASSETS = 5;
constexpr int MAX_STEPS  = 12;
constexpr int N_BASIS    = 10; // Weighted Laguerre L0..L3 on S_(1) + L1..L2 on S_(2) + cross & basket terms

enum class PayoffKind : int {
    MaxCall    = 0, // max(max_j S_j - K, 0)
    MinPut     = 1, // max(K - min_j S_j, 0)
    BasketCall = 2, // max((1/d)*sum_j S_j - K, 0)
};

struct ContractSpec {
    int n_assets;
    int n_steps;
    int n_paths; // must be even (antithetic pairs)
    PayoffKind payoff;
    double strike;
    double maturity;
    double rate;
    double s0[MAX_ASSETS];
    double vol[MAX_ASSETS];
    double div[MAX_ASSETS];
    double corr[MAX_ASSETS][MAX_ASSETS];
    uint64_t seed;
};

struct PricingResult {
    double in_sample_price;
    double out_of_sample_price;
    double std_error;
    double european_price;
    double early_exercise_premium;
    uint32_t ridge_fallbacks;
    uint32_t total_exercises;
    uint32_t exercise_hist[MAX_STEPS];
};

// Active QR regression context bridged cleanly to Wasm 3.0 exception guard (qr_guard.wat)
struct QrWorkspace {
    double *X;        // Column-major design matrix [N_BASIS][max_n] (mutated by Householder QR)
    double *X_orig;   // Preserved copy of design matrix for Ridge fallback if singular_pivot thrown
    double *y;        // Target discounted continuation cashflows [max_n] (mutated to Q^T y)
    double *y_orig;   // Preserved copy of RHS for Ridge fallback
    double *beta;     // Solved regression coefficients [N_BASIS]
    int32_t *itm_idx; // Indices of in-the-money paths [max_n]
    double *intr;     // Intrinsic payoff values for ITM paths [max_n]
    int max_n;
    int cur_n;
    int cur_p;
    double pivot_tol;
};

extern QrWorkspace g_qr_ws;

// Vectorized relaxed-SIMD special math & path simulation (src/rng_paths.cpp)
v128_t exp_f64x2_relaxed(v128_t x);
bool cholesky_factor(int d, const double corr[MAX_ASSETS][MAX_ASSETS], double L[MAX_ASSETS][MAX_ASSETS]);
void simulate_correlated_gbm_paths(
    const ContractSpec &spec,
    const double L[MAX_ASSETS][MAX_ASSETS],
    uint64_t seed,
    double *paths // layout: paths[(step * spec.n_assets + asset) * spec.n_paths + p]
);

// Laguerre basis + Householder QR & Ridge fallback (src/qr_laguerre.cpp)
void build_laguerre_basis_row(
    int d,
    const double *spot_t,
    double inv_strike,
    double out_phi[N_BASIS]
);
int assemble_itm_design(
    const ContractSpec &spec,
    const double *paths,
    int step,
    const double *cashflow,
    double df_step,
    QrWorkspace &ws
);
double eval_continuation_simd(const double phi[N_BASIS], const double beta[N_BASIS]);

// Full 2-pass Longstaff-Schwartz pricer (src/lsm_pricer.cpp)
PricingResult price_bermudan_lsm(const ContractSpec &spec, QrWorkspace &ws, double *paths, double *cashflow);

} // namespace lsm

// C ABI bridge between C++ QR solver and Wasm 3.0 `exceptions` module (src/qr_guard.wat)
extern "C" {
    // Imported from src/qr_guard.wat (resolved via wasm-merge)
    int32_t wat_guarded_qr_solve(int32_t n_itm, int32_t n_basis);
    void wat_throw_singular(int32_t col);

    // Exported from C++ and called inside Wasm 3.0 `try_table` in src/qr_guard.wat
    int32_t cpp_qr_factor_step(int32_t n_itm, int32_t n_basis);
    int32_t cpp_ridge_fallback(int32_t n_itm, int32_t n_basis, int32_t failed_col);
}

#endif // GLORP_LSM_HPP

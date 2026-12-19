#include "lsm.hpp"
#include "xxhash.h"
#include <string.h>

using namespace lsm;

static inline void fill_equicorr(int d, double rho, double corr[MAX_ASSETS][MAX_ASSETS]) {
    for (int i = 0; i < d; ++i) {
        for (int j = 0; j < d; ++j) {
            corr[i][j] = (i == j) ? 1.0 : rho;
        }
    }
}

// Quantize f64 via saturating nontrapping fp-to-int (`i64.trunc_sat_f64_s`)
static inline int64_t quantize_f64(double v, double scale) {
    return __builtin_wasm_trunc_saturate_s_i64_f64(v * scale);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    constexpr int N_PATHS = 4096; // 2048 antithetic pairs x 2 passes (train + out-of-sample) = 8192 paths/contract
    const size_t path_elems = static_cast<size_t>(MAX_STEPS) * MAX_ASSETS * N_PATHS;

    double *paths    = static_cast<double *>(glorp_malloc(path_elems * sizeof(double)));
    double *cashflow = static_cast<double *>(glorp_malloc(N_PATHS * sizeof(double)));

    g_qr_ws.X       = static_cast<double *>(glorp_malloc(static_cast<size_t>(N_BASIS) * N_PATHS * sizeof(double)));
    g_qr_ws.X_orig  = static_cast<double *>(glorp_malloc(static_cast<size_t>(N_BASIS) * N_PATHS * sizeof(double)));
    g_qr_ws.y       = static_cast<double *>(glorp_malloc(N_PATHS * sizeof(double)));
    g_qr_ws.y_orig  = static_cast<double *>(glorp_malloc(N_PATHS * sizeof(double)));
    g_qr_ws.beta    = static_cast<double *>(glorp_malloc(N_BASIS * sizeof(double)));
    g_qr_ws.itm_idx = static_cast<int32_t *>(glorp_malloc(N_PATHS * sizeof(int32_t)));
    g_qr_ws.intr    = static_cast<double *>(glorp_malloc(N_PATHS * sizeof(double)));
    g_qr_ws.max_n   = N_PATHS;
    g_qr_ws.pivot_tol = 1e-6;

    // 6 diverse institutional multi-asset Bermudan option contracts
    ContractSpec contracts[6];
    memset(contracts, 0, sizeof(contracts));

    // 1. Broadie-Glasserman 4-asset ATM Bermudan Max-Call (S0=100, K=100, T=3Y, M=12, q=10%)
    contracts[0].n_assets = 4;
    contracts[0].n_steps  = 12;
    contracts[0].n_paths  = N_PATHS;
    contracts[0].payoff   = PayoffKind::MaxCall;
    contracts[0].strike   = 100.0;
    contracts[0].maturity = 3.0;
    contracts[0].rate     = 0.05;
    for (int a = 0; a < 4; ++a) {
        contracts[0].s0[a]  = 100.0;
        contracts[0].vol[a] = 0.20;
        contracts[0].div[a] = 0.10;
    }
    fill_equicorr(4, 0.30, contracts[0].corr);
    contracts[0].seed = 0x154C0001ULL;

    // 2. 4-asset ITM Bermudan Max-Call with stronger correlation
    contracts[1] = contracts[0];
    contracts[1].maturity = 2.0;
    for (int a = 0; a < 4; ++a) {
        contracts[1].s0[a]  = 112.0;
        contracts[1].vol[a] = 0.24 + 0.02 * a;
        contracts[1].div[a] = 0.08;
    }
    fill_equicorr(4, 0.55, contracts[1].corr);
    contracts[1].seed = 0x154C0002ULL;

    // 3. Deep-OTM 4-asset Bermudan Max-Call (triggers sparse early ITM dates -> Wasm 3.0 `$singular_pivot` exception -> Ridge!)
    contracts[2] = contracts[0];
    contracts[2].maturity = 1.2;
    contracts[2].strike   = 140.0;
    for (int a = 0; a < 4; ++a) {
        contracts[2].s0[a]  = 78.0;
        contracts[2].vol[a] = 0.18;
        contracts[2].div[a] = 0.04;
    }
    fill_equicorr(4, 0.25, contracts[2].corr);
    contracts[2].seed = 0x154C0003ULL;

    // 4. 5-asset Asymmetric High-Vol Bermudan Max-Call
    contracts[3].n_assets = 5;
    contracts[3].n_steps  = 12;
    contracts[3].n_paths  = N_PATHS;
    contracts[3].payoff   = PayoffKind::MaxCall;
    contracts[3].strike   = 100.0;
    contracts[3].maturity = 2.5;
    contracts[3].rate     = 0.045;
    const double s0_5[5]  = { 95.0, 102.0, 98.0, 106.0, 92.0 };
    const double vol_5[5] = { 0.22, 0.30, 0.26, 0.35, 0.28 };
    const double div_5[5] = { 0.06, 0.09, 0.05, 0.11, 0.07 };
    for (int a = 0; a < 5; ++a) {
        contracts[3].s0[a]  = s0_5[a];
        contracts[3].vol[a] = vol_5[a];
        contracts[3].div[a] = div_5[a];
    }
    // Structured factor correlation matrix
    for (int i = 0; i < 5; ++i) {
        for (int j = 0; j < 5; ++j) {
            contracts[3].corr[i][j] = (i == j) ? 1.0 : (0.15 + 0.08 * (5 - (i > j ? i - j : j - i)));
        }
    }
    contracts[3].seed = 0x154C0004ULL;

    // 5. 4-asset Bermudan Worst-Of Min-Put (rainbow put with early exercise on downside)
    contracts[4] = contracts[0];
    contracts[4].payoff   = PayoffKind::MinPut;
    contracts[4].strike   = 100.0;
    contracts[4].maturity = 2.0;
    contracts[4].rate     = 0.06;
    for (int a = 0; a < 4; ++a) {
        contracts[4].s0[a]  = 100.0;
        contracts[4].vol[a] = 0.25;
        contracts[4].div[a] = 0.02;
    }
    fill_equicorr(4, 0.35, contracts[4].corr);
    contracts[4].seed = 0x154C0005ULL;

    // 6. 4-asset Bermudan Arithmetic Basket Call
    contracts[5] = contracts[0];
    contracts[5].payoff   = PayoffKind::BasketCall;
    contracts[5].strike   = 100.0;
    contracts[5].maturity = 3.0;
    contracts[5].rate     = 0.05;
    for (int a = 0; a < 4; ++a) {
        contracts[5].s0[a]  = 104.0;
        contracts[5].vol[a] = 0.28;
        contracts[5].div[a] = 0.09;
    }
    fill_equicorr(4, 0.40, contracts[5].corr);
    contracts[5].seed = 0x154C0006ULL;

    // Pack quantized contract results into an audit buffer hashed with vendored XXH64
    struct AuditRecord {
        int64_t in_sample_u6;
        int64_t oos_u6;
        int64_t se_u6;
        int64_t euro_u6;
        int64_t prem_u6;
        uint32_t fallbacks;
        uint32_t exercises;
        uint32_t hist[MAX_STEPS];
    };
    AuditRecord audit[6];
    memset(audit, 0, sizeof(audit));

    uint32_t total_fallbacks = 0;
    for (int c = 0; c < 6; ++c) {
        PricingResult r = price_bermudan_lsm(contracts[c], g_qr_ws, paths, cashflow);
        audit[c].in_sample_u6 = quantize_f64(r.in_sample_price, 100000.0);
        audit[c].oos_u6       = quantize_f64(r.out_of_sample_price, 100000.0);
        audit[c].se_u6        = quantize_f64(r.std_error, 1000000.0);
        audit[c].euro_u6      = quantize_f64(r.european_price, 100000.0);
        audit[c].prem_u6      = quantize_f64(r.early_exercise_premium, 100000.0);
        audit[c].fallbacks    = r.ridge_fallbacks;
        audit[c].exercises    = r.total_exercises;
        memcpy(audit[c].hist, r.exercise_hist, sizeof(r.exercise_hist));
        total_fallbacks += r.ridge_fallbacks;
    }

    // Verify that the Wasm 3.0 exception -> Ridge fallback path was genuinely exercised!
    if (total_fallbacks == 0) {
        __builtin_trap();
    }

    return XXH64(audit, sizeof(audit), 0x4C534D51523330ULL);
}

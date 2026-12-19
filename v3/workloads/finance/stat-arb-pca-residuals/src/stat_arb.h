#ifndef GLORP_STAT_ARB_H
#define GLORP_STAT_ARB_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

#define SA_N_STOCKS   40
#define SA_N_DAYS     128
#define SA_WIN_DAYS   60  /* divisible by 4 for f32x4 relaxed-SIMD */
#define SA_K_FACTORS  5
#define SA_N_SECTORS  4

typedef struct {
    float top_eigenvals[SA_K_FACTORS];
    float mean_kappa;
    float mean_abs_sscore;
    float long_exposure;
    float short_exposure;
    float oos_pnl_bps;
    int32_t active_signals;
    float s_scores[SA_N_STOCKS];
} StatArbWindowResult;

void sa_generate_returns(
    uint64_t seed,
    float returns_panel[SA_N_STOCKS][SA_N_DAYS]
);

void sa_run_window(
    const float returns_panel[SA_N_STOCKS][SA_N_DAYS],
    int32_t t_start,
    StatArbWindowResult *out_res
);

#endif

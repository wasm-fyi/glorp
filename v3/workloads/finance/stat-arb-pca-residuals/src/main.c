#include "stat_arb.h"
#include "glorp_shim.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    float (*panel)[SA_N_DAYS] = (float (*)[SA_N_DAYS])glorp_malloc(
        sizeof(float) * SA_N_STOCKS * SA_N_DAYS
    );
    sa_generate_returns(0x4156454C4C414E45ULL, panel);

    uint64_t digest = 0x5043415F4F553333ULL; /* "PCA_OU33" */
    StatArbWindowResult res;

    for (int32_t w = 0; w < 4; ++w) {
        int32_t t0 = w * 20;
        sa_run_window(panel, t0, &res);

        int64_t metrics[6 + SA_K_FACTORS];
        for (int k = 0; k < SA_K_FACTORS; ++k) {
            metrics[k] = (int64_t)(res.top_eigenvals[k] * 10000.0f + 0.5f);
        }
        metrics[SA_K_FACTORS + 0] = (int64_t)(res.mean_kappa * 100.0f + 0.5f);
        metrics[SA_K_FACTORS + 1] = (int64_t)(res.mean_abs_sscore * 1000.0f + 0.5f);
        metrics[SA_K_FACTORS + 2] = (int64_t)(res.long_exposure * 10.0f);
        metrics[SA_K_FACTORS + 3] = (int64_t)(res.short_exposure * 10.0f);
        metrics[SA_K_FACTORS + 4] = (int64_t)(res.oos_pnl_bps * 1000.0f);
        metrics[SA_K_FACTORS + 5] = (int64_t)res.active_signals;
        digest = XXH64(metrics, sizeof(metrics), digest);

        int32_t q_scores[SA_N_STOCKS];
        for (int i = 0; i < SA_N_STOCKS; ++i) {
            q_scores[i] = (int32_t)(res.s_scores[i] * 1000.0f);
        }
        digest = XXH64(q_scores, sizeof(q_scores), digest);
    }

    glorp_free(panel);
    return digest;
}

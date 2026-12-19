#include "hmc.h"

static inline uint64_t mix_f64(uint64_t h, double x) {
    int64_t q = (int64_t)(x * 1e6 + (x >= 0.0 ? 0.5 : -0.5));
    h = glorp_fnv1a64_u64(h, (uint64_t)q);
    if (x == 0.0) return glorp_fnv1a64_u64(h, 0ULL);
    union { double d; uint64_t u; } u;
    u.d = x;
    return glorp_fnv1a64_u64(h, u.u);
}

static uint64_t hash_diagnostics(uint64_t h, int dim, const ChainDiagnostics *diag, const ChainResult *chains, int n_chains) {
    for (int d = 0; d < dim; d++) {
        h = mix_f64(h, diag->mean[d]);
        h = mix_f64(h, diag->var[d]);
        h = mix_f64(h, diag->r_hat[d]);
        h = mix_f64(h, diag->ess[d]);
    }
    for (int c = 0; c < n_chains; c++) {
        h = mix_f64(h, chains[c].adapted_eps);
        h = mix_f64(h, chains[c].accept_rate);
        h = mix_f64(h, chains[c].total_leapfrogs);
    }
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();

    /* 1. Initialize 3 Bayesian posterior models */
    TargetModel m_ar1, m_funnel, m_logreg;
    Ar1MvnCtx ar1_ctx;
    FunnelCtx funnel_ctx;
    LogRegCtx logreg_ctx;

    init_ar1_mvn_model(&m_ar1, &ar1_ctx, 12, 0.82);
    init_funnel_model(&m_funnel, &funnel_ctx, 10, 1.5);
    init_logreg_model(&m_logreg, &logreg_ctx, 0xA11CE5EED0001ULL);

    double q_test[HMC_MAX_DIM];
    for (int i = 0; i < HMC_MAX_DIM; i++) q_test[i] = 0.25 * sin((double)(i + 1));

    if (!verify_model_gradients(&m_ar1, q_test)) return 0xDEAD0001ULL;
    if (!verify_model_gradients(&m_funnel, q_test)) return 0xDEAD0002ULL;
    if (!verify_model_gradients(&m_logreg, q_test)) return 0xDEAD0003ULL;

    if (!verify_leapfrog_reversibility(&m_ar1, q_test, 0.05, 16)) return 0xDEAD0004ULL;
    if (!verify_leapfrog_reversibility(&m_logreg, q_test, 0.04, 16)) return 0xDEAD0005ULL;

    /* 2. Run dual-averaged HMC (2 chains) on 12D correlated AR(1) MVN */
    ChainResult chains[HMC_MAX_CHAINS];
    ChainDiagnostics diag;
    for (int c = 0; c < HMC_MAX_CHAINS; c++) {
        double q0[HMC_MAX_DIM];
        for (int i = 0; i < m_ar1.dim; i++) q0[i] = (c == 0 ? 0.5 : -0.5) * cos((double)i);
        run_hmc_chain(&m_ar1, q0, 160, 240, 10, 0.78, 0x1001ULL + (uint64_t)c * 7919ULL, &chains[c]);
    }
    compute_multichain_diagnostics(chains, HMC_MAX_CHAINS, &diag);
    if (diag.max_r_hat > 1.25 || diag.min_ess < 20.0) return 0xDEAD0010ULL;
    for (int d = 0; d < m_ar1.dim; d++) {
        if (fabs(diag.mean[d] - ar1_ctx.mu[d]) > 0.65) return 0xDEAD0011ULL;
    }
    h = hash_diagnostics(h, m_ar1.dim, &diag, chains, HMC_MAX_CHAINS);

    /* 3. Run NUTS (2 chains) on 10D Neal's Funnel */
    for (int c = 0; c < HMC_MAX_CHAINS; c++) {
        double q0[HMC_MAX_DIM];
        for (int i = 0; i < m_funnel.dim; i++) q0[i] = (c == 0 ? 0.2 : -0.2);
        run_nuts_chain(&m_funnel, q0, 160, 220, 6, 0.80, 0x2002ULL + (uint64_t)c * 7919ULL, &chains[c]);
    }
    compute_multichain_diagnostics(chains, HMC_MAX_CHAINS, &diag);
    if (diag.max_r_hat > 1.30 || diag.min_ess < 15.0) return 0xDEAD0020ULL;
    h = hash_diagnostics(h, m_funnel.dim, &diag, chains, HMC_MAX_CHAINS);

    /* 4. Run NUTS (2 chains) on 8D Bayesian Logistic Regression posterior */
    for (int c = 0; c < HMC_MAX_CHAINS; c++) {
        double q0[HMC_MAX_DIM];
        for (int i = 0; i < m_logreg.dim; i++) q0[i] = (c == 0 ? 0.3 : -0.3);
        run_nuts_chain(&m_logreg, q0, 140, 200, 6, 0.80, 0x3003ULL + (uint64_t)c * 7919ULL, &chains[c]);
    }
    compute_multichain_diagnostics(chains, HMC_MAX_CHAINS, &diag);
    if (diag.max_r_hat > 1.20 || diag.min_ess < 25.0) return 0xDEAD0030ULL;
    h = hash_diagnostics(h, m_logreg.dim, &diag, chains, HMC_MAX_CHAINS);

    return h;
}

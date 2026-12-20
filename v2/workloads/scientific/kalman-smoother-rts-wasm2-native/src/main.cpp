#include "rts_smoother.hpp"

static inline uint64_t mix_f64_main(uint64_t h, double x) {
    int64_t q = (int64_t)(x * 1e6 + (x >= 0.0 ? 0.5 : -0.5));
    h = glorp_fnv1a64_u64(h, (uint64_t)q);
    if (x == 0.0) return glorp_fnv1a64_u64(h, 0ULL);
    union { double d; uint64_t u; } u;
    u.d = x;
    return glorp_fnv1a64_u64(h, u.u);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();

    RtsMetrics m1 = run_3d_ca_tracking_scenario(&h);
    if (m1.steps_processed <= 0) return 0xDEAD0001ULL;
    if (m1.max_cov_trace_violation > 1e-10) return 0xDEAD0002ULL;
    if (m1.smoothed_rmse >= m1.filtered_rmse) return 0xDEAD0003ULL;
    h = mix_f64_main(h, m1.log_likelihood);
    h = mix_f64_main(h, m1.smoothed_rmse);

    RtsMetrics m2 = run_coupled_oscillator_scenario(&h);
    if (m2.steps_processed <= 0) return 0xDEAD0004ULL;
    if (m2.max_cov_trace_violation > 1e-10) return 0xDEAD0005ULL;
    if (m2.smoothed_rmse >= m2.filtered_rmse) return 0xDEAD0006ULL;
    h = mix_f64_main(h, m2.log_likelihood);
    h = mix_f64_main(h, m2.smoothed_rmse);

    return h;
}

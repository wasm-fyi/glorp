#include "sqp.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

static inline int64_t q1e4(double v) {
    double s = v * 10000.0;
    return (int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    sqp_options_t opt = {
        .max_iter = 90,
        .watchdog_len = 3,
        .tol_kkt = 1e-5,
        .tol_feas = 1e-6
    };

    uint64_t h = 0x5C910000A1B2C3D4ULL;
    int32_t count = nlp_suite_count();

    for (int32_t idx = 0; idx < count; idx++) {
        sqp_problem_t prob;
        sqp_result_t res;
        nlp_suite_get(idx, &prob);
        sqp_solve(&prob, &opt, &res);

        /* Verify primal feasibility and box bounds */
        if (!isfinite(res.f_val) || res.max_viol > 1e-4) {
            __builtin_trap();
        }
        for (int32_t j = 0; j < prob.n; j++) {
            if (!isfinite(res.x[j]) || res.x[j] < prob.lb[j] - 1e-5 || res.x[j] > prob.ub[j] + 1e-5) {
                __builtin_trap();
            }
        }
        /* HS71 reference optimum sanity check (f* ~ 17.014017) */
        if (idx == 0 && fabs(res.f_val - 17.014017) > 1e-3) {
            __builtin_trap();
        }

        int64_t q_rec[2 + SQP_MAX_N];
        q_rec[0] = q1e4(res.f_val);
        q_rec[1] = (int64_t)res.iterations * 1000LL + (int64_t)res.converged;
        for (int32_t j = 0; j < prob.n; j++) {
            q_rec[2 + j] = q1e4(res.x[j]);
        }
        h = XXH64(q_rec, (size_t)(2 + prob.n) * sizeof(int64_t), h ^ ((uint64_t)idx * 0x9E3779B97F4A7C15ULL));
    }

    return h;
}

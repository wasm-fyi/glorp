#include "glorp_shim.h"
#include "models.hpp"
#include "nested_sampler.hpp"
#define XXH_STATIC_LINKING_ONLY
#include "xxhash.h"
#include <math.h>
#include <stddef.h>
#include <stdint.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

static uint64_t hash_double(XXH64_state_t* st, double v) {
    double clean = (v == 0.0) ? 0.0 : v;
    XXH64_update(st, &clean, sizeof(clean));
    return 0;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    ns::init_problem_data();

    const ns::BayesianProblem suite[3] = {
        {ns::ModelKind::GaussianShells6D, 6, 150, 1e-3, "gaussian-shells-6d"},
        {ns::ModelKind::RosenbrockBanana5D, 5, 120, 1e-3, "rosenbrock-banana-5d"},
        {ns::ModelKind::ExoplanetRV7D, 8, 140, 1e-3, "exoplanet-rv-8d"},
    };

    XXH64_state_t st;
    XXH64_reset(&st, 0x4E45535445445331ULL);

    for (int p = 0; p < 3; p++) {
        ns::NestedResult r = ns::run_nested_sampling(suite[p], 0x9E3779B97F4A7C15ULL + static_cast<uint64_t>(p) * 1337ULL);

        // Sanity checks on Bayesian evidence convergence
        if (!isfinite(r.log_z) || !isfinite(r.information_h)) {
            return 0xDEAD0001ULL + static_cast<uint64_t>(p);
        }
        if (p == 0) {
            // 6D dual Gaussian shells: analytical log Z ~ -9.31 (prior [-6,6]^6 volume 12^6)
            if (r.log_z < -12.0 || r.log_z > -7.0) {
                return 0xDEAD0010ULL;
            }
        }

        hash_double(&st, r.log_z);
        hash_double(&st, r.log_z_err);
        hash_double(&st, r.information_h);
        hash_double(&st, r.max_log_l);
        for (int j = 0; j < suite[p].dim; j++) {
            hash_double(&st, r.post_mean[j]);
            hash_double(&st, r.post_std[j]);
        }
        XXH64_update(&st, &r.iterations, sizeof(r.iterations));
        XXH64_update(&st, &r.total_evals, sizeof(r.total_evals));
    }

    return static_cast<uint64_t>(XXH64_digest(&st));
}

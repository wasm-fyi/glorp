#ifndef NESTED_SAMPLING_SAMPLER_HPP
#define NESTED_SAMPLING_SAMPLER_HPP

#include "ellipsoid.hpp"
#include "models.hpp"
#include "prng.hpp"

namespace ns {

struct NestedResult {
    double log_z;
    double log_z_err;
    double information_h;
    double max_log_l;
    double post_mean[MAX_DIM];
    double post_std[MAX_DIM];
    int iterations;
    int total_evals;
    int ell_accepts;
    int slice_accepts;
};

NestedResult run_nested_sampling(const BayesianProblem& prob, uint64_t seed);

} // namespace ns

#endif

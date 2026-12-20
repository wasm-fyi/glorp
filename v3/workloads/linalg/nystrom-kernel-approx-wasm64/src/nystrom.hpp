#ifndef NYSTROM_APPROX_HPP
#define NYSTROM_APPROX_HPP

#include "matrix.hpp"

namespace nystrom {

struct NystromMetrics {
    double rel_frob_err = 0.0;
    double rel_trace_err = 0.0;
    double woodbury_res = 0.0;
    double krr_fit_mse = 0.0;
    size_t kept_rank = 0;
    int eig_sweeps = 0;
};

IndexVec select_uniform_landmarks(size_t n, size_t m);
IndexVec select_leverage_landmarks(const DenseMatrix& K, size_t m, double lambda_rls);

NystromMetrics run_nystrom_eval(
    const DenseMatrix& K,
    const IndexVec& landmarks,
    const DoubleVec& y,
    double gamma_krr,
    DoubleVec& out_alpha
);

} // namespace nystrom

#endif

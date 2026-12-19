#ifndef RTS_SMOOTHER_HPP
#define RTS_SMOOTHER_HPP

#include "glorp_shim.h"
#include "linalg.hpp"

struct RtsMetrics {
    double log_likelihood;
    double filtered_rmse;
    double smoothed_rmse;
    double max_cov_trace_violation;
    int steps_processed;
};

template <int NX, int NZ>
struct RtsStepHistory {
    Mat<NX, 1> x_pred;
    Mat<NX, NX> P_pred;
    Mat<NX, 1> x_filt;
    Mat<NX, NX> P_filt;
    Mat<NX, NX> F_next;
    Mat<NX, 1> x_smooth;
    Mat<NX, NX> P_smooth;
};

RtsMetrics run_3d_ca_tracking_scenario(uint64_t *hash_io);
RtsMetrics run_coupled_oscillator_scenario(uint64_t *hash_io);

#endif

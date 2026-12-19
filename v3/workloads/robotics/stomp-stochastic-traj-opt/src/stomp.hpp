#ifndef STOMP_OPT_HPP
#define STOMP_OPT_HPP

#include "edt.hpp"

namespace stomp {

static constexpr int32_t DOF = 6;
static constexpr int32_t N_WP = 36; /* interior optimized waypoints */
static constexpr int32_t K_ROLLOUTS = 16;
static constexpr int32_t N_ITERS = 28;

struct StompResult {
    float init_cost;
    float final_cost;
    float min_clearance;
    float traj[N_WP * DOF];
    uint64_t audit_digest;
};

StompResult run_stomp_optimization(
    const EdtGrid &edt,
    const float q_start[DOF],
    const float q_goal[DOF],
    uint64_t seed);

} // namespace stomp

extern "C" uint64_t stomp_hinted_rollout_audit(const float *costs, int32_t n_rollouts, int32_t n_wp);

#endif

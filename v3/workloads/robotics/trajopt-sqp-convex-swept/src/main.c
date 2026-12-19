#include "trajopt_types.h"
#include "kinematics.h"
#include "sqp_planner.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

/* Freestanding wasm64 compiler-rt 128-bit multiply used by LLVM overflow checks */
__uint128_t __multi3(__uint128_t a, __uint128_t b) {
    uint64_t a_lo = (uint64_t)a, a_hi = (uint64_t)(a >> 64);
    uint64_t b_lo = (uint64_t)b, b_hi = (uint64_t)(b >> 64);
    uint64_t a0 = (uint32_t)a_lo, a1 = a_lo >> 32;
    uint64_t b0 = (uint32_t)b_lo, b1 = b_lo >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    uint64_t mid = (p00 >> 32) + (uint32_t)p01 + (uint32_t)p10;
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32)
                + a_lo * b_hi + a_hi * b_lo;
    return ((__uint128_t)hi << 64) | lo;
}

static inline int64_t q1e4(double v) {
    return (int64_t)floor(v * 10000.0 + 0.5);
}

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    RobotArmModel arm;
    robot_arm_init(&arm);

    int64_t digest[3 * (TRAJ_VARS + 12)];
    int32_t dlen = 0;

    for (int32_t sc_id = 0; sc_id < 3; sc_id++) {
        PlanningScenario sc;
        trajopt_build_scenario(sc_id, &sc);

        double traj[TRAJ_VARS];
        PlanStats st;
        trajopt_plan_sqp(&arm, &sc, traj, &st);

        for (int32_t i = 0; i < TRAJ_VARS; i++) {
            digest[dlen++] = q1e4(traj[i]);
        }
        digest[dlen++] = q1e4(st.initial_smooth_cost);
        digest[dlen++] = q1e4(st.final_smooth_cost);
        digest[dlen++] = q1e4(st.initial_min_clearance);
        digest[dlen++] = q1e4(st.final_min_clearance);
        digest[dlen++] = q1e4(st.final_max_violation);
        digest[dlen++] = (int64_t)st.total_sqp_iters;
        digest[dlen++] = (int64_t)st.total_qp_iters;
        digest[dlen++] = (int64_t)st.total_gjk_calls;
        digest[dlen++] = (int64_t)st.total_epa_calls;
    }

    return XXH64(digest, (size_t)dlen * sizeof(int64_t), 0x5452414A4F505436ULL);
}

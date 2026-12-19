#include "glorp_shim.h"
#include "quadrotor.hpp"
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    QuadParams params = default_quad_params();
    QuadState state{};
    /* Start slightly perturbed (including 45 deg roll) to exercise geometric recovery */
    state.x = {0.0, 0.0, -1.7};
    state.v = {6.8, 7.0, 0.0};
    state.R = rodrigues_exp({0.78, -0.35, 0.25});
    state.W = {0.2, -0.1, 0.05};

    XXH64_state_t *xh = XXH64_createState();
    XXH64_reset(xh, 0xA5A5F0F012345678ULL);

    const double dt = 0.005; /* 200 Hz control & RK4 integration */
    const int steps = 600;   /* 3.0 seconds including full 360-deg flip */

    for (int k = 0; k < steps; ++k) {
        double t = (double)k * dt;
        TrajSetpoint sp = sample_aerobatic_trajectory(t);
        ControlOutput cmd = lee_se3_control(state, sp, params);
        quad_step_rk4(state, cmd, params, dt);

        int32_t qbuf[8] = {
            (int32_t)(state.x.x * 10000.0),
            (int32_t)(state.x.y * 10000.0),
            (int32_t)(state.x.z * 10000.0),
            (int32_t)(state.R.m[2][2] * 100000.0),
            (int32_t)(state.W.x * 10000.0),
            (int32_t)(cmd.total_thrust * 10000.0),
            (int32_t)(cmd.psi_error * 100000.0),
            (int32_t)(cmd.motor_thrusts[0] * 10000.0)
        };
        XXH64_update(xh, qbuf, sizeof(qbuf));
    }

    uint64_t digest = XXH64_digest(xh);
    XXH64_freeState(xh);
    return digest;
}

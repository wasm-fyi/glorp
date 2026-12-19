#include "glorp_shim.h"
#include "kinematics.hpp"
#include "dls_solver.hpp"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

static inline void quantize_4_sat(const float src[4], float scale, int32_t dst[4]) {
    v128_t v = wasm_v128_load(src);
    v128_t s = wasm_f32x4_mul(v, wasm_f32x4_splat(scale));
    v128_t q = wasm_i32x4_trunc_sat_f32x4(s);
    wasm_v128_store(dst, q);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    ArmModel arm = default_7dof_arm();
    double q[NUM_JOINTS];
    for (int j = 0; j < NUM_JOINTS; ++j) q[j] = arm.q_nominal[j];

    XXH64_state_t *xh = XXH64_createState();
    XXH64_reset(xh, 0x9E3779B97F4A7C15ULL);

    /* Generate 80 smooth SE(3) target waypoints including near-singular full-extension reach */
    const int num_waypoints = 80;
    int converged_count = 0;

    for (int w = 0; w < num_waypoints; ++w) {
        double phase = (double)w * (2.0 * M_PI / (double)num_waypoints);

        /* Sweep joint-space reference smoothly with an intentional wrist/reach excursion */
        double q_ref[NUM_JOINTS] = {
            0.65 * sin(phase),
            0.55 + 0.42 * cos(phase),
            0.35 * sin(2.0 * phase),
            -1.05 + 0.72 * sin(phase * 1.5), /* approaches 0 -> elbow extension near-singularity */
            0.40 * cos(phase),
            0.68 - 0.55 * cos(2.0 * phase),
            0.50 * sin(phase)
        };
        SE3 target = forward_kinematics(arm, q_ref);

        IkSolveResult res = solve_dls_ik(arm, target, q, 48, 2e-4, 4e-4);
        if (res.converged) converged_count++;

        float fpack1[4] = {
            (float)q[0], (float)q[1], (float)q[2], (float)q[3]
        };
        float fpack2[4] = {
            (float)q[4], (float)q[5], (float)q[6], (float)res.lambda_used
        };
        float fpack3[4] = {
            (float)res.pos_err, (float)res.rot_err, (float)res.min_sigma, (float)res.iters
        };

        int32_t qbuf[12];
        quantize_4_sat(fpack1, 100000.0f, &qbuf[0]);
        quantize_4_sat(fpack2, 100000.0f, &qbuf[4]);
        quantize_4_sat(fpack3, 100000.0f, &qbuf[8]);
        XXH64_update(xh, qbuf, sizeof(qbuf));
    }

    if (converged_count < 76) {
        XXH64_freeState(xh);
        return 0xDEAD0001ULL;
    }

    uint64_t digest = XXH64_digest(xh);
    XXH64_freeState(xh);
    return digest;
}

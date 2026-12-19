#include "hyperdual.hpp"
#include "xxhash.h"

static inline int64_t qround(double v) {
    return (int64_t)(v >= 0.0 ? (v + 0.5) : (v - 0.5));
}

static void build_rot_zyx(double yaw, double pitch, double roll, double R[9]) {
    double cy = cos(yaw), sy = sin(yaw);
    double cp = cos(pitch), sp = sin(pitch);
    double cr = cos(roll), sr = sin(roll);

    R[0] = cy * cp;  R[1] = cy * sp * sr - sy * cr;  R[2] = cy * sp * cr + sy * sr;
    R[3] = sy * cp;  R[4] = sy * sp * sr + cy * cr;  R[5] = sy * sp * cr - cy * sr;
    R[6] = -sp;      R[7] = cp * sr;                 R[8] = cp * cr;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    IkTarget *target = (IkTarget *)glorp_malloc(sizeof(IkTarget));
    IkResult *res = (IkResult *)glorp_malloc(sizeof(IkResult));

    uint64_t acc_hash = glorp_fnv1a64_init();

    // Solve 10 6-DOF inverse-kinematics target poses (including saddle / near-singular starts)
    for (int32_t k = 0; k < 10; k++) {
        double phase = 0.55 * (double)k;
        target->p_des[0] = 0.35 + 0.22 * cos(phase);
        target->p_des[1] = 0.12 + 0.24 * sin(1.3 * phase);
        target->p_des[2] = 0.38 + 0.18 * sin(0.8 * phase);
        build_rot_zyx(0.4 * sin(phase), 0.35 * cos(0.7 * phase), 0.5 * sin(1.1 * phase), target->R_des);

        // Include deliberate near-singular initial seeds on odd indices to trigger Wasm EH fallback
        for (int j = 0; j < 6; j++) {
            target->q_init[j] = ((k & 1) && j == 4)
                                    ? 0.001
                                    : 0.35 * sin(0.4 * (j + 1) + 0.3 * k);
        }

        ik_solve_newton(target, res);

        int64_t vals[16];
        int n = 0;
        for (int j = 0; j < 6; j++) vals[n++] = qround(res->q_sol[j] * 1e7);
        vals[n++] = qround(res->final_loss * 1e8);
        vals[n++] = qround(res->pos_err * 1e8);
        vals[n++] = (int64_t)res->iters;
        vals[n++] = (int64_t)res->exn_fallbacks;
        vals[n++] = (int64_t)res->hess_fp;

        uint64_t h = XXH64(vals, (size_t)n * sizeof(int64_t), (uint64_t)(k + 1));
        acc_hash = glorp_fnv1a64_u64(acc_hash, h);
    }

    return acc_hash;
}

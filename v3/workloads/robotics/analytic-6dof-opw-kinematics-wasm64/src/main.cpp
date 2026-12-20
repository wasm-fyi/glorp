#include "opw.hpp"
#include "glorp_shim.h"
#include <math.h>

static const OpwParams ROBOT_MODELS[3] = {
    // 0: KUKA KR-6 R900 sixx-like OPW geometry
    {
        0.025, -0.035, 0.0, 0.400, 0.455, 0.420, 0.080,
        { 0.0, -M_PI * 0.5, 0.0, 0.0, 0.0, 0.0 },
        { -1, 1, 1, -1, 1, -1 },
        { -2.96, -3.10, -2.09, -3.20, -2.09, -3.14 },
        {  2.96,  1.20,  2.72,  3.20,  2.09,  3.14 }
    },
    // 1: ABB IRB-2400-like OPW geometry
    {
        0.100, -0.135, 0.0, 0.615, 0.705, 0.755, 0.085,
        { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 },
        { 1, 1, 1, 1, 1, 1 },
        { -3.14, -1.75, -1.13, -3.14, -2.09, -3.14 },
        {  3.14,  1.92,  2.27,  3.14,  2.09,  3.14 }
    },
    // 2: Lateral shoulder offset robot (b != 0)
    {
        0.085, -0.095, 0.065, 0.520, 0.560, 0.540, 0.090,
        { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 },
        { 1, 1, -1, 1, 1, 1 },
        { -3.14, -2.20, -2.40, -3.14, -2.20, -3.14 },
        {  3.14,  2.20,  2.40,  3.14,  2.20,  3.14 }
    }
};

static uint32_t verify_golden(uint64_t &h) {
    for (int m = 0; m < 3; m++) {
        const OpwParams &p = ROBOT_MODELS[m];
        const double q_test[6] = { 0.42, 0.35, -0.60, 0.85, 0.72, -1.15 };

        Mat4 T;
        forward_kinematics(p, q_test, T);

        OpwSolutions sols;
        inverse_kinematics(p, T, sols);
        if (sols.valid_count == 0) return 1 + static_cast<uint32_t>(m) * 10;

        bool matched_ref = false;
        for (int b = 0; b < 8; b++) {
            if (!sols.valid[b]) continue;
            Mat4 T_chk;
            forward_kinematics(p, sols.q[b], T_chk);
            double err = se3_frobenius_error(T, T_chk);
            if (err > 1e-7) return 2 + static_cast<uint32_t>(m) * 10;

            double q_diff = 0.0;
            for (int j = 0; j < 6; j++) {
                double d = fabs(sols.q[b][j] - q_test[j]);
                if (d > q_diff) q_diff = d;
            }
            if (q_diff < 1e-6) matched_ref = true;
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(b));
        }
        if (!matched_ref) return 3 + static_cast<uint32_t>(m) * 10;

        // Unreachable far target must produce 0 valid branches
        Mat4 T_far = T;
        T_far.m[3] = 5.0;
        T_far.m[7] = 5.0;
        T_far.m[11] = 5.0;
        OpwSolutions sols_far;
        inverse_kinematics(p, T_far, sols_far);
        if (sols_far.valid_count != 0) return 4 + static_cast<uint32_t>(m) * 10;
    }
    return 0;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();
    uint32_t err = verify_golden(h);
    if (err != 0) return 0xDEAD0000ULL | err;

    uint64_t rng = 0x4b72e19c83a5d021ULL;
    for (int m = 0; m < 3; m++) {
        const OpwParams &p = ROBOT_MODELS[m];
        double q_prev[6] = { 0.0, 0.25, -0.45, 0.0, 0.55, 0.0 };

        for (int iter = 0; iter < 160; iter++) {
            double q_gen[6];
            for (int j = 0; j < 6; j++) {
                double u = static_cast<double>(glorp_splitmix64(&rng) & 0xFFFFU) / 65535.0;
                double lo = p.q_min[j] * 0.72;
                double hi = p.q_max[j] * 0.72;
                q_gen[j] = lo + (hi - lo) * u;
            }
            // Keep wrist away from exact 0 singularity on most samples, test near-singularity every 16th
            if ((iter & 15) == 0) {
                q_gen[4] = 1e-4;
            } else if (fabs(q_gen[4]) < 0.08) {
                q_gen[4] = 0.25;
            }

            Mat4 T;
            forward_kinematics(p, q_gen, T);

            OpwSolutions sols;
            inverse_kinematics(p, T, sols);

            int best = select_nearest_solution(p, sols, q_prev);
            if (best < 0) return 0xDEAD1000ULL | static_cast<uint64_t>(iter);

            for (int b = 0; b < 8; b++) {
                if (!sols.valid[b]) continue;
                Mat4 T_chk;
                forward_kinematics(p, sols.q[b], T_chk);
                double fk_err = se3_frobenius_error(T, T_chk);
                if (fk_err > 1e-6) {
                    return 0xDEAD2000ULL | static_cast<uint64_t>(iter);
                }
            }

            uint64_t mask = 0;
            for (int b = 0; b < 8; b++) {
                if (sols.valid[b]) mask |= (1ULL << b);
            }
            h = glorp_fnv1a64_u64(h, mask);
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(best));
            for (int j = 0; j < 6; j++) {
                q_prev[j] = sols.q[best][j];
                h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<int64_t>(q_prev[j] * 65536.0)));
            }
        }
    }

    return h;
}

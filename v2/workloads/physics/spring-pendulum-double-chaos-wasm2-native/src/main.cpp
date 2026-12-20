#include "glorp_shim.h"
#include "pendulum.hpp"
#include <math.h>

static inline uint64_t quantize64(double v, double scale) {
    double x = v * scale;
    double r = (x >= 0.0) ? floor(x + 0.5) : ceil(x - 0.5);
    return (uint64_t)(int64_t)r;
}

static bool verify_kats(uint64_t& h) {
    // KAT 1: Chaotic double pendulum energy conservation over 1500 steps (t = 3.0s)
    NPendulum dp;
    double m2[2] = {1.2, 0.8};
    double l2[2] = {1.0, 0.85};
    double k2[2] = {0.4, 0.25};
    double eq2[2] = {0.0, 0.0};
    double th2[2] = {2.15, -1.35};
    double p2[2] = {0.3, -0.2};
    dp.init(2, m2, l2, k2, eq2, th2, p2, 9.81);

    double H0 = dp.hamiltonian();
    double max_rel_err = 0.0;
    for (int s = 0; s < 1500; s++) {
        dp.step_stormer_verlet(0.002);
        if ((s & 63) == 0) {
            double H = dp.hamiltonian();
            double rel = fabs(H - H0) / (fabs(H0) + 1.0);
            if (rel > max_rel_err) max_rel_err = rel;
        }
    }
    if (max_rel_err > 5e-4) return false;

    // KAT 2: Triple pendulum Lyapunov chaos sensitivity + energy conservation
    NPendulum tpA, tpB;
    double m3[3] = {1.0, 1.0, 1.0};
    double l3[3] = {1.0, 0.9, 0.8};
    double k3[3] = {0.15, 0.15, 0.15};
    double eq3[3] = {0.0, 0.0, 0.0};
    double th3a[3] = {2.4, 2.1, -1.8};
    double th3b[3] = {2.4 + 1e-5, 2.1, -1.8};
    double p3[3] = {0.0, 0.0, 0.0};
    tpA.init(3, m3, l3, k3, eq3, th3a, p3, 9.81);
    tpB.init(3, m3, l3, k3, eq3, th3b, p3, 9.81);

    double H3_0 = tpA.hamiltonian();
    for (int s = 0; s < 1500; s++) {
        tpA.step_stormer_verlet(0.002);
        tpB.step_stormer_verlet(0.002);
    }
    double H3_end = tpA.hamiltonian();
    if (fabs(H3_end - H3_0) / (fabs(H3_0) + 1.0) > 1e-3) return false;

    double sep = fabs(tpA.theta[2] - tpB.theta[2]);
    if (sep < 1e-4) return false; // Must show chaotic divergence from 1e-5 perturbation

    h = glorp_fnv1a64_u64(h, quantize64(dp.theta[0], 65536.0));
    h = glorp_fnv1a64_u64(h, quantize64(dp.theta[1], 65536.0));
    h = glorp_fnv1a64_u64(h, quantize64(sep, 65536.0));
    return true;
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();
    if (!verify_kats(h)) return 0xDEAD0001ULL;

    constexpr int NUM_SYSTEMS = 10;
    NPendulum sys[NUM_SYSTEMS];
    uint64_t rng = 0x9e3779b97f4a7c15ULL;

    for (int i = 0; i < NUM_SYSTEMS; i++) {
        int links = (i & 1) ? 3 : 2;
        double m[3], l[3], k[3], eq[3], th[3], p[3];
        for (int j = 0; j < links; j++) {
            double u1 = (double)(glorp_splitmix64(&rng) & 0xFFFF) / 65536.0;
            double u2 = (double)(glorp_splitmix64(&rng) & 0xFFFF) / 65536.0;
            m[j] = 0.6 + u1 * 1.1;
            l[j] = 0.65 + u2 * 0.7;
            k[j] = 0.1 + 0.15 * (double)((i + j) % 4);
            eq[j] = 0.12 * (double)(j - 1);
            th[j] = 1.6 + 0.35 * (double)j + 0.18 * (u1 - 0.5);
            p[j] = (u2 - 0.5) * 0.8;
        }
        sys[i].init(links, m, l, k, eq, th, p, 9.81);
    }

    for (int step = 0; step < 600; step++) {
        for (int i = 0; i < NUM_SYSTEMS; i++) {
            sys[i].step_stormer_verlet(0.0025);
        }
        if ((step % 50) == 49) {
            for (int i = 0; i < NUM_SYSTEMS; i++) {
                h = glorp_fnv1a64_u64(h, quantize64(sys[i].hamiltonian(), 65536.0));
                for (int j = 0; j < sys[i].n; j++) {
                    h = glorp_fnv1a64_u64(h, quantize64(sys[i].theta[j], 65536.0));
                    h = glorp_fnv1a64_u64(h, quantize64(sys[i].momentum[j], 65536.0));
                }
            }
        }
    }

    return h;
}

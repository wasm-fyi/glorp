#include "ukf.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

static inline double pseudo_gauss(uint64_t *rng, double sigma) {
    // Central-limit 4-uniform sum -> zero-mean unit variance approx
    double sum = 0.0;
    for (int i = 0; i < 4; i++) {
        uint64_t u = glorp_splitmix64(rng);
        sum += (double)(u & 0xFFFFFFULL) * (1.0 / 16777215.0) - 0.5;
    }
    return sum * sqrt(3.0) * sigma;
}

static inline uint64_t mix_quant(uint64_t h, double v, double scale) {
    double s = v * scale;
    if (s > 2e9) s = 2e9;
    if (s < -2e9) s = -2e9;
    int32_t q = (int32_t)(s >= 0.0 ? (s + 0.5) : (s - 0.5));
    return glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)q);
}

static uint64_t run_ukf_scenario(int scenario_id, uint64_t h) {
    const int STEPS = 320;
    const double dt = 0.05;

    Beacon beacons[3] = {
        { -12.0, -8.0 },
        {  28.0,  6.0 },
        {   4.0, 26.0 }
    };

    UKFEstimator *ukf = (UKFEstimator *)glorp_malloc(sizeof(UKFEstimator));
    ukf->init(0.12, 2.0, 0.0);

    Vec<STATE_N> gt;
    gt[0] = (scenario_id == 0) ? 0.0 : -4.0;
    gt[1] = (scenario_id == 0) ? 0.0 : 5.0;
    gt[2] = (scenario_id == 0) ? 0.35 : -0.6;
    gt[3] = 2.4;
    gt[4] = 0.32;
    gt[5] = 0.15;

    ukf->x = gt;
    ukf->x[0] += 0.25;
    ukf->x[1] -= 0.20;
    ukf->x[2] = wrap_angle(ukf->x[2] + 0.04);

    ukf->P.zero();
    ukf->P(0, 0) = 0.4;
    ukf->P(1, 1) = 0.4;
    ukf->P(2, 2) = 0.08;
    ukf->P(3, 3) = 0.3;
    ukf->P(4, 4) = 0.05;
    ukf->P(5, 5) = 0.2;

    ukf->Q.zero();
    ukf->Q(0, 0) = 0.002;
    ukf->Q(1, 1) = 0.002;
    ukf->Q(2, 2) = 0.0005;
    ukf->Q(3, 3) = 0.012;
    ukf->Q(4, 4) = 0.004;
    ukf->Q(5, 5) = 0.025;

    Mat<MEAS_RB, MEAS_RB> R_rb;
    R_rb.zero();
    for (int b = 0; b < 3; b++) {
        R_rb(2 * b, 2 * b) = 0.04;
        R_rb(2 * b + 1, 2 * b + 1) = 0.0012;
    }

    Mat<MEAS_OD, MEAS_OD> R_od;
    R_od.zero();
    R_od(0, 0) = 0.015;
    R_od(1, 1) = 0.0008;
    R_od(2, 2) = 0.02;

    uint64_t rng = 0xCAFEBABE12345678ULL ^ (uint64_t)(scenario_id * 1000003ULL);
    int32_t *traj_q = (int32_t *)glorp_malloc(sizeof(int32_t) * STEPS * 3);
    double sq_err_sum = 0.0;

    for (int step = 0; step < STEPS; step++) {
        double t = step * dt;
        // Smooth figure-8 / chicane maneuver driving ground truth
        if (scenario_id == 0) {
            gt[4] = 0.48 * sin(0.45 * t) + 0.12 * cos(0.22 * t);
            gt[5] = 0.35 * cos(0.35 * t);
        } else {
            gt[4] = 0.62 * cos(0.55 * t) - 0.18 * sin(0.9 * t);
            gt[5] = 0.42 * sin(0.40 * t);
        }
        gt = ctra_step(gt, dt);

        if (!ukf->predict_ctra(dt)) return 0xDEAD0001ULL;

        // Odometry + IMU update every step
        Vec<MEAS_OD> z_od;
        z_od[0] = gt[3] * cos(0.05 * gt[4]) + pseudo_gauss(&rng, 0.10);
        z_od[1] = gt[4] + pseudo_gauss(&rng, 0.025);
        z_od[2] = gt[5] + 0.04 * gt[3] * gt[4] + pseudo_gauss(&rng, 0.12);
        if (!ukf->update_odometry_imu(z_od, R_od)) return 0xDEAD0002ULL;

        // Range-bearing landmark update every 2nd step
        if ((step & 1) == 0) {
            Vec<MEAS_RB> z_rb;
            for (int b = 0; b < 3; b++) {
                double dx = beacons[b].x - gt[0];
                double dy = beacons[b].y - gt[1];
                z_rb[2 * b] = sqrt(dx * dx + dy * dy) + pseudo_gauss(&rng, 0.18);
                z_rb[2 * b + 1] = wrap_angle(atan2(dy, dx) - gt[2] + pseudo_gauss(&rng, 0.03));
            }
            if (!ukf->update_range_bearing(beacons, z_rb, R_rb)) return 0xDEAD0003ULL;
        }

        double ex = ukf->x[0] - gt[0];
        double ey = ukf->x[1] - gt[1];
        sq_err_sum += ex * ex + ey * ey;

        traj_q[step * 3 + 0] = (int32_t)(ukf->x[0] * 10000.0);
        traj_q[step * 3 + 1] = (int32_t)(ukf->x[1] * 10000.0);
        traj_q[step * 3 + 2] = (int32_t)(ukf->x[2] * 10000.0);

        if ((step & 15) == 0) {
            double trace = 0.0;
            for (int i = 0; i < STATE_N; i++) {
                if (ukf->P(i, i) <= 0.0 || isnan(ukf->P(i, i))) return 0xDEAD0004ULL;
                trace += ukf->P(i, i);
            }
            h = mix_quant(h, trace, 100000.0);
        }
    }

    double rmse = sqrt(sq_err_sum / (double)STEPS);
    if (rmse > 0.45 || isnan(rmse)) return 0xDEAD0005ULL;

    h = mix_quant(h, rmse, 100000.0);
    h ^= XXH64(traj_q, sizeof(int32_t) * STEPS * 3, 0x517CC1B727220A95ULL + (uint64_t)scenario_id);
    return h;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();
    for (int sc = 0; sc < 2; sc++) {
        uint64_t next = run_ukf_scenario(sc, h);
        if (next >= 0xDEAD0000ULL && next <= 0xDEAD0010ULL) return next;
        h = next;
    }
    return h;
}

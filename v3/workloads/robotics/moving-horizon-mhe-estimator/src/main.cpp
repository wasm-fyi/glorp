#include "mhe.hpp"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static uint64_t q64(double x) {
    if (isnan(x)) return 0xDEADBEEFULL;
    return static_cast<uint64_t>(static_cast<int64_t>(floor(x * 1e5 + 0.5)));
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    const int32_t TOTAL_STEPS = 44;
    const double dt = 0.025;
    const double mu_fric = 0.65;

    MheObs obs_stream[TOTAL_STEPS];
    double true_px[TOTAL_STEPS], true_pz[TOTAL_STEPS], true_dz[TOTAL_STEPS];

    /* Synthesize quadruped trotting gait + sudden payload contact disturbance at step 20 */
    uint64_t seed = 0x4D484553515001ULL;
    double px = 0.0, pz = 0.42, th = 0.0, vx = 0.8, vz = 0.0;
    for (int32_t t = 0; t < TOTAL_STEPS; t++) {
        int32_t stance = ((t / 6) % 2 == 0) ? 1 : 0;
        double dz = (t >= 20) ? -28.0 : 0.0; /* sudden ~2.85 kg payload drop */
        double fx = stance ? (4.5 * sin(0.25 * t)) : 0.0;
        double fz = stance ? (12.0 * 9.81 + 18.0 * cos(0.3 * t) - dz * 0.5) : 0.0;

        double ax = (fx - 0.15 * vx) / 12.0;
        double az = (fz + dz) / 12.0 - 9.81 - 0.05 * vz;
        px += vx * dt + 0.5 * ax * dt * dt;
        pz += vz * dt + 0.5 * az * dt * dt;
        if (pz < 0.25) pz = 0.25;
        vx += ax * dt;
        vz += az * dt;
        th = 0.06 * sin(0.4 * t);

        true_px[t] = px;
        true_pz[t] = pz;
        true_dz[t] = dz;

        uint64_t n1 = glorp_splitmix64(&seed);
        uint64_t n2 = glorp_splitmix64(&seed);
        double ep = (static_cast<int32_t>(n1 & 0xFFFF) - 32768) * 3.0e-7;
        double ev = (static_cast<int32_t>(n2 & 0xFFFF) - 32768) * 8.0e-7;

        obs_stream[t].z_px = px + ep;
        obs_stream[t].z_pz = pz - ep;
        obs_stream[t].z_vx = vx + ev;
        obs_stream[t].z_vz = vz - ev;
        obs_stream[t].z_acc_x = ax + 0.5 * ev;
        obs_stream[t].z_acc_z = az - 0.5 * ev;
        obs_stream[t].z_gyro = th + 0.1 * ep;
        obs_stream[t].in_stance = stance;
    }

    MheArrivalCost arrival;
    memset(&arrival, 0, sizeof(arrival));
    for (int32_t i = 0; i < MHE_NX; i++) arrival.Pi[i * MHE_NX + i] = 4.0;
    arrival.x_bar[0] = obs_stream[0].z_px;
    arrival.x_bar[1] = obs_stream[0].z_pz;
    arrival.x_bar[2] = obs_stream[0].z_gyro;
    arrival.x_bar[3] = obs_stream[0].z_vx;
    arrival.x_bar[4] = obs_stream[0].z_vz;
    arrival.x_bar[5] = 0.0;

    double w_win[MHE_NV];
    for (int32_t k = 0; k < MHE_WINDOW; k++) {
        w_win[k * MHE_NSTEP + 0] = obs_stream[k].z_px;
        w_win[k * MHE_NSTEP + 1] = obs_stream[k].z_pz;
        w_win[k * MHE_NSTEP + 2] = obs_stream[k].z_gyro;
        w_win[k * MHE_NSTEP + 3] = obs_stream[k].z_vx;
        w_win[k * MHE_NSTEP + 4] = obs_stream[k].z_vz;
        w_win[k * MHE_NSTEP + 5] = 0.0;
        w_win[k * MHE_NSTEP + 6] = 0.0;
        w_win[k * MHE_NSTEP + 7] = obs_stream[k].in_stance ? 12.0 * 9.81 : 0.0;
    }

    MheSolverStats stats;
    memset(&stats, 0, sizeof(stats));

    double err_sum = 0.0;
    int32_t num_windows = TOTAL_STEPS - MHE_WINDOW + 1;

    for (int32_t start = 0; start < num_windows; start++) {
        int32_t iters = 0, hits = 0;
        mhe_solve_window_sqp(&arrival, &obs_stream[start], dt, mu_fric, w_win, &iters, &hits);
        stats.total_sqp_iters += iters;
        stats.active_ineq_hits += hits;

        int32_t last_k = MHE_WINDOW - 1;
        double e_px = w_win[last_k * MHE_NSTEP + 0] - true_px[start + last_k];
        double e_pz = w_win[last_k * MHE_NSTEP + 1] - true_pz[start + last_k];
        err_sum += sqrt(e_px * e_px + e_pz * e_pz);
        stats.final_dist_est = w_win[last_k * MHE_NSTEP + 5];

        if (start + 1 < num_windows) {
            /* Build local 14x14 coupling block between node 0 and node 1 for Schur marginalization */
            constexpr int32_t TOT = MHE_NSTEP + MHE_NX;
            double H_sub[TOT * TOT];
            double g_sub[TOT];
            memset(H_sub, 0, sizeof(H_sub));
            memset(g_sub, 0, sizeof(g_sub));
            for (int32_t i = 0; i < MHE_NX; i++) {
                H_sub[i * TOT + i] = 8.0 + arrival.Pi[i * MHE_NX + i];
                H_sub[(MHE_NSTEP + i) * TOT + (MHE_NSTEP + i)] = 8.0;
                H_sub[i * TOT + (MHE_NSTEP + i)] = -4.0;
                H_sub[(MHE_NSTEP + i) * TOT + i] = -4.0;
                g_sub[i] = 0.5 * (w_win[i] - arrival.x_bar[i]);
            }
            H_sub[6 * TOT + 6] = 2.0;
            H_sub[7 * TOT + 7] = 2.0;
            mhe_marginalize_oldest(H_sub, g_sub, w_win, &arrival);
            stats.marginalizations++;

            /* Shift sliding window forward by 1 step */
            memmove(w_win, &w_win[MHE_NSTEP], static_cast<size_t>((MHE_WINDOW - 1) * MHE_NSTEP) * sizeof(double));
            int32_t next_t = start + MHE_WINDOW;
            w_win[last_k * MHE_NSTEP + 0] = obs_stream[next_t].z_px;
            w_win[last_k * MHE_NSTEP + 1] = obs_stream[next_t].z_pz;
            w_win[last_k * MHE_NSTEP + 2] = obs_stream[next_t].z_gyro;
            w_win[last_k * MHE_NSTEP + 3] = obs_stream[next_t].z_vx;
            w_win[last_k * MHE_NSTEP + 4] = obs_stream[next_t].z_vz;
            w_win[last_k * MHE_NSTEP + 5] = stats.final_dist_est;
            w_win[last_k * MHE_NSTEP + 6] = 0.0;
            w_win[last_k * MHE_NSTEP + 7] = obs_stream[next_t].in_stance ? 12.0 * 9.81 : 0.0;
        }
    }

    stats.total_pos_rmse = err_sum / static_cast<double>(num_windows);
    for (int32_t i = 0; i < MHE_NX; i++) stats.final_arrival_trace += arrival.Pi[i * MHE_NX + i];

    uint64_t w_hash = XXH64(w_win, sizeof(w_win), 0x4D484501ULL);
    uint64_t rec[8] = {
        w_hash,
        q64(stats.total_pos_rmse),
        q64(stats.final_dist_est),
        q64(stats.final_arrival_trace),
        q64(true_dz[TOTAL_STEPS - 1]),
        static_cast<uint64_t>(stats.total_sqp_iters),
        static_cast<uint64_t>(stats.active_ineq_hits),
        static_cast<uint64_t>(stats.marginalizations)
    };
    return XXH64(rec, sizeof(rec), 0x4D4845455354ULL);
}

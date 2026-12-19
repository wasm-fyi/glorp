#include "fastslam.h"
#include "glorp_shim.h"
#include <math.h>

#define PI_VAL 3.14159265358979323846

double wrap_angle(double a) {
    while (a > PI_VAL) a -= 2.0 * PI_VAL;
    while (a < -PI_VAL) a += 2.0 * PI_VAL;
    return a;
}

double sim_randn(uint64_t *rng) {
    double u1 = (double)((glorp_splitmix64(rng) >> 11) + 1ULL) * (1.0 / 9007199254740992.0);
    double u2 = (double)(glorp_splitmix64(rng) >> 11) * (1.0 / 9007199254740992.0);
    if (u1 < 1e-12) u1 = 1e-12;
    return sqrt(-2.0 * log(u1)) * cos(2.0 * PI_VAL * u2);
}

void build_slam_dataset(int run_id, SlamDataset *ds) {
    uint64_t rng = 0xFA5751A300ULL + (uint64_t)run_id * 0x9e3779b97f4a7c15ULL;

    /* Place 64 landmarks around a two-loop warehouse track */
    for (int i = 0; i < NUM_LANDMARKS; i++) {
        double ang = (2.0 * PI_VAL * (double)i) / (double)NUM_LANDMARKS;
        double rad = (i % 2 == 0) ? 7.8 : 4.2;
        double jitter_r = 0.65 * sim_randn(&rng);
        double jitter_a = 0.08 * sim_randn(&rng);
        ds->lm_true[i][0] = 6.0 * cos(ang * 0.5) + (rad + jitter_r) * cos(ang + jitter_a);
        ds->lm_true[i][1] = 4.0 * sin(ang) + (rad + jitter_r) * sin(ang + jitter_a);
    }

    ds->true_poses[0].x = 2.0;
    ds->true_poses[0].y = 0.0;
    ds->true_poses[0].theta = PI_VAL * 0.5;

    for (int t = 0; t < NUM_STEPS; t++) {
        double phase = (double)t / (double)NUM_STEPS;
        double v_true = 1.15 + 0.25 * sin(4.0 * PI_VAL * phase);
        double w_true = (run_id == 0)
            ? (0.42 + 0.28 * cos(2.0 * PI_VAL * phase))
            : (0.45 * sin(2.0 * PI_VAL * phase) + 0.35);
        double dt = 0.25;

        Pose2D prev = ds->true_poses[t];
        Pose2D next;
        next.theta = wrap_angle(prev.theta + w_true * dt);
        double mid_th = prev.theta + 0.5 * w_true * dt;
        next.x = prev.x + v_true * dt * cos(mid_th);
        next.y = prev.y + v_true * dt * sin(mid_th);
        ds->true_poses[t + 1] = next;

        /* Odometry commands corrupted with systematic + random drift */
        ds->cmds[t].v = v_true + 0.06 * sim_randn(&rng);
        ds->cmds[t].omega = w_true + 0.03 * sim_randn(&rng);
        ds->cmds[t].dt = dt;

        /* Observe up to MAX_OBS_PER_STEP nearest landmarks within 9.5m */
        int best_ids[MAX_OBS_PER_STEP];
        double best_d2[MAX_OBS_PER_STEP];
        for (int k = 0; k < MAX_OBS_PER_STEP; k++) {
            best_ids[k] = -1;
            best_d2[k] = 1e18;
        }

        for (int l = 0; l < NUM_LANDMARKS; l++) {
            double dx = ds->lm_true[l][0] - next.x;
            double dy = ds->lm_true[l][1] - next.y;
            double d2 = dx * dx + dy * dy;
            if (d2 > 9.5 * 9.5 || d2 < 0.09) continue;

            for (int k = 0; k < MAX_OBS_PER_STEP; k++) {
                if (d2 < best_d2[k]) {
                    for (int s = MAX_OBS_PER_STEP - 1; s > k; s--) {
                        best_d2[s] = best_d2[s - 1];
                        best_ids[s] = best_ids[s - 1];
                    }
                    best_d2[k] = d2;
                    best_ids[k] = l;
                    break;
                }
            }
        }

        int cnt = 0;
        for (int k = 0; k < MAX_OBS_PER_STEP; k++) {
            int id = best_ids[k];
            if (id < 0) break;
            double dx = ds->lm_true[id][0] - next.x;
            double dy = ds->lm_true[id][1] - next.y;
            double r_true = sqrt(dx * dx + dy * dy);
            double b_true = wrap_angle(atan2(dy, dx) - next.theta);
            ds->obs[t][cnt].lm_id = id;
            ds->obs[t][cnt].range = r_true + 0.08 * sim_randn(&rng);
            ds->obs[t][cnt].bearing = wrap_angle(b_true + 0.025 * sim_randn(&rng));
            cnt++;
        }
        ds->obs_count[t] = cnt;
    }
}

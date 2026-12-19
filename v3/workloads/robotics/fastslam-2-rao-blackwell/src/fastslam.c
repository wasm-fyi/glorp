#include "fastslam.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

uint64_t run_fastslam2_dataset(int run_id) {
    SlamDataset *ds = (SlamDataset *)glorp_calloc(1, sizeof(SlamDataset));
    build_slam_dataset(run_id, ds);

    gc_fastslam_reset(NUM_PARTICLES);
    Pose2D poses[NUM_PARTICLES];
    double log_w[NUM_PARTICLES];
    double weights[NUM_PARTICLES];

    for (int m = 0; m < NUM_PARTICLES; m++) {
        poses[m] = ds->true_poses[0];
        log_w[m] = 0.0;
        gc_particle_set_pose(m, poses[m].x, poses[m].y, poses[m].theta, 0.0);
    }

    uint64_t rng = 0x51A3BEEF00112233ULL ^ (uint64_t)run_id;
    uint64_t resample_count = 0;

    for (int t = 0; t < NUM_STEPS; t++) {
        double max_lw = -1e30;
        for (int m = 0; m < NUM_PARTICLES; m++) {
            double dlw = fastslam2_step_particle(
                &poses[m], m, &ds->cmds[t], ds->obs[t], ds->obs_count[t], &rng
            );
            log_w[m] += dlw;
            if (log_w[m] > max_lw) max_lw = log_w[m];
            gc_particle_set_pose(m, poses[m].x, poses[m].y, poses[m].theta, log_w[m]);
        }

        /* Normalize weights and compute effective sample size N_eff */
        double sum_w = 0.0;
        for (int m = 0; m < NUM_PARTICLES; m++) {
            double diff = log_w[m] - max_lw;
            if (diff < -60.0) diff = -60.0;
            weights[m] = exp(diff);
            sum_w += weights[m];
        }
        double sum_w2 = 0.0;
        for (int m = 0; m < NUM_PARTICLES; m++) {
            weights[m] /= sum_w;
            sum_w2 += weights[m] * weights[m];
        }
        double n_eff = 1.0 / (sum_w2 > 1e-12 ? sum_w2 : 1e-12);

        /* Systematic low-variance resampling when N_eff < 0.6 * M */
        if (n_eff < 0.6 * (double)NUM_PARTICLES) {
            int32_t indices[NUM_PARTICLES];
            double r = (double)(glorp_splitmix64(&rng) >> 11) * (1.0 / 9007199254740992.0);
            r /= (double)NUM_PARTICLES;
            double c = weights[0];
            int i = 0;
            for (int m = 0; m < NUM_PARTICLES; m++) {
                double u = r + (double)m / (double)NUM_PARTICLES;
                while (u > c && i < NUM_PARTICLES - 1) {
                    i++;
                    c += weights[i];
                }
                indices[m] = i;
            }

            Pose2D next_poses[NUM_PARTICLES];
            for (int m = 0; m < NUM_PARTICLES; m++) {
                next_poses[m] = poses[indices[m]];
                log_w[m] = 0.0;
            }
            for (int m = 0; m < NUM_PARTICLES; m++) poses[m] = next_poses[m];
            gc_fastslam_resample(indices, NUM_PARTICLES);
            resample_count++;
        }
    }

    int best_pid = 0;
    for (int m = 1; m < NUM_PARTICLES; m++) {
        if (log_w[m] > log_w[best_pid]) best_pid = m;
    }

    /* Evaluate landmark RMSE of best particle against true landmarks */
    double err_sum = 0.0;
    int matched = 0;
    for (int id = 0; id < NUM_LANDMARKS; id++) {
        LandmarkEkf lm;
        if (gc_landmark_get(best_pid, id, &lm)) {
            double dx = lm.x - ds->lm_true[id][0];
            double dy = lm.y - ds->lm_true[id][1];
            err_sum += dx * dx + dy * dy;
            matched++;
        }
    }
    double rmse = matched > 0 ? sqrt(err_sum / (double)matched) : 999.0;

    int64_t qx = (int64_t)(poses[best_pid].x * 1000.0);
    int64_t qy = (int64_t)(poses[best_pid].y * 1000.0);
    int64_t qrmse = (int64_t)(rmse * 1000.0);
    uint64_t summary[5] = {
        (uint64_t)qx, (uint64_t)qy, (uint64_t)qrmse, (uint64_t)matched, resample_count
    };
    uint64_t h_c = XXH64(summary, sizeof(summary), 0xFA5702ULL ^ (uint64_t)run_id);
    uint64_t h_gc = gc_fastslam_digest(best_pid);

    glorp_free(ds);
    return glorp_fnv1a64_u64(h_c, h_gc);
}

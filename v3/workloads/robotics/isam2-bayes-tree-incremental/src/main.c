#include "isam2.h"
#include "glorp_shim.h"

#define XXH_INLINE_ALL
#define XXH_NO_XXH3
#include "xxhash.h"

static double rng_u01(uint64_t *st) {
    uint64_t r = glorp_splitmix64(st);
    return (double)(r >> 11) * (1.0 / 9007199254740992.0);
}

static double rng_normal(uint64_t *st) {
    double u1 = rng_u01(st);
    double u2 = rng_u01(st);
    if (u1 < 1e-12) u1 = 1e-12;
    return sqrt(-2.0 * log(u1)) * cos(6.28318530717958647692 * u2);
}

static uint64_t run_isam2_mission(int32_t mission_id) {
    glorp_heap_reset();

    ISAM2Solver *solver = (ISAM2Solver *)glorp_malloc(sizeof(ISAM2Solver));
    if (!solver) return 0ULL;
    isam2_init(solver);

    uint64_t rng = 0x15A2BA7E00000007ULL ^ ((uint64_t)mission_id * 0x9E3779B97F4A7C15ULL);

    /* 1. Synthesize ground-truth 2D multi-loop robot trajectory (56 poses) & 28 landmarks */
    const int32_t n_poses = 56;
    const int32_t n_lms = 28;
    double gt_pose[56][3];
    double gt_lm[28][2];

    for (int32_t t = 0; t < n_poses; t++) {
        double phase = (double)t / 28.0 * 6.28318530717958647692;
        if (mission_id == 0) {
            /* Figure-8 dual-loop warehouse corridor */
            double x = 8.0 * sin(phase);
            double y = 4.2 * sin(2.0 * phase);
            double dx = 8.0 * cos(phase);
            double dy = 8.4 * cos(2.0 * phase);
            gt_pose[t][0] = x;
            gt_pose[t][1] = y;
            gt_pose[t][2] = atan2(dy, dx);
        } else {
            /* Concentric oval patrol returning to origin */
            double rad = 6.5 + 1.4 * cos(2.0 * phase);
            double x = rad * cos(phase);
            double y = (rad * 0.72) * sin(phase);
            double x2 = (6.5 + 1.4 * cos(2.0 * (phase + 0.05))) * cos(phase + 0.05);
            double y2 = ((6.5 + 1.4 * cos(2.0 * (phase + 0.05))) * 0.72) * sin(phase + 0.05);
            gt_pose[t][0] = x;
            gt_pose[t][1] = y;
            gt_pose[t][2] = atan2(y2 - y, x2 - x);
        }
    }

    for (int32_t l = 0; l < n_lms; l++) {
        double a = (double)l * (6.28318530717958647692 / (double)n_lms);
        double r = (l % 2 == 0) ? 4.8 : 9.4;
        gt_lm[l][0] = r * cos(a) + (rng_u01(&rng) - 0.5) * 1.2;
        gt_lm[l][1] = r * 0.62 * sin(a) + (rng_u01(&rng) - 0.5) * 1.0;
    }

    int32_t pose_vid[56];
    int32_t lm_vid[28];
    for (int32_t l = 0; l < n_lms; l++) lm_vid[l] = -1;

    /* 2. Step 0: Anchor initial pose 0 */
    pose_vid[0] = isam2_add_var(solver, VAR_POSE2, gt_pose[0]);
    const double prior_sig[3] = { 0.02, 0.02, 0.01 };
    int32_t f0 = isam2_add_prior(solver, pose_vid[0], gt_pose[0], prior_sig);
    isam2_update(solver, &f0, 1, &pose_vid[0], 1);

    /* 3. Incremental real-time SLAM loop: timestep t = 1 .. n_poses-1 */
    const double odom_sig[3] = { 0.08, 0.08, 0.03 };
    const double loop_sig[3] = { 0.05, 0.05, 0.02 };

    for (int32_t t = 1; t < n_poses; t++) {
        int32_t new_facs[16];
        int32_t n_nf = 0;
        int32_t new_vars[8];
        int32_t n_nv = 0;

        /* Compute noisy odometry measurement from pose t-1 to pose t */
        double c0 = cos(gt_pose[t - 1][2]);
        double s0 = sin(gt_pose[t - 1][2]);
        double dx = gt_pose[t][0] - gt_pose[t - 1][0];
        double dy = gt_pose[t][1] - gt_pose[t - 1][1];
        double odom[3];
        odom[0] =  c0 * dx + s0 * dy + rng_normal(&rng) * 0.055;
        odom[1] = -s0 * dx + c0 * dy + rng_normal(&rng) * 0.055;
        odom[2] = wrap_pi(gt_pose[t][2] - gt_pose[t - 1][2] + rng_normal(&rng) * 0.022);

        /* Propagate dead-reckoning initial estimate for new pose from current estimate of pose t-1 */
        const SlamVar *prev = &solver->vars[pose_vid[t - 1]];
        double px = prev->theta[0] + solver->delta[prev->scalar_off + 0];
        double py = prev->theta[1] + solver->delta[prev->scalar_off + 1];
        double pt = wrap_pi(prev->theta[2] + solver->delta[prev->scalar_off + 2]);
        double cp = cos(pt), sp = sin(pt);
        double init_p[3];
        init_p[0] = px + cp * odom[0] - sp * odom[1];
        init_p[1] = py + sp * odom[0] + cp * odom[1];
        init_p[2] = wrap_pi(pt + odom[2]);

        pose_vid[t] = isam2_add_var(solver, VAR_POSE2, init_p);
        new_vars[n_nv++] = pose_vid[t];
        new_facs[n_nf++] = isam2_add_between(solver, pose_vid[t - 1], pose_vid[t], odom, odom_sig, 3.0);

        /* Observe up to 2 nearby landmarks within 4.6m sensor range */
        int32_t obs_added = 0;
        double ct = cos(gt_pose[t][2]);
        double st = sin(gt_pose[t][2]);
        for (int32_t l = 0; l < n_lms && obs_added < 2 && n_nf < 14; l++) {
            double ldx = gt_lm[l][0] - gt_pose[t][0];
            double ldy = gt_lm[l][1] - gt_pose[t][1];
            double dist2 = ldx * ldx + ldy * ldy;
            if (dist2 > 4.6 * 4.6) continue;

            double mx =  ct * ldx + st * ldy + rng_normal(&rng) * 0.05;
            double my = -st * ldx + ct * ldy + rng_normal(&rng) * 0.05;

            if (lm_vid[l] < 0) {
                /* Initialize new landmark in global frame from current pose estimate */
                double ci = cos(init_p[2]), si = sin(init_p[2]);
                double init_l[3] = {
                    init_p[0] + ci * mx - si * my,
                    init_p[1] + si * mx + ci * my,
                    0.0
                };
                lm_vid[l] = isam2_add_var(solver, VAR_LANDMARK2, init_l);
                new_vars[n_nv++] = lm_vid[l];
            }
            new_facs[n_nf++] = isam2_add_landmark_obs(solver, pose_vid[t], lm_vid[l], mx, my, 0.08, 2.5);
            obs_added++;
        }

        /* Real-time loop closure detection whenever robot revisits within 1.8m of an older pose */
        if (t >= 20 && (t % 4 == 0) && n_nf < 15) {
            for (int32_t old_t = 0; old_t < t - 16; old_t++) {
                double ldx = gt_pose[t][0] - gt_pose[old_t][0];
                double ldy = gt_pose[t][1] - gt_pose[old_t][1];
                if (ldx * ldx + ldy * ldy < 2.2 * 2.2) {
                    double co = cos(gt_pose[old_t][2]);
                    double so = sin(gt_pose[old_t][2]);
                    double lc[3];
                    lc[0] =  co * ldx + so * ldy + rng_normal(&rng) * 0.03;
                    lc[1] = -so * ldx + co * ldy + rng_normal(&rng) * 0.03;
                    lc[2] = wrap_pi(gt_pose[t][2] - gt_pose[old_t][2] + rng_normal(&rng) * 0.012);
                    new_facs[n_nf++] = isam2_add_between(solver, pose_vid[old_t], pose_vid[t], lc, loop_sig, 3.0);
                    break;
                }
            }
        }

        /* Execute incremental iSAM2 Bayes-Tree update */
        isam2_update(solver, new_facs, n_nf, new_vars, n_nv);
    }

    /* Final fluid relinearization polish pass */
    solver->beta_relin = 0.01;
    solver->relin_skip = 1;
    isam2_update(solver, NULL, 0, NULL, 0);

    /* Hash final trajectory, landmark map, residual energy, and GC Bayes-Tree digest */
    int64_t summary[320];
    int32_t sc = 0;
    double final_err = slam_total_error(solver);
    summary[sc++] = (int64_t)floor(final_err * 1000.0 + 0.5);
    summary[sc++] = (int64_t)solver->total_relin_vars;
    summary[sc++] = (int64_t)solver->total_affected_vars;

    for (int32_t vid = 0; vid < solver->var_count && sc + 3 < 320; vid++) {
        const SlamVar *v = &solver->vars[vid];
        for (int d = 0; d < v->dof; d++) {
            double est = v->theta[d] + solver->delta[v->scalar_off + d];
            if (v->kind == VAR_POSE2 && d == 2) est = wrap_pi(est);
            summary[sc++] = (int64_t)floor(est * 10000.0 + 0.5);
        }
    }

    uint64_t h_c = XXH64(summary, (size_t)sc * sizeof(int64_t), 0x15A20000ULL + (uint64_t)mission_id);
    uint64_t h_gc = gc_bt_digest();

    uint64_t out = glorp_fnv1a64_init();
    out = glorp_fnv1a64_u64(out, h_c);
    out = glorp_fnv1a64_u64(out, h_gc);
    return out;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    uint64_t digest = glorp_fnv1a64_init();
    for (int32_t m = 0; m < 2; m++) {
        uint64_t h = run_isam2_mission(m);
        digest = glorp_fnv1a64_u64(digest, h);
    }
    return digest;
}

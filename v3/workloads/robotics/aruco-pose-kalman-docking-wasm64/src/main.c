#include "glorp_shim.h"
#include "linalg.h"
#include "homography.h"
#include "kalman.h"
#include "ibvs.h"
#include <math.h>

static void step_marker_in_camera_frame(double R[9], double t[3], const double cam_twist[6], double dt) {
    // Camera moves with body twist (v, w) over dt -> marker point p_cam updates by:
    // p_dot = -v - w x p_cam, R_dot = -[w]_x R
    double d_rot[3] = { -cam_twist[3] * dt, -cam_twist[4] * dt, -cam_twist[5] * dt };
    double dR[9], R_new[9];
    rodrigues_to_rot(d_rot, dR);
    mat_mul(dR, R, R_new, 3, 3, 3);
    for (int i = 0; i < 9; i++) R[i] = R_new[i];
    orthonormalize_so3(R);

    double t_rot[3] = {
        dR[0] * t[0] + dR[1] * t[1] + dR[2] * t[2],
        dR[3] * t[0] + dR[4] * t[1] + dR[5] * t[2],
        dR[6] * t[0] + dR[7] * t[1] + dR[8] * t[2],
    };
    t[0] = t_rot[0] - cam_twist[0] * dt;
    t[1] = t_rot[1] - cam_twist[1] * dt;
    t[2] = t_rot[2] - cam_twist[2] * dt;
}

static uint32_t verify_golden(const CameraIntrinsics *cam, const double uv_goal[8]) {
    // 1. Homography + PnP round-trip accuracy check
    double r_true[3] = { 0.14, -0.19, 0.28 };
    double R_true[9];
    rodrigues_to_rot(r_true, R_true);
    double t_true[3] = { 0.22, -0.15, 1.45 };

    double uv[8];
    project_tag_corners(cam, R_true, t_true, uv);

    TagPose est;
    if (!estimate_tag_pose_homography_pnp(cam, uv, &est)) return 1;
    if (est.reproj_rmse_px > 1e-4) return 2;

    double pos_err = sqrt(
        (est.t[0] - t_true[0]) * (est.t[0] - t_true[0]) +
        (est.t[1] - t_true[1]) * (est.t[1] - t_true[1]) +
        (est.t[2] - t_true[2]) * (est.t[2] - t_true[2])
    );
    if (pos_err > 5e-4) return 3;

    // 2. Zero IBVS error at goal pose yields zero velocity twist
    double depths[4] = { 0.35, 0.35, 0.35, 0.35 };
    double twist[6];
    compute_ibvs_twist(cam, uv_goal, uv_goal, depths, 1.5, twist);
    double twist_norm = 0.0;
    for (int i = 0; i < 6; i++) twist_norm += twist[i] * twist[i];
    if (twist_norm > 1e-16) return 4;

    return 0;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    CameraIntrinsics cam = { 540.0, 540.0, 320.0, 240.0, 0.10 };

    // Desired docking pose: marker centered directly ahead at Z = 0.35 m
    double R_goal[9] = { 1, 0, 0, 0, 1, 0, 0, 0, 1 };
    double t_goal[3] = { 0.0, 0.0, 0.35 };
    double uv_goal[8];
    project_tag_corners(&cam, R_goal, t_goal, uv_goal);

    uint64_t h = glorp_fnv1a64_init();
    uint32_t g_err = verify_golden(&cam, uv_goal);
    if (g_err != 0) return 0xDEAD0000ULL | g_err;

    const double init_poses[6][6] = {
        {  0.32, -0.18, 1.60,  0.10, -0.16,  0.35 },
        { -0.45,  0.22, 1.85, -0.14,  0.18, -0.42 },
        {  0.18,  0.30, 1.35,  0.18,  0.12,  0.25 },
        { -0.25, -0.28, 2.10, -0.10, -0.22,  0.55 },
        {  0.40,  0.12, 1.45,  0.08, -0.15, -0.30 },
        { -0.15,  0.08, 1.25, -0.16,  0.09,  0.18 },
    };

    uint64_t rng = 0x8d41f3c2a7b09e15ULL;
    const double dt = 0.025; // 40 Hz visual servoing control loop

    for (int traj = 0; traj < 6; traj++) {
        double t_true[3] = { init_poses[traj][0], init_poses[traj][1], init_poses[traj][2] };
        double r_init[3] = { init_poses[traj][3], init_poses[traj][4], init_poses[traj][5] };
        double R_true[9];
        rodrigues_to_rot(r_init, R_true);

        PoseKalman12 kf;
        double init_meas[6] = { t_true[0], t_true[1], t_true[2], r_init[0], r_init[1], r_init[2] };
        kalman_init(&kf, init_meas);

        for (int step = 0; step < 200; step++) {
            kalman_predict(&kf, dt);

            // Simulate temporary 5-frame partial tag occlusion (frames 32..36)
            bool occluded = (step >= 32 && step <= 36);
            double uv_obs[8];

            if (!occluded) {
                project_tag_corners(&cam, R_true, t_true, uv_obs);
                for (int k = 0; k < 8; k++) {
                    int32_t j = (int32_t)(glorp_splitmix64(&rng) & 0x3FF) - 512;
                    uv_obs[k] += (double)j * 0.0008; // +/- 0.4 px deterministic detector noise
                }

                TagPose pose_est;
                if (estimate_tag_pose_homography_pnp(&cam, uv_obs, &pose_est)) {
                    double r_est[3];
                    rot_to_rodrigues(pose_est.R, r_est);
                    double meas6[6] = {
                        pose_est.t[0], pose_est.t[1], pose_est.t[2],
                        r_est[0], r_est[1], r_est[2]
                    };
                    kalman_update(&kf, meas6);
                    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(pose_est.reproj_rmse_px * 65536.0));
                }
            }

            // Reconstruct smoothed corners from Kalman state for IBVS control
            double R_kf[9];
            rodrigues_to_rot(&kf.x[3], R_kf);
            double uv_kf[8];
            project_tag_corners(&cam, R_kf, &kf.x[0], uv_kf);

            double depths[4];
            double tag_h = cam.tag_half;
            double cxy[4][2] = { { -tag_h, -tag_h }, { tag_h, -tag_h }, { tag_h, tag_h }, { -tag_h, tag_h } };
            for (int c = 0; c < 4; c++) {
                depths[c] = R_kf[6] * cxy[c][0] + R_kf[7] * cxy[c][1] + kf.x[2];
            }

            double twist[6];
            compute_ibvs_twist(&cam, uv_kf, uv_goal, depths, 1.85, twist);
            step_marker_in_camera_frame(R_true, t_true, twist, dt);

            for (int i = 0; i < 6; i++) {
                h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(kf.x[i] * 65536.0));
                h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(twist[i] * 65536.0));
            }
        }

        // Verify robot successfully docked near Z = 0.35m, X = 0, Y = 0
        double dock_err = sqrt(
            t_true[0] * t_true[0] +
            t_true[1] * t_true[1] +
            (t_true[2] - 0.35) * (t_true[2] - 0.35)
        );
        if (dock_err > 0.03) return 0xDEAD2000ULL | (uint64_t)traj;
    }

    return h;
}

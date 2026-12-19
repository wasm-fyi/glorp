#include "loam_types.h"
#include "lidar_sim.h"
#include "curvature.h"
#include "kdtree64.h"
#include "odom_solver.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

/* Freestanding wasm64 compiler-rt 128-bit multiply used by LLVM overflow checks */
__uint128_t __multi3(__uint128_t a, __uint128_t b) {
    uint64_t a_lo = (uint64_t)a, a_hi = (uint64_t)(a >> 64);
    uint64_t b_lo = (uint64_t)b, b_hi = (uint64_t)(b >> 64);
    uint64_t a0 = (uint32_t)a_lo, a1 = a_lo >> 32;
    uint64_t b0 = (uint32_t)b_lo, b1 = b_lo >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    uint64_t mid = (p00 >> 32) + (uint32_t)p01 + (uint32_t)p10;
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32)
                + a_lo * b_hi + a_hi * b_lo;
    return ((__uint128_t)hi << 64) | lo;
}

static void alloc_features(LoamFeatures *f) {
    f->corner_sharp = (LidarPoint *)glorp_malloc(LOAM_MAX_SCAN_PTS * sizeof(LidarPoint));
    f->corner_less  = (LidarPoint *)glorp_malloc(LOAM_MAX_SCAN_PTS * sizeof(LidarPoint));
    f->surf_flat    = (LidarPoint *)glorp_malloc(LOAM_MAX_SCAN_PTS * sizeof(LidarPoint));
    f->surf_less    = (LidarPoint *)glorp_malloc(LOAM_MAX_SCAN_PTS * sizeof(LidarPoint));
    f->num_corner_sharp = 0;
    f->num_corner_less = 0;
    f->num_surf_flat = 0;
    f->num_surf_less = 0;
}

static void free_features(LoamFeatures *f) {
    glorp_free(f->corner_sharp);
    glorp_free(f->corner_less);
    glorp_free(f->surf_flat);
    glorp_free(f->surf_less);
}

static inline int64_t quantize_1e4(double v) {
    return (int64_t)floor(v * 10000.0 + 0.5);
}

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    LidarWorld world;
    lidar_world_init(&world);

    LidarScan scan;
    scan.pts = (LidarPoint *)glorp_malloc(LOAM_MAX_SCAN_PTS * sizeof(LidarPoint));

    LoamFeatures feat_buf[2];
    alloc_features(&feat_buf[0]);
    alloc_features(&feat_buf[1]);

    LoamSubmap submap;
    submap_init(&submap, 0.25f, 0.40f);

    SE3Pose world_pose;
    lidar_ground_truth_pose(0.0, &world_pose);

    SE3Pose rel_guess;
    se3_identity(&rel_guess);

    uint64_t rng = 0x5A17C0DE4C4F414DULL;
    const double dt_frame = 0.20; /* 5 Hz spinning scan sweep */

    int64_t digest_buf[LOAM_NUM_FRAMES * 12 + 16];
    int32_t digest_len = 0;

    KDTree64 prev_corner_kd = {0};
    KDTree64 prev_surf_kd = {0};

    double total_ate = 0.0;
    int64_t total_corrs = 0;

    for (int32_t frame = 0; frame < LOAM_NUM_FRAMES; frame++) {
        int cur_slot = frame & 1;
        int prev_slot = (frame - 1) & 1;

        lidar_simulate_sweep(&world, frame, dt_frame, &rng, &scan);
        loam_extract_features(&scan, &feat_buf[cur_slot]);

        OdomFrameStats st;
        memset(&st, 0, sizeof(st));

        if (frame > 0) {
            /* 1. Scan-to-scan LOAM odometry (uses constant-velocity prior rel_guess) */
            SE3Pose rel_est = rel_guess;
            loam_scan_to_scan_odom(&feat_buf[cur_slot], &feat_buf[prev_slot],
                                   &prev_corner_kd, &prev_surf_kd,
                                   &rel_est, &st);

            SE3Pose predicted_world;
            se3_compose(&predicted_world, &world_pose, &rel_est);

            /* 2. Scan-to-map registration against Memory64 voxel submap */
            submap_materialize(&submap);
            KDTree64 map_corner_kd, map_surf_kd;
            kdtree64_build(&map_corner_kd, submap.corner_pts, submap.num_corner_pts);
            kdtree64_build(&map_surf_kd, submap.surf_pts, submap.num_surf_pts);

            loam_scan_to_map_refine(&feat_buf[cur_slot], &submap,
                                    &map_corner_kd, &map_surf_kd,
                                    &predicted_world, &st);

            kdtree64_free(&map_corner_kd);
            kdtree64_free(&map_surf_kd);

            /* Update relative motion prior from refined world delta */
            SE3Pose prev_inv;
            se3_inverse(&prev_inv, &world_pose);
            se3_compose(&rel_guess, &prev_inv, &predicted_world);
            world_pose = predicted_world;
        }

        /* Insert registered frame into Memory64 voxel submap */
        submap_insert_features(&submap, &world_pose, &feat_buf[cur_slot]);

        /* Rebuild previous-scan KD-trees for next sweep */
        kdtree64_free(&prev_corner_kd);
        kdtree64_free(&prev_surf_kd);
        kdtree64_build(&prev_corner_kd, feat_buf[cur_slot].corner_less, feat_buf[cur_slot].num_corner_less);
        kdtree64_build(&prev_surf_kd, feat_buf[cur_slot].surf_less, feat_buf[cur_slot].num_surf_less);

        /* Compute translation error against ground truth */
        SE3Pose gt;
        lidar_ground_truth_pose((double)frame * dt_frame, &gt);
        double ex = world_pose.t[0] - gt.t[0];
        double ey = world_pose.t[1] - gt.t[1];
        double ez = world_pose.t[2] - gt.t[2];
        double ate = sqrt(ex * ex + ey * ey + ez * ez);
        total_ate += ate;
        total_corrs += (int64_t)(st.edge_corrs + st.surf_corrs + st.map_edge_corrs + st.map_surf_corrs);

        double xi_w[6];
        se3_to_twist(&world_pose, xi_w);
        digest_buf[digest_len++] = quantize_1e4(world_pose.t[0]);
        digest_buf[digest_len++] = quantize_1e4(world_pose.t[1]);
        digest_buf[digest_len++] = quantize_1e4(world_pose.t[2]);
        digest_buf[digest_len++] = quantize_1e4(xi_w[0]);
        digest_buf[digest_len++] = quantize_1e4(xi_w[1]);
        digest_buf[digest_len++] = quantize_1e4(xi_w[2]);
        digest_buf[digest_len++] = (int64_t)feat_buf[cur_slot].num_corner_sharp;
        digest_buf[digest_len++] = (int64_t)feat_buf[cur_slot].num_surf_flat;
        digest_buf[digest_len++] = (int64_t)st.edge_corrs;
        digest_buf[digest_len++] = (int64_t)st.surf_corrs;
        digest_buf[digest_len++] = (int64_t)st.map_edge_corrs;
        digest_buf[digest_len++] = (int64_t)st.map_surf_corrs;
    }

    submap_materialize(&submap);
    digest_buf[digest_len++] = (int64_t)submap.num_corner_pts;
    digest_buf[digest_len++] = (int64_t)submap.num_surf_pts;
    digest_buf[digest_len++] = total_corrs;
    digest_buf[digest_len++] = quantize_1e4(total_ate);

    uint64_t hash = XXH64(digest_buf, (size_t)digest_len * sizeof(int64_t), 0x4C4F414D36345633ULL);

    kdtree64_free(&prev_corner_kd);
    kdtree64_free(&prev_surf_kd);
    submap_free(&submap);
    free_features(&feat_buf[0]);
    free_features(&feat_buf[1]);
    glorp_free(scan.pts);

    return hash;
}

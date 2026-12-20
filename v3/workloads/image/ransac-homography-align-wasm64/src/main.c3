module main;

import types;
import dlt;
import ransac;
import warp;

types::MatchPair[types::NUM_MATCHES] g_pairs;
types::Vec4f[types::N_PIX] g_src_rgba;
char[types::N_PIX * 4] g_warped_est;
char[types::N_PIX * 4] g_warped_gt;

fn ulong benchmark() @export("benchmark") {
    ulong h = types::fnv1a64_init();
    warp::synthesize_source_image(&g_src_rgba[0]);

    for (uint scene = 0; scene < 2; scene++) {
        types::Mat3 gt_h;
        ransac::generate_correspondences(scene, &gt_h, &g_pairs[0]);

        ransac::RansacResult res;
        if (!ransac::estimate_homography_ransac(scene, &g_pairs[0], types::NUM_MATCHES, 2.5f, &res)) {
            return 0xDEAD0001 + (ulong)scene;
        }

        // Expect recovery of >= 100 out of 116 true inliers
        if (res.inlier_count < 100) {
            return 0xDEAD0010 + (ulong)scene;
        }

        if (!warp::warp_perspective_bilinear(&g_src_rgba[0], &res.h, &g_warped_est[0])) {
            return 0xDEAD0020 + (ulong)scene;
        }
        if (!warp::warp_perspective_bilinear(&g_src_rgba[0], &gt_h, &g_warped_gt[0])) {
            return 0xDEAD0030 + (ulong)scene;
        }

        // Verify photometric alignment accuracy against ground-truth warp
        ulong abs_diff_sum = 0;
        for (uint i = 0; i < types::N_PIX * 4; i++) {
            int d = (int)g_warped_est[i] - (int)g_warped_gt[i];
            if (d < 0) d = -d;
            abs_diff_sum += (ulong)d;
        }
        // Mean pixel difference across RGB must be small (< 8 out of 255)
        if (abs_diff_sum > (ulong)(types::N_PIX * 4 * 8)) {
            return 0xDEAD0040 + (ulong)scene;
        }

        h = types::fnv1a64_u64(h, (ulong)res.inlier_count);
        h = types::fnv1a64_u64(h, abs_diff_sum);
        h = types::fnv1a64_bytes(h, &g_warped_est[0], types::N_PIX * 4);
    }

    return h;
}

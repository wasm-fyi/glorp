module corpus;

import math_rng;

/// Generates 2D non-convex concentric rings + interleaved crescent moons + outliers (640 points).
fn uint gen_rings_and_moons(float* pts, ulong seed) {
    math_rng::SplitMix64 rng;
    rng.state = seed;
    uint idx = 0;

    // Ring 1 (r = 1.0, 150 pts)
    for (uint i = 0; i < 150; i++) {
        double theta = math_rng::TWO_PI * ((double)i / 150.0) + 0.03 * rng.next_normal();
        double r = 1.0 + 0.055 * rng.next_normal();
        pts[idx * 2 + 0] = (float)(r * math_rng::dcos(theta));
        pts[idx * 2 + 1] = (float)(r * math_rng::dsin(theta));
        idx++;
    }

    // Ring 2 (r = 3.0, 190 pts)
    for (uint i = 0; i < 190; i++) {
        double theta = math_rng::TWO_PI * ((double)i / 190.0) + 0.02 * rng.next_normal();
        double r = 3.0 + 0.065 * rng.next_normal();
        pts[idx * 2 + 0] = (float)(r * math_rng::dcos(theta));
        pts[idx * 2 + 1] = (float)(r * math_rng::dsin(theta));
        idx++;
    }

    // Moon A (shifted to x=+7.5, y=0.0, 130 pts)
    for (uint i = 0; i < 130; i++) {
        double theta = math_rng::PI * ((double)i / 129.0);
        double x = 7.5 + 1.5 * math_rng::dcos(theta) + 0.05 * rng.next_normal();
        double y = 1.5 * math_rng::dsin(theta) + 0.05 * rng.next_normal();
        pts[idx * 2 + 0] = (float)x;
        pts[idx * 2 + 1] = (float)y;
        idx++;
    }

    // Moon B (interleaved, shifted, 130 pts)
    for (uint i = 0; i < 130; i++) {
        double theta = math_rng::PI * ((double)i / 129.0);
        double x = 9.0 - 1.5 * math_rng::dcos(theta) + 0.05 * rng.next_normal();
        double y = 0.35 - 1.5 * math_rng::dsin(theta) + 0.05 * rng.next_normal();
        pts[idx * 2 + 0] = (float)x;
        pts[idx * 2 + 1] = (float)y;
        idx++;
    }

    // Scattered far outliers (40 pts)
    for (uint i = 0; i < 40; i++) {
        double x = -7.0 + 22.0 * rng.next_uniform();
        double y = 5.5 + 4.0 * rng.next_uniform();
        if ((i & 1) == 1) y = -y;
        pts[idx * 2 + 0] = (float)x;
        pts[idx * 2 + 1] = (float)y;
        idx++;
    }

    return idx;
}

/// Generates 4D anisotropic Gaussian clusters + uniform background noise (512 points).
fn uint gen_4d_clusters(float* pts, ulong seed) {
    math_rng::SplitMix64 rng;
    rng.state = seed;
    uint idx = 0;

    float[5 * 4] centers = {
        0.0f,  0.0f,  0.0f,  0.0f,
        5.0f,  0.0f,  0.0f,  0.0f,
        0.0f,  5.0f,  0.0f,  0.0f,
        0.0f,  0.0f,  5.0f,  0.0f,
        0.0f,  0.0f,  0.0f,  5.0f,
    };

    for (uint c = 0; c < 5; c++) {
        for (uint i = 0; i < 96; i++) {
            for (uint d = 0; d < 4; d++) {
                double scale = (d == c % 4) ? 0.28 : 0.18;
                pts[idx * 4 + d] = centers[c * 4 + d] + (float)(scale * rng.next_normal());
            }
            idx++;
        }
    }

    // 32 uniform background outliers far from clusters
    for (uint i = 0; i < 32; i++) {
        for (uint d = 0; d < 4; d++) {
            pts[idx * 4 + d] = (float)(-6.0 + 3.0 * rng.next_uniform());
        }
        idx++;
    }

    return idx;
}

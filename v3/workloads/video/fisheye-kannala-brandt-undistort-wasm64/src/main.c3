module main;

import kb_model;
import remap_simd;
import math_approx;

kb_model::UndistortWorkspace g_ws;

fn ulong fnv1a64(ulong h, ulong v) @inline {
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn ulong hash_rgba(ulong h, char* p, int pixels) {
    int total = pixels * 4;
    for (int i = 0; i + 3 < total; i += 4) {
        uint word = (uint)p[i]
                  | ((uint)p[i + 1] << 8)
                  | ((uint)p[i + 2] << 16)
                  | ((uint)p[i + 3] << 24);
        h = fnv1a64(h, (ulong)word);
    }
    return h;
}

fn bool verify_undistort_invariants(kb_model::UndistortWorkspace* ws) {
    kb_model::KannalaBrandtLens gopro = {
        .fx = 72.0, .fy = 72.0, .cx = 80.0, .cy = 60.0,
        .k1 = -0.04, .k2 = 0.012, .k3 = -0.002, .k4 = 0.0004,
        .pfx = 56.0, .pfy = 56.0, .pcx = 80.0, .pcy = 60.0,
        .pitch = 0.0, .yaw = 0.0,
    };
    kb_model::build_kb_warp_lut(ws, &gopro);
    kb_model::synthesize_fisheye_frame(ws, &gopro, 0);
    remap_simd::remap_bilinear_simd(ws);

    // 1. Optical center (80, 60) must map with zero displacement
    kb_model::WarpEntry center_w = ws.warp_lut[60 * kb_model::WIDTH + 80];
    double cu = (double)center_w.u_q16 / 65536.0;
    double cv = (double)center_w.v_q16 / 65536.0;
    if (math_approx::abs_f64(cu - 80.0) > 0.01 || math_approx::abs_f64(cv - 60.0) > 0.01) {
        return false;
    }

    // 2. Rectified vertical yellow pillar at x=40 must stay aligned across rows y=30..90
    int yellow_hits = 0;
    for (int y = 30; y < 90; y++) {
        int off = (y * kb_model::WIDTH + 40) * 4;
        int r = (int)ws.dst_rgba[off + 0];
        int g = (int)ws.dst_rgba[off + 1];
        int b = (int)ws.dst_rgba[off + 2];
        if (r > 180 && g > 170 && b < 110) {
            yellow_hits++;
        }
    }
    return yellow_hits >= 50 && ws.valid_pixels > 15000;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_undistort_invariants(&g_ws)) {
        return 0xDEAD0001;
    }

    ulong digest = 14695981039346656037;

    kb_model::KannalaBrandtLens[3] lenses = {
        // 170-deg wide action camera
        {
            .fx = 70.0, .fy = 70.0, .cx = 80.0, .cy = 60.0,
            .k1 = -0.055, .k2 = 0.015, .k3 = -0.003, .k4 = 0.0005,
            .pfx = 52.0, .pfy = 52.0, .pcx = 80.0, .pcy = 60.0,
            .pitch = 0.0, .yaw = 0.0,
        },
        // 145-deg FPV drone camera with virtual pitch/yaw stabilization
        {
            .fx = 78.0, .fy = 78.0, .cx = 79.0, .cy = 61.0,
            .k1 = -0.032, .k2 = 0.008, .k3 = -0.001, .k4 = 0.0002,
            .pfx = 60.0, .pfy = 60.0, .pcx = 80.0, .pcy = 60.0,
            .pitch = 0.14, .yaw = -0.11,
        },
        // 185-deg extreme circular fisheye
        {
            .fx = 58.0, .fy = 58.0, .cx = 80.0, .cy = 60.0,
            .k1 = -0.075, .k2 = 0.022, .k3 = -0.005, .k4 = 0.0008,
            .pfx = 48.0, .pfy = 48.0, .pcx = 80.0, .pcy = 60.0,
            .pitch = -0.08, .yaw = 0.09,
        },
    };

    for (int l = 0; l < 3; l++) {
        kb_model::build_kb_warp_lut(&g_ws, &lenses[l]);
        digest = fnv1a64(digest, g_ws.valid_pixels);
        digest = fnv1a64(digest, g_ws.oob_pixels);

        for (int v = 0; v < 2; v++) {
            kb_model::synthesize_fisheye_frame(&g_ws, &lenses[l], v);
            remap_simd::remap_bilinear_simd(&g_ws);
            digest = hash_rgba(digest, &g_ws.dst_rgba[0], kb_model::PIXELS);
        }
    }

    return digest;
}

module main;

import curve;

ChaikinBuffer g_cb;
Vec2[128] g_init;

fn ulong f64_bits(double v) @inline {
    return *(ulong*)&v;
}

fn ulong fnv1a64_u64(ulong h, ulong v) @inline {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xff;
        h *= 1099511628211;
    }
    return h;
}

fn bool verify_chaikin_invariants() {
    // 1. Closed square: verify convex hull containment, monotonic perimeter decay,
    //    and convergence of corner-adjacent sample to quadratic B-spline limit (6/8, 1/8, 1/8)
    g_init[0] = { 0.0, 0.0 };
    g_init[1] = { 10.0, 0.0 };
    g_init[2] = { 10.0, 10.0 };
    g_init[3] = { 0.0, 10.0 };
    curve::curve_init(&g_cb, &g_init[0], 4, true);

    CurveStats prev_st = curve::curve_measure(&g_cb);
    for (int pass = 0; pass < 7; pass++) {
        if (!curve::curve_subdivide(&g_cb, 0.25)) return false;
        CurveStats st = curve::curve_measure(&g_cb);
        if (st.min_x < prev_st.min_x - 1e-12 || st.max_x > prev_st.max_x + 1e-12) return false;
        if (st.min_y < prev_st.min_y - 1e-12 || st.max_y > prev_st.max_y + 1e-12) return false;
        if (st.length > prev_st.length + 1e-12) return false;
        prev_st = st;
    }

    // Closest point to corner (0, 0) approaches B-spline limit (10/8, 10/8) = (1.25, 1.25)
    Vec2* pts = curve::active_ptr(&g_cb);
    double min_d2 = 1e30;
    Vec2 best = { 0.0, 0.0 };
    for (usz i = 0; i < g_cb.count; i++) {
        double d2 = pts[i].x * pts[i].x + pts[i].y * pts[i].y;
        if (d2 < min_d2) {
            min_d2 = d2;
            best = pts[i];
        }
    }
    if (curve::abs_f64(best.x - 1.25) > 0.05 || curve::abs_f64(best.y - 1.25) > 0.05) {
        return false;
    }

    // 2. Open polyline endpoint preservation
    g_init[0] = { -4.0, 0.0 };
    g_init[1] = { -1.0, 6.0 };
    g_init[2] = { 2.0, -5.0 };
    g_init[3] = { 5.0, 2.0 };
    curve::curve_init(&g_cb, &g_init[0], 4, false);
    for (int pass = 0; pass < 5; pass++) {
        if (!curve::curve_subdivide(&g_cb, 0.25)) return false;
    }
    Vec2* opt_pts = curve::active_ptr(&g_cb);
    if (curve::abs_f64(opt_pts[0].x + 4.0) > 1e-12 || curve::abs_f64(opt_pts[g_cb.count - 1].x - 5.0) > 1e-12) {
        return false;
    }
    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_chaikin_invariants()) {
        return 0xDEAD0001;
    }

    ulong checksum = 14695981039346656037;

    // 1. Closed 24-vertex jagged star polygon, 6 Chaikin passes -> 1536 vertices
    for (usz i = 0; i < 24; i++) {
        double r = (i & 1) == 0 ? 12.0 : 4.5;
        // Deterministic Chebyshev-like polygon around unit circle
        usz sector = i % 6;
        double ang_x = 1.0;
        double ang_y = 0.0;
        switch (sector) {
            case 0: ang_x = 1.0; ang_y = 0.0;
            case 1: ang_x = 0.5; ang_y = 0.8660254037844386;
            case 2: ang_x = -0.5; ang_y = 0.8660254037844386;
            case 3: ang_x = -1.0; ang_y = 0.0;
            case 4: ang_x = -0.5; ang_y = -0.8660254037844386;
            default: ang_x = 0.5; ang_y = -0.8660254037844386;
        }
        double skew = (double)((i / 6) + 1) * 0.18;
        g_init[i] = { r * (ang_x - skew * ang_y), r * (ang_y + skew * ang_x) };
    }
    curve::curve_init(&g_cb, &g_init[0], 24, true);
    for (int pass = 0; pass < 6; pass++) {
        if (!curve::curve_subdivide(&g_cb, 0.25)) return 0xDEAD0002;
        CurveStats st = curve::curve_measure(&g_cb);
        checksum = fnv1a64_u64(checksum, f64_bits(st.length));
        checksum = fnv1a64_u64(checksum, f64_bits(st.signed_area));
    }
    Vec2* star_pts = curve::active_ptr(&g_cb);
    for (usz i = 0; i < g_cb.count; i += 8) {
        checksum = fnv1a64_u64(checksum, f64_bits(star_pts[i].x));
        checksum = fnv1a64_u64(checksum, f64_bits(star_pts[i].y));
    }

    // 2. Open 36-vertex zigzag path with generalized tension ratio (0.20)
    for (usz i = 0; i < 36; i++) {
        double x = (double)i * 1.4;
        double y = ((i & 1) == 0 ? 3.5 : -2.8) + (double)((i * 7) % 5) * 0.45;
        g_init[i] = { x, y };
    }
    curve::curve_init(&g_cb, &g_init[0], 36, false);
    for (int pass = 0; pass < 6; pass++) {
        if (!curve::curve_subdivide(&g_cb, 0.20)) return 0xDEAD0003;
        CurveStats st = curve::curve_measure(&g_cb);
        checksum = fnv1a64_u64(checksum, f64_bits(st.length));
    }
    Vec2* zig_pts = curve::active_ptr(&g_cb);
    for (usz i = 0; i < g_cb.count; i += 12) {
        checksum = fnv1a64_u64(checksum, f64_bits(zig_pts[i].x));
        checksum = fnv1a64_u64(checksum, f64_bits(zig_pts[i].y));
    }

    return checksum;
}

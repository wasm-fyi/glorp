module main;

import spline;

extern(C) @nogc nothrow:

private ulong f64_bits(double v) {
    return *cast(const ulong*)&v;
}

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xffUL;
        h *= 1099511628211UL;
    }
    return h;
}

private bool isFiniteF64(double v) {
    return (f64_bits(v) & 0x7ff0_0000_0000_0000UL) != 0x7ff0_0000_0000_0000UL;
}

private __gshared SplineRing g_ring;
private __gshared SplineRing g_ring_unif;
private __gshared Vec3[MAX_CTRL] g_pts;
private __gshared double[MAX_ARC_SAMPLES] g_arc;

private bool verifyC1AndNoCusp() {
    // 1. C0 + C1 continuity across interior knot on 3D spiral waypoints
    for (uint i = 0; i < 10; ++i) {
        double fi = cast(double)i;
        g_pts[i] = Vec3(fi * 1.5 + (i % 3) * 0.4, (i & 1) ? 2.0 : -1.2, fi * 0.7);
    }
    spline_init(&g_ring, &g_pts[0], 10, false, AlphaMode.Centripetal);

    for (uint seg = 0; seg + 1 < 9; ++seg) {
        SplineEval endSeg = evalBarryGoldman(&g_ring, seg, 1.0);
        SplineEval startNext = evalBarryGoldman(&g_ring, seg + 1, 0.0);
        if ((endSeg.pos - startNext.pos).norm() > 1e-11) return false;
        if ((endSeg.vel - startNext.vel).norm() > 1e-10) return false;
    }

    // 2. Sharp-turn closely spaced waypoints: centripetal must not exhibit extreme curvature spikes
    g_pts[0] = Vec3(0.0, 0.0, 0.0);
    g_pts[1] = Vec3(10.0, 0.0, 0.0);
    g_pts[2] = Vec3(10.05, 0.08, 0.0);
    g_pts[3] = Vec3(10.0, 10.0, 0.0);
    g_pts[4] = Vec3(0.0, 10.0, 0.0);

    spline_init(&g_ring, &g_pts[0], 5, false, AlphaMode.Centripetal);
    spline_init(&g_ring_unif, &g_pts[0], 5, false, AlphaMode.Uniform);

    // Check segment 1 between P1=(10,0) and P2=(10.05,0.08): centripetal stays inside bounding box
    double max_dev = 0.0;
    for (uint k = 0; k <= 32; ++k) {
        double u = cast(double)k / 32.0;
        SplineEval ev = evalBarryGoldman(&g_ring, 1, u);
        double dx = dabs(ev.pos.x - 10.025);
        if (dx > max_dev) max_dev = dx;
    }
    if (max_dev > 0.25) return false;
    return true;
}

ulong benchmark() {
    if (!verifyC1AndNoCusp()) {
        return 0xDEAD0001UL;
    }

    ulong checksum = 14695981039346656037UL;

    // 1. Closed 3D knot-like figure-8 waypoint ring (32 control points)
    for (uint i = 0; i < 32; ++i) {
        double a = cast(double)i * (6.283185307179586 / 32.0);
        // Rational Chebyshev/polynomial trigonometric-free Lissajous-like spatial loop using clean waves
        // Actually use deterministic Taylor-like or polynomial/cordic-free closed loop + harmonic recurrence:
        double s = cast(double)(i & 7) * 0.25 - 0.875;
        double x = 4.0 * s + ((i < 16) ? 1.5 : -1.5);
        double y = 3.0 * (1.0 - s * s) * ((i & 8) ? 1.0 : -1.0);
        double z = 2.0 * a - 6.0;
        if (i >= 16) z = 2.0 * (6.283185307179586 - a) - 6.0;
        g_pts[i] = Vec3(x, y, z);
    }

    spline_init(&g_ring, &g_pts[0], 32, true, AlphaMode.Centripetal);
    uint arcCount = 0;
    double totalLen = computeArcLengthTable(&g_ring, 8, &g_arc[0], &arcCount);
    if (!isFiniteF64(totalLen) || totalLen <= 1.0) {
        return 0xDEAD0002UL;
    }
    checksum = fnv1a64_u64(checksum, f64_bits(totalLen));

    const uint resamples = 128;
    for (uint k = 0; k <= resamples; ++k) {
        double s = totalLen * (cast(double)k / cast(double)resamples);
        SplineEval ev = sampleAtArcLength(&g_ring, 8, &g_arc[0], arcCount, s);
        if (!isFiniteF64(ev.pos.x) || !isFiniteF64(ev.curvature)) {
            return 0xDEAD0003UL;
        }
        checksum = fnv1a64_u64(checksum, f64_bits(ev.pos.x));
        checksum = fnv1a64_u64(checksum, f64_bits(ev.pos.y));
        checksum = fnv1a64_u64(checksum, f64_bits(ev.pos.z));
        checksum = fnv1a64_u64(checksum, f64_bits(ev.curvature));
    }

    // 2. Open clamped 3D camera flight spline comparing Centripetal vs Chordal parameterization
    for (uint i = 0; i < 48; ++i) {
        double t = cast(double)i * 0.25;
        double jitter = cast(double)((i * 17 + 5) % 11) * 0.08;
        g_pts[i] = Vec3(t * 2.2 + jitter, (i % 4 == 0 ? 3.5 : -1.8) + jitter, t * t * 0.05);
    }

    spline_init(&g_ring, &g_pts[0], 48, false, AlphaMode.Centripetal);
    double lenCent = computeArcLengthTable(&g_ring, 6, &g_arc[0], &arcCount);
    checksum = fnv1a64_u64(checksum, f64_bits(lenCent));

    for (uint k = 0; k < 64; ++k) {
        double s = lenCent * (cast(double)k / 63.0);
        SplineEval ev = sampleAtArcLength(&g_ring, 6, &g_arc[0], arcCount, s);
        checksum = fnv1a64_u64(checksum, f64_bits(ev.vel.norm()));
        checksum = fnv1a64_u64(checksum, f64_bits(ev.curvature));
    }

    spline_init(&g_ring_unif, &g_pts[0], 48, false, AlphaMode.Chordal);
    double lenChor = computeArcLengthTable(&g_ring_unif, 6, &g_arc[0], &arcCount);
    checksum = fnv1a64_u64(checksum, f64_bits(lenChor));

    return checksum;
}

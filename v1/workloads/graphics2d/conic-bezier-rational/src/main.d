module main;

import conic;
import arc;

extern(C) @nogc nothrow:

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

private ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private uint verify_golden_conics(ref ulong checksum) {
    // 1. Exact unit quarter-circle: P0=(1,0), P1=(1,1), P2=(0,1), w=sqrt(2)/2
    double w_qtr = fsqrt_nr(0.5);
    Conic qtr = Conic(Vec2(1.0, 0.0), Vec2(1.0, 1.0), Vec2(0.0, 1.0), w_qtr);
    if (classify_conic(qtr) != ConicKind.ELLIPSE) return 1;

    for (uint i = 0; i <= 32; i++) {
        double t = cast(double)i / 32.0;
        Vec2 pt = eval_conic(qtr, t);
        double r2 = pt.x * pt.x + pt.y * pt.y;
        if (fabs_d(r2 - 1.0) > 1e-11) return 2;
        // Verify tangent is perpendicular to radius vector (pt . deriv == 0)
        Vec2 dv = eval_conic_deriv(qtr, t);
        if (fabs_d(pt.x * dv.x + pt.y * dv.y) > 1e-10) return 3;
    }

    // 2. Split quarter-circle at arbitrary t=0.35 and verify both sub-conics stay on unit circle
    Conic cl, cr;
    split_conic_at(qtr, 0.35, cl, cr);
    for (uint i = 0; i <= 16; i++) {
        double t = cast(double)i / 16.0;
        Vec2 pl = eval_conic(cl, t);
        Vec2 pr = eval_conic(cr, t);
        if (fabs_d(pl.x * pl.x + pl.y * pl.y - 1.0) > 1e-10) return 4;
        if (fabs_d(pr.x * pr.x + pr.y * pr.y - 1.0) > 1e-10) return 5;
    }

    // 3. Parabolic conic (w=1) and Hyperbolic conic (w=2.25) classification & split consistency
    Conic para = Conic(Vec2(0.0, 0.0), Vec2(0.5, 0.0), Vec2(1.0, 1.0), 1.0);
    if (classify_conic(para) != ConicKind.PARABOLA) return 6;
    Vec2 pmid = eval_conic(para, 0.5);
    if (fabs_d(pmid.x - 0.5) > 1e-12 || fabs_d(pmid.y - 0.25) > 1e-12) return 7;

    Conic hyp = Conic(Vec2(2.0, -1.0), Vec2(0.5, 0.0), Vec2(2.0, 1.0), 2.25);
    if (classify_conic(hyp) != ConicKind.HYPERBOLA) return 8;
    Conic hl, hr;
    split_conic_half(hyp, hl, hr);
    // Under Mobius renormalization (w0=w2=1), u=0.5 on hl maps to t = 0.5 / (1 + sqrt((1+w)/2)) on hyp
    double t_mobius = 0.5 / (1.0 + fsqrt_nr(0.5 * (1.0 + hyp.w)));
    Vec2 h_orig = eval_conic(hyp, t_mobius);
    Vec2 h_sub = eval_conic(hl, 0.5);
    if (fabs_d(h_orig.x - h_sub.x) > 1e-10 || fabs_d(h_orig.y - h_sub.y) > 1e-10) return 9;

    // 4. Rotated ellipse decomposition stays exactly on ellipse boundary
    Conic[4] segs;
    double rx = 80.0, ry = 35.0, rot = 0.65;
    uint n = elliptical_arc_to_conics(100.0, 100.0, rx, ry, rot, 0.2, 2.5, segs.ptr);
    double cos_r = cos_d(-rot);
    double sin_r = sin_d(-rot);
    for (uint s = 0; s < n; s++) {
        for (uint k = 0; k <= 8; k++) {
            Vec2 p = eval_conic(segs[s], cast(double)k / 8.0);
            double dx = p.x - 100.0;
            double dy = p.y - 100.0;
            double ux = cos_r * dx - sin_r * dy;
            double uy = sin_r * dx + cos_r * dy;
            double e = (ux * ux) / (rx * rx) + (uy * uy) / (ry * ry);
            if (fabs_d(e - 1.0) > 1e-9) return 10;
            checksum = fnv1a64_u64(checksum, cast(ulong)cast(long)(p.x * 1024.0));
            checksum = fnv1a64_u64(checksum, cast(ulong)cast(long)(p.y * 1024.0));
        }
    }

    return 0;
}

__gshared Vec2[MAX_FLAT_PTS] g_flat_pts;

ulong benchmark() {
    ulong checksum = 0xcbf29ce484222325UL;
    uint err = verify_golden_conics(checksum);
    if (err != 0) {
        return 0xDEAD0000UL | err;
    }

    ulong rng = 0x7a2f1d8c3e9b5041UL;
    Conic[4] segs;

    for (uint round = 0; round < 32; round++) {
        // Test elliptical arcs decomposed to conics + adaptive flattening
        double rx = 20.0 + cast(double)(splitmix64(rng) % 120);
        double ry = 15.0 + cast(double)(splitmix64(rng) % 90);
        double rot = cast(double)(splitmix64(rng) % 314) * 0.01;
        double a0 = cast(double)(splitmix64(rng) % 628) * 0.01;
        double da = 0.5 + cast(double)(splitmix64(rng) % 500) * 0.01;
        uint n = elliptical_arc_to_conics(250.0, 250.0, rx, ry, rot, a0, da, segs.ptr);

        for (uint s = 0; s < n; s++) {
            uint npts = flatten_conic(segs[s], 0.08, g_flat_pts.ptr, MAX_FLAT_PTS);
            checksum = fnv1a64_u64(checksum, cast(ulong)npts);
            for (uint i = 0; i < npts; i += 2) {
                ulong qx = cast(ulong)cast(long)(g_flat_pts[i].x * 256.0);
                ulong qy = cast(ulong)cast(long)(g_flat_pts[i].y * 256.0);
                checksum = fnv1a64_u64(checksum, (qx << 32) ^ qy);
            }
        }

        // Also test hyperbolic & parabolic conics directly with split + flatten
        double w_hyp = 1.0 + cast(double)(splitmix64(rng) % 250) * 0.01;
        Conic hyp = Conic(
            Vec2(cast(double)(splitmix64(rng) % 200), cast(double)(splitmix64(rng) % 200)),
            Vec2(cast(double)(splitmix64(rng) % 300), cast(double)(splitmix64(rng) % 300)),
            Vec2(cast(double)(splitmix64(rng) % 200) + 100.0, cast(double)(splitmix64(rng) % 200)),
            w_hyp
        );
        Conic hl, hr;
        split_conic_at(hyp, 0.42, hl, hr);
        uint n_hl = flatten_conic(hl, 0.1, g_flat_pts.ptr, MAX_FLAT_PTS);
        uint n_hr = flatten_conic(hr, 0.1, g_flat_pts.ptr, MAX_FLAT_PTS);
        checksum = fnv1a64_u64(checksum, (cast(ulong)n_hl << 16) | cast(ulong)n_hr);
        checksum = fnv1a64_u64(checksum, cast(ulong)classify_conic(hyp));
    }

    return checksum;
}

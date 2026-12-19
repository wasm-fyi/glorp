module main;

import cmath;
import fresnel;
import clothoid;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xff;
        h *= 1099511628211;
    }
    return h;
}

fn ulong quant_f64(double v) {
    double scaled = v * 1000000.0;
    long q = (long)(scaled >= 0.0 ? scaled + 0.5 : scaled - 0.5);
    return (ulong)q;
}

fn uint verify_fresnel_and_clothoid_kat() {
    // 1. Check Fresnel C(1.0) ~= 0.7798934003768228, S(1.0) ~= 0.4382591473903548
    double c1;
    double s1;
    fresnel::fresnel_cs(1.0, &c1, &s1);
    if (cmath::fabs(c1 - 0.7798934003768228) > 1e-11 ||
        cmath::fabs(s1 - 0.4382591473903548) > 1e-11) {
        return 1;
    }

    // 2. Check Fresnel C(3.0) ~= 0.6057207892976856, S(3.0) ~= 0.4963129989673750 (Chebyshev path)
    double c3;
    double s3;
    fresnel::fresnel_cs(3.0, &c3, &s3);
    if (cmath::fabs(c3 - 0.6057207892976856) > 1e-10 ||
        cmath::fabs(s3 - 0.4963129989673750) > 1e-10) {
        return 2;
    }

    // 3. Check Fresnel C(9.0) asymptotic path against direct consistency
    double c9;
    double s9;
    fresnel::fresnel_cs(9.0, &c9, &s9);
    if (cmath::fabs(c9 - 0.5) > 0.1 || cmath::fabs(s9 - 0.5) > 0.1) {
        return 3;
    }

    // 4. Clothoid G1 KAT: S-curve inflection transition
    Pose2D a = { 0.0, 0.0, 0.35 };
    Pose2D b = { 12.0, 4.0, 0.35 };
    ClothoidSeg seg = clothoid::solve_g1(a, b);
    if (!seg.converged) return 4;
    double k_end;
    Pose2D endp = clothoid::eval_pose(&seg, seg.length, &k_end);
    double pos_err = cmath::sqrt((endp.x - b.x) * (endp.x - b.x) + (endp.y - b.y) * (endp.y - b.y));
    double ang_err = cmath::fabs(cmath::norm_angle(endp.theta - b.theta));
    if (pos_err > 1e-7 || ang_err > 1e-7) {
        return 5;
    }

    // 5. Clothoid G1 KAT: 90-degree turn spiral
    Pose2D c = { 0.0, 0.0, 0.0 };
    Pose2D d = { 10.0, 10.0, cmath::HALF_PI };
    ClothoidSeg seg2 = clothoid::solve_g1(c, d);
    if (!seg2.converged) return 6;
    Pose2D end2 = clothoid::eval_pose(&seg2, seg2.length, &k_end);
    double pos_err2 = cmath::sqrt((end2.x - d.x) * (end2.x - d.x) + (end2.y - d.y) * (end2.y - d.y));
    double ang_err2 = cmath::fabs(cmath::norm_angle(end2.theta - d.theta));
    if (pos_err2 > 1e-7 || ang_err2 > 1e-7) {
        return 7;
    }
    return 0;
}

fn uint benchmark() @export("benchmark") {
    fresnel::fresnel_init_cheb();

    uint kat_err = verify_fresnel_and_clothoid_kat();
    if (kat_err != 0) {
        return 0xDEAD0000 ^ kat_err;
    }

    ulong acc = 14695981039346656037;

    // 1. Fit a 36-waypoint closed G1 racing track loop (lissajous/chicane circuit)
    const int N_WAY = 36;
    Pose2D[36] track;
    for (int i = 0; i < N_WAY; i++) {
        double t = cmath::TWO_PI * (double)i / (double)N_WAY;
        double x = 120.0 * cmath::cos(t) + 28.0 * cmath::cos(3.0 * t);
        double y = 85.0 * cmath::sin(t) + 22.0 * cmath::sin(2.0 * t);
        double dx = -120.0 * cmath::sin(t) - 84.0 * cmath::sin(3.0 * t);
        double dy =  85.0 * cmath::cos(t) + 44.0 * cmath::cos(2.0 * t);
        track[i].x = x;
        track[i].y = y;
        track[i].theta = cmath::atan2(dy, dx);
    }

    for (int i = 0; i < N_WAY; i++) {
        int j = (i + 1) % N_WAY;
        ClothoidSeg seg = clothoid::solve_g1(track[i], track[j]);
        if (!seg.converged) {
            return 0xDEAD0002 ^ (uint)i;
        }
        double k_end;
        Pose2D ep = clothoid::eval_pose(&seg, seg.length, &k_end);
        double err = cmath::sqrt((ep.x - track[j].x) * (ep.x - track[j].x) +
                                 (ep.y - track[j].y) * (ep.y - track[j].y));
        if (err > 1e-6) {
            return 0xDEAD0003 ^ (uint)i;
        }

        acc = fnv1a64_u64(acc, quant_f64(seg.length));
        acc = fnv1a64_u64(acc, quant_f64(seg.k0));
        acc = fnv1a64_u64(acc, quant_f64(seg.dk));
        acc = fnv1a64_u64(acc, quant_f64(clothoid::bending_energy(&seg)));

        for (int st = 1; st <= 12; st++) {
            double s = seg.length * ((double)st / 12.0);
            double kap;
            Pose2D ps = clothoid::eval_pose(&seg, s, &kap);
            acc = fnv1a64_u64(acc, quant_f64(ps.x));
            acc = fnv1a64_u64(acc, quant_f64(ps.y));
            acc = fnv1a64_u64(acc, quant_f64(kap));
        }
    }

    // 2. Parametric S-curve & hairpin transition family (24 pairs)
    for (int i = 0; i < 24; i++) {
        double a0 = -0.8 + 1.6 * ((double)(i % 7) / 6.0);
        double a1 =  0.7 - 1.5 * ((double)((i * 3) % 8) / 7.0);
        Pose2D p0 = { 0.0, 0.0, a0 };
        Pose2D p1 = { 15.0 + (double)(i % 5) * 2.5, -4.0 + (double)(i % 6) * 1.6, a1 };
        ClothoidSeg seg = clothoid::solve_g1(p0, p1);
        if (!seg.converged) {
            return 0xDEAD0004 ^ (uint)i;
        }
        acc = fnv1a64_u64(acc, quant_f64(seg.length));
        acc = fnv1a64_u64(acc, quant_f64(seg.dk));
    }

    return (uint)(acc ^ (acc >> 32));
}

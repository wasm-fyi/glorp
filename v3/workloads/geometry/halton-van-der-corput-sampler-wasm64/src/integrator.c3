module integrator;

import halton;

fn double abs_d(double x) {
    return x < 0.0 ? -x : x;
}

struct QmcReport {
    double circle_est;
    double poly_4d_est;
    double sobol_g_8d_est;
    double ball_12d_est;
    ulong strata_chi2_q;
    uint active_strata;
}

fn QmcReport run_qmc_suite() {
    QmcReport rep;
    double[halton::MAX_DIMS] pt;
    HaltonSampler s;

    // 1. 2D Quarter-circle area integral (pi / 4 ~ 0.78539816) + 16x16 strata occupancy check
    halton::sampler_init(&s, 2);
    uint[256] bins;
    for (uint i = 0; i < 256; i++) bins[i] = 0;
    ulong inside_2d = 0;
    const ulong N2 = 4096;
    for (ulong i = 1; i <= N2; i++) {
        halton::halton_sample(&s, i, &pt[0], false);
        double x = pt[0];
        double y = pt[1];
        if (x * x + y * y <= 1.0) inside_2d += 1;
        uint bx = (uint)(x * 16.0);
        uint by = (uint)(y * 16.0);
        if (bx >= 16) bx = 15;
        if (by >= 16) by = 15;
        bins[by * 16 + bx] += 1;
    }
    rep.circle_est = (double)inside_2d / (double)N2;

    uint expected_per_bin = (uint)(N2 / 256); // 16
    ulong chi2 = 0;
    uint active = 0;
    for (uint i = 0; i < 256; i++) {
        if (bins[i] > 0) active += 1;
        long diff = (long)bins[i] - (long)expected_per_bin;
        chi2 += (ulong)(diff * diff);
    }
    rep.strata_chi2_q = chi2;
    rep.active_strata = active;

    // 2. 4D Smooth polynomial/rational product integral over [0,1)^4
    halton::sampler_init(&s, 4);
    double sum_4d = 0.0;
    const ulong N4 = 4096;
    for (ulong i = 1; i <= N4; i++) {
        halton::halton_sample(&s, i, &pt[0], true);
        double prod = 1.0;
        for (uint d = 0; d < 4; d++) {
            double u = pt[d];
            double weight = 1.0 + 0.5 * (double)(d + 1) * (u * u - 1.0 / 3.0);
            prod *= weight;
        }
        sum_4d += prod;
    }
    rep.poly_4d_est = sum_4d / (double)N4;

    // 3. 8D Sobol G-function integrand (exact integral = 1.0)
    halton::sampler_init(&s, 8);
    double[8] a_coeff = { 0.0, 1.0, 4.5, 9.0, 99.0, 99.0, 99.0, 99.0 };
    double sum_8d = 0.0;
    const ulong N8 = 4096;
    for (ulong i = 1; i <= N8; i++) {
        halton::halton_sample(&s, i, &pt[0], true);
        double prod = 1.0;
        for (uint d = 0; d < 8; d++) {
            double g = (abs_d(4.0 * pt[d] - 2.0) + a_coeff[d]) / (1.0 + a_coeff[d]);
            prod *= g;
        }
        sum_8d += prod;
    }
    rep.sobol_g_8d_est = sum_8d / (double)N8;

    // 4. 12D radial Gaussian-like kernel integral over [0,1)^12
    halton::sampler_init(&s, 12);
    double sum_12d = 0.0;
    const ulong N12 = 2048;
    for (ulong i = 1; i <= N12; i++) {
        halton::halton_sample(&s, i, &pt[0], true);
        double r2 = 0.0;
        for (uint d = 0; d < 12; d++) {
            double c = pt[d] - 0.5;
            r2 += c * c;
        }
        // Smooth Padé-type radial falloff 1 / (1 + r2 + 0.5*r2^2)
        double val = 1.0 / (1.0 + r2 + 0.5 * r2 * r2);
        sum_12d += val;
    }
    rep.ball_12d_est = sum_12d / (double)N12;

    return rep;
}

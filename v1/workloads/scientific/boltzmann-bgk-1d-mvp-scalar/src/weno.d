module weno;

import core.simd;
import math_simd;

@nogc nothrow:

/**
 * 5th-order WENO-JS reconstruction at cell interface i+1/2 for positive velocity (left-biased)
 * using 5-point stencil {f[i-2], f[i-1], f[i], f[i+1], f[i+2]}.
 */
pragma(inline, true)
double weno5Left(double fm2, double fm1, double f0, double fp1, double fp2) {
    enum double EPS = 1e-6;
    enum double C13_12 = 13.0 / 12.0;
    enum double C1_4 = 0.25;

    double d0a = fm2 - 2.0 * fm1 + f0;
    double d0b = fm2 - 4.0 * fm1 + 3.0 * f0;
    double b0 = C13_12 * (d0a * d0a) + C1_4 * (d0b * d0b);

    double d1a = fm1 - 2.0 * f0 + fp1;
    double d1b = fm1 - fp1;
    double b1 = C13_12 * (d1a * d1a) + C1_4 * (d1b * d1b);

    double d2a = f0 - 2.0 * fp1 + fp2;
    double d2b = 3.0 * f0 - 4.0 * fp1 + fp2;
    double b2 = C13_12 * (d2a * d2a) + C1_4 * (d2b * d2b);

    double t0 = EPS + b0;
    double t1 = EPS + b1;
    double t2 = EPS + b2;

    double a0 = 0.1 / (t0 * t0);
    double a1 = 0.6 / (t1 * t1);
    double a2 = 0.3 / (t2 * t2);
    double inv_sum = 1.0 / (a0 + a1 + a2);

    double q0 = (2.0 * fm2 - 7.0 * fm1 + 11.0 * f0) * (1.0 / 6.0);
    double q1 = (-fm1 + 5.0 * f0 + 2.0 * fp1) * (1.0 / 6.0);
    double q2 = (2.0 * f0 + 5.0 * fp1 - fp2) * (1.0 / 6.0);

    return inv_sum * (a0 * q0 + a1 * q1 + a2 * q2);
}

/**
 * Vectorized SIMD128 double2 WENO5 flux computation updating BOTH (g, h) distributions
 * simultaneously for a single discrete velocity vk across cells [nghost .. nghost + nx].
 */
void computeWeno5RhsPair(
    const double* g, const double* h,
    double* rhs_g, double* rhs_h,
    double* flux_g, double* flux_h,
    int nx, int nghost, double vk, double inv_dx
) {
    bool pos = (vk >= 0.0);

    // Interface j sits between cell j and cell j+1, for j in [nghost-1 .. nghost+nx-1]
    int j_start = nghost - 1;
    int j_end = nghost + nx;
    for (int j = j_start; j < j_end; j++) {
        double fg, fh;
        if (pos) {
            fg = weno5Left(g[j - 2], g[j - 1], g[j], g[j + 1], g[j + 2]);
            fh = weno5Left(h[j - 2], h[j - 1], h[j], h[j + 1], h[j + 2]);
        } else {
            fg = weno5Left(g[j + 3], g[j + 2], g[j + 1], g[j], g[j - 1]);
            fh = weno5Left(h[j + 3], h[j + 2], h[j + 1], h[j], h[j - 1]);
        }
        flux_g[j] = vk * fg;
        flux_h[j] = vk * fh;
    }

    // SIMD128 finite-volume divergence update across spatial cell pairs
    double2 v_inv_dx = splat2(-inv_dx);
    int i = nghost;
    for (; i + 1 < nghost + nx; i += 2) {
        double2 fg_r = load2(&flux_g[i]);
        double2 fg_l = load2(&flux_g[i - 1]);
        double2 dg = (fg_r - fg_l) * v_inv_dx;

        double2 fh_r = load2(&flux_h[i]);
        double2 fh_l = load2(&flux_h[i - 1]);
        double2 dh = (fh_r - fh_l) * v_inv_dx;

        rhs_g[i]     = dg[0];
        rhs_g[i + 1] = dg[1];
        rhs_h[i]     = dh[0];
        rhs_h[i + 1] = dh[1];
    }
    for (; i < nghost + nx; i++) {
        rhs_g[i] = -(flux_g[i] - flux_g[i - 1]) * inv_dx;
        rhs_h[i] = -(flux_h[i] - flux_h[i - 1]) * inv_dx;
    }
}

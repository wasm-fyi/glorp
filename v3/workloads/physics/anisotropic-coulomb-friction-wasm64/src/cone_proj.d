module cone_proj;

import math_wasm;

@nogc nothrow:

struct TangentPair {
    double f1;
    double f2;
}

/// Exact orthogonal Euclidean projection of (u1, u2) onto the anisotropic ellipse
///   (x / a)^2 + (y / b)^2 <= 1
/// where a = mu1 * lambda_n >= 0, b = mu2 * lambda_n >= 0.
/// Solves phi(nu) = (a*u1 / (a^2 + nu))^2 + (b*u2 / (b^2 + nu))^2 - 1 = 0
/// via safeguarded Newton-Raphson when (u1, u2) lies outside the ellipse.
TangentPair projectEllipticCone(double u1, double u2, double a, double b) {
    if (a <= 1e-14 && b <= 1e-14) {
        return TangentPair(0.0, 0.0);
    }
    if (a <= 1e-14) {
        double y = u2;
        if (y > b) y = b;
        if (y < -b) y = -b;
        return TangentPair(0.0, y);
    }
    if (b <= 1e-14) {
        double x = u1;
        if (x > a) x = a;
        if (x < -a) x = -a;
        return TangentPair(x, 0.0);
    }

    double norm_sq = (u1 / a) * (u1 / a) + (u2 / b) * (u2 / b);
    if (norm_sq <= 1.0) {
        return TangentPair(u1, u2);
    }

    double au1 = fabsD(u1);
    double bu2 = fabsD(u2);
    double a2 = a * a;
    double b2 = b * b;

    // Bracket [nu_lo, nu_hi] where phi(nu_lo) > 0 and phi(nu_hi) <= 0
    double nu_lo = 0.0;
    double m = (a * au1 > b * bu2) ? (a * au1) : (b * bu2);
    double min_ab2 = (a2 < b2) ? a2 : b2;
    double max_ab2 = (a2 > b2) ? a2 : b2;
    double nu_hi = (a * au1 + b * bu2) - min_ab2;
    if (nu_hi < m - min_ab2) nu_hi = m;
    if (nu_hi < max_ab2) nu_hi = max_ab2 * 2.0 + m;

    // Initial guess from radial scaling estimate
    double r = sqrtD(norm_sq);
    double nu = 0.5 * (a * b) * (r - 1.0);
    if (nu < nu_lo || nu > nu_hi) nu = 0.5 * (nu_lo + nu_hi);

    foreach (_; 0 .. 10) {
        double d1 = a2 + nu;
        double d2 = b2 + nu;
        double t1 = (a * au1) / d1;
        double t2 = (b * bu2) / d2;
        double phi = t1 * t1 + t2 * t2 - 1.0;
        if (fabsD(phi) < 1e-12) break;

        if (phi > 0.0) {
            nu_lo = nu;
        } else {
            nu_hi = nu;
        }

        double dphi = -2.0 * ((t1 * t1) / d1 + (t2 * t2) / d2);
        double nu_next = (fabsD(dphi) > 1e-18) ? (nu - phi / dphi) : (0.5 * (nu_lo + nu_hi));
        if (nu_next <= nu_lo || nu_next >= nu_hi) {
            nu = 0.5 * (nu_lo + nu_hi);
        } else {
            nu = nu_next;
        }
    }

    double x = (a2 * u1) / (a2 + nu);
    double y = (b2 * u2) / (b2 + nu);
    return TangentPair(x, y);
}

/// 8-facet linearized anisotropic Coulomb pyramid projection:
/// Approximates (x/a)^2 + (y/b)^2 <= 1 by 8 half-space constraints
///   (cos(theta_k)/a) * x + (sin(theta_k)/b) * y <= cos(pi/8)
/// via iterative half-space clamping (used in LCP / PGS rigid-body solvers).
TangentPair projectPyramid8Cone(double u1, double u2, double a, double b) {
    if (a <= 1e-14 && b <= 1e-14) return TangentPair(0.0, 0.0);
    double x = u1;
    double y = u2;
    enum double INV_SQRT2 = 0.7071067811865475;
    enum double COS_PI_8 = 0.9238795325112867;
    enum double SIN_PI_8 = 0.3826834323650898;
    // Inscribed octagonal half-spaces: n_k . (x/a, y/b) <= cos(pi/8)
    static immutable double[8] NX = [
        1.0, INV_SQRT2, 0.0, -INV_SQRT2, -1.0, -INV_SQRT2, 0.0, INV_SQRT2
    ];
    static immutable double[8] NY = [
        0.0, INV_SQRT2, 1.0, INV_SQRT2, 0.0, -INV_SQRT2, -1.0, -INV_SQRT2
    ];
    double inv_a = (a > 1e-14) ? (1.0 / a) : 1e14;
    double inv_b = (b > 1e-14) ? (1.0 / b) : 1e14;
    double rhs = COS_PI_8;
    // Suppress unused constant warning if any by keeping COS_PI_8 / SIN_PI_8 consistent
    double _s = SIN_PI_8 * 0.0;
    rhs += _s;

    foreach (_pass; 0 .. 3) {
        foreach (k; 0 .. 8) {
            double gx = NX[k] * inv_a;
            double gy = NY[k] * inv_b;
            double val = gx * x + gy * y;
            if (val > rhs) {
                double g2 = gx * gx + gy * gy;
                double step = (val - rhs) / g2;
                x -= step * gx;
                y -= step * gy;
            }
        }
    }
    return TangentPair(x, y);
}

/// Stribeck velocity-dependent effective dry friction coefficient + viscous damping bound.
pragma(inline, true)
double stribeckMu(double mu_static, double mu_kinetic, double v_rel, double v_stribeck) {
    double ratio = fabsD(v_rel) / v_stribeck;
    return mu_kinetic + (mu_static - mu_kinetic) * expD(-ratio * ratio);
}

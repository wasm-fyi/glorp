module carlson;

import math_mvp;

// Carlson degenerate symmetric elliptic integral R_C(x, y) (Carlson 1995, Algorithm 4).
fn double carlson_rc(double x, double y) {
    const double ERRTOL = 0.0012;
    const double THIRD = 1.0 / 3.0;
    const double C1 = 0.3;
    const double C2 = 1.0 / 7.0;
    const double C3 = 0.375;
    const double C4 = 9.0 / 22.0;

    double xt = x;
    double yt = y;
    double w = 1.0;

    if (yt < 0.0) {
        double temp = x - yt;
        yt = -yt;
        w = math_mvp::dsqrt(x) / math_mvp::dsqrt(temp);
        xt = temp;
    }

    double mu;
    double sn;
    for (int iter = 0; iter < 40; iter++) {
        double alamb = 2.0 * math_mvp::dsqrt(xt) * math_mvp::dsqrt(yt) + yt;
        xt = 0.25 * (xt + alamb);
        yt = 0.25 * (yt + alamb);
        mu = THIRD * (xt + 2.0 * yt);
        sn = (yt - mu) / mu;
        if (math_mvp::dabs(sn) <= ERRTOL) break;
    }

    double s = sn * sn * (C1 + sn * (C2 + sn * (C3 + sn * C4)));
    return w * (1.0 + s) / math_mvp::dsqrt(mu);
}

// Carlson symmetric elliptic integral of the first kind R_F(x, y, z) (Carlson 1995, Algorithm 1).
fn double carlson_rf(double x, double y, double z) {
    const double ERRTOL = 0.0025;
    const double THIRD = 1.0 / 3.0;
    const double C1 = 1.0 / 24.0;
    const double C2 = 0.1;
    const double C3 = 3.0 / 44.0;
    const double C4 = 1.0 / 14.0;

    double xt = x;
    double yt = y;
    double zt = z;
    double ave, delx, dely, delz;

    for (int iter = 0; iter < 40; iter++) {
        double sqrtx = math_mvp::dsqrt(xt);
        double sqrty = math_mvp::dsqrt(yt);
        double sqrtz = math_mvp::dsqrt(zt);
        double alamb = sqrtx * (sqrty + sqrtz) + sqrty * sqrtz;
        xt = 0.25 * (xt + alamb);
        yt = 0.25 * (yt + alamb);
        zt = 0.25 * (zt + alamb);
        ave = THIRD * (xt + yt + zt);
        delx = (ave - xt) / ave;
        dely = (ave - yt) / ave;
        delz = (ave - zt) / ave;
        double maxd = math_mvp::dmax(math_mvp::dabs(delx), math_mvp::dmax(math_mvp::dabs(dely), math_mvp::dabs(delz)));
        if (maxd <= ERRTOL) break;
    }

    double e2 = delx * dely - delz * delz;
    double e3 = delx * dely * delz;
    return (1.0 + (C1 * e2 - C2 - C3 * e3) * e2 + C4 * e3) / math_mvp::dsqrt(ave);
}

// Carlson symmetric elliptic integral of the second kind R_D(x, y, z) (Carlson 1995, Algorithm 2).
fn double carlson_rd(double x, double y, double z) {
    const double ERRTOL = 0.0015;
    const double C1 = 3.0 / 14.0;
    const double C2 = 1.0 / 6.0;
    const double C3 = 9.0 / 22.0;
    const double C4 = 3.0 / 26.0;
    const double C5 = 0.25 * C3;
    const double C6 = 1.5 * C4;

    double xt = x;
    double yt = y;
    double zt = z;
    double sum = 0.0;
    double fac = 1.0;
    double ave, delx, dely, delz;

    for (int iter = 0; iter < 40; iter++) {
        double sqrtx = math_mvp::dsqrt(xt);
        double sqrty = math_mvp::dsqrt(yt);
        double sqrtz = math_mvp::dsqrt(zt);
        double alamb = sqrtx * (sqrty + sqrtz) + sqrty * sqrtz;
        sum += fac / (sqrtz * (zt + alamb));
        fac = 0.25 * fac;
        xt = 0.25 * (xt + alamb);
        yt = 0.25 * (yt + alamb);
        zt = 0.25 * (zt + alamb);
        ave = 0.2 * (xt + yt + 3.0 * zt);
        delx = (ave - xt) / ave;
        dely = (ave - yt) / ave;
        delz = (ave - zt) / ave;
        double maxd = math_mvp::dmax(math_mvp::dabs(delx), math_mvp::dmax(math_mvp::dabs(dely), math_mvp::dabs(delz)));
        if (maxd <= ERRTOL) break;
    }

    double ea = delx * dely;
    double eb = delz * delz;
    double ec = ea - eb;
    double ed = ea - 6.0 * eb;
    double ee = ed + ec + ec;
    return 3.0 * sum + fac * (1.0 + ed * (-C1 + C5 * ed - C6 * delz * ee) + delz * (C2 * ee + delz * (-C3 * ec + delz * C4 * ea))) / (ave * math_mvp::dsqrt(ave));
}

// Carlson symmetric elliptic integral of the third kind R_J(x, y, z, p) (Carlson 1995, Algorithm 3).
fn double carlson_rj(double x, double y, double z, double p) {
    const double ERRTOL = 0.0015;
    const double C1 = 3.0 / 14.0;
    const double C2 = 1.0 / 3.0;
    const double C3 = 3.0 / 22.0;
    const double C4 = 3.0 / 26.0;
    const double C5 = 0.75 * C3;
    const double C6 = 1.5 * C4;
    const double C7 = 0.5 * C2;
    const double C8 = C3 + C3;

    double xt = x;
    double yt = y;
    double zt = z;
    double pt = p;
    double sum = 0.0;
    double fac = 1.0;

    // Order a, b, c via median/bounding checks when p <= 0 not triggered here (all callers pass p > 0)
    double ave, delx, dely, delz, delp;
    for (int iter = 0; iter < 40; iter++) {
        double sqrtx = math_mvp::dsqrt(xt);
        double sqrty = math_mvp::dsqrt(yt);
        double sqrtz = math_mvp::dsqrt(zt);
        double alamb = sqrtx * (sqrty + sqrtz) + sqrty * sqrtz;
        double alpha = pt * (sqrtx + sqrty + sqrtz) + sqrtx * sqrty * sqrtz;
        alpha = alpha * alpha;
        double beta = pt * (pt + alamb) * (pt + alamb);
        sum += fac * carlson_rc(alpha, beta);
        fac = 0.25 * fac;
        xt = 0.25 * (xt + alamb);
        yt = 0.25 * (yt + alamb);
        zt = 0.25 * (zt + alamb);
        pt = 0.25 * (pt + alamb);
        ave = 0.2 * (xt + yt + zt + 2.0 * pt);
        delx = (ave - xt) / ave;
        dely = (ave - yt) / ave;
        delz = (ave - zt) / ave;
        delp = (ave - pt) / ave;
        double maxd = math_mvp::dmax(
            math_mvp::dmax(math_mvp::dabs(delx), math_mvp::dabs(dely)),
            math_mvp::dmax(math_mvp::dabs(delz), math_mvp::dabs(delp))
        );
        if (maxd <= ERRTOL) break;
    }

    double ea = delx * (dely + delz) + dely * delz;
    double eb = delx * dely * delz;
    double ec = delp * delp;
    double ed = ea - 3.0 * ec;
    double ee = eb + 2.0 * delp * (ea - ec);
    double ans = 3.0 * sum + fac * (1.0 + ed * (-C1 + C5 * ed - C6 * ee) + eb * (C7 + delp * (-C8 + delp * C4)) + delp * ea * (C2 - delp * C3) - C2 * delp * ec) / (ave * math_mvp::dsqrt(ave));
    return ans;
}

// Legendre incomplete elliptic integral of the first kind F(phi, k)
fn double legendre_f(double phi, double k) {
    double s = math_mvp::dsin(phi);
    double c = math_mvp::dcos(phi);
    double s2 = s * s;
    double c2 = c * c;
    double q = 1.0 - k * k * s2;
    return s * carlson_rf(c2, q, 1.0);
}

// Legendre incomplete elliptic integral of the second kind E(phi, k)
fn double legendre_e(double phi, double k) {
    double s = math_mvp::dsin(phi);
    double c = math_mvp::dcos(phi);
    double s2 = s * s;
    double c2 = c * c;
    double k2 = k * k;
    double q = 1.0 - k2 * s2;
    return s * (carlson_rf(c2, q, 1.0) - (k2 / 3.0) * s2 * carlson_rd(c2, q, 1.0));
}

// Legendre incomplete elliptic integral of the third kind Pi(phi, n, k)
// Using DLMF convention Pi(phi, n, k) = int_0^phi dt / ((1 - n*sin^2(t))*sqrt(1 - k^2*sin^2(t)))
fn double legendre_pi(double phi, double n, double k) {
    double s = math_mvp::dsin(phi);
    double c = math_mvp::dcos(phi);
    double s2 = s * s;
    double c2 = c * c;
    double q = 1.0 - k * k * s2;
    return s * (carlson_rf(c2, q, 1.0) + (n / 3.0) * s2 * carlson_rj(c2, q, 1.0, 1.0 - n * s2));
}

fn double complete_k(double k) {
    double kp2 = 1.0 - k * k;
    return carlson_rf(0.0, kp2, 1.0);
}

fn double complete_e(double k) {
    double k2 = k * k;
    double kp2 = 1.0 - k2;
    return carlson_rf(0.0, kp2, 1.0) - (k2 / 3.0) * carlson_rd(0.0, kp2, 1.0);
}

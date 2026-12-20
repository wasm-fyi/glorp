module main;

import math_mvp;
import carlson;

fn ulong fnv_mix_u64(ulong h, ulong v) @inline {
    h ^= v;
    h *= 1099511628211UL;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccdUL;
    h ^= h >> 33;
    return h;
}

fn ulong fnv_mix_f64(ulong h, double x) @inline {
    double scaled = x * 1e9;
    long q = (long)(scaled + (scaled >= 0.0 ? 0.5 : -0.5));
    return fnv_mix_u64(h, (ulong)q);
}

fn bool verify_identities() {
    // 1. Symmetric diagonal reductions: RF(x,x,x) = x^(-1/2), RD(x,x,x) = x^(-3/2), RJ(x,x,x,x) = x^(-3/2)
    double[3] xs = { 0.35, 1.7, 4.5 };
    for (int i = 0; i < 3; i++) {
        double x = xs[i];
        double inv_sqrt = 1.0 / math_mvp::dsqrt(x);
        double inv_32 = inv_sqrt / x;
        if (math_mvp::dabs(carlson::carlson_rf(x, x, x) - inv_sqrt) > 1e-13) return false;
        if (math_mvp::dabs(carlson::carlson_rc(x, x) - inv_sqrt) > 1e-13) return false;
        if (math_mvp::dabs(carlson::carlson_rd(x, x, x) - inv_32) > 1e-13) return false;
        if (math_mvp::dabs(carlson::carlson_rj(x, x, x, x) - inv_32) > 1e-13) return false;
    }

    // 2. Legendre's relation: E(k)*K'(k) + E'(k)*K(k) - K(k)*K'(k) = pi / 2
    //    and AGM identity: K(k) = pi / (2 * agm(1, k'))
    double[4] ks = { 0.25, 0.62, 0.88, 0.985 };
    for (int i = 0; i < 4; i++) {
        double k = ks[i];
        double kp = math_mvp::dsqrt(1.0 - k * k);
        double kk = carlson::complete_k(k);
        double ek = carlson::complete_e(k);
        double kkp = carlson::complete_k(kp);
        double ekp = carlson::complete_e(kp);
        double leg = ek * kkp + ekp * kk - kk * kkp;
        if (math_mvp::dabs(leg - math_mvp::HALF_PI) > 1e-12) return false;

        double k_agm = math_mvp::HALF_PI / math_mvp::agm(1.0, kp);
        if (math_mvp::dabs(kk - k_agm) > 1e-12) return false;

        // Half-period identity: F(arcsin(1/sqrt(1+k')), k) == 0.5 * K(k)
        double s_half = 1.0 / math_mvp::dsqrt(1.0 + kp);
        double c_half = math_mvp::dsqrt(1.0 - s_half * s_half);
        double f_half = s_half * carlson::carlson_rf(c_half * c_half, 1.0 - k * k * s_half * s_half, 1.0);
        if (math_mvp::dabs(2.0 * f_half - kk) > 1e-12) return false;
    }

    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_identities()) return 0xDEAD0001UL;

    ulong h = 0xcbf29ce484222325UL;

    // 1. Symmetric Carlson integrals RF, RD, RJ, RC across wide aspect ratios
    double[5] vals = { 0.15, 0.65, 1.35, 3.2, 8.7 };
    for (int i = 0; i < 5; i++) {
        for (int j = i; j < 5; j++) {
            for (int m = 0; m < 5; m++) {
                double x = vals[i];
                double y = vals[j];
                double z = vals[m] + 0.05;
                double p = 0.4 + 0.7 * vals[(i + m) % 5];
                h = fnv_mix_f64(h, carlson::carlson_rf(x, y, z));
                h = fnv_mix_f64(h, carlson::carlson_rd(x, y, z));
                h = fnv_mix_f64(h, carlson::carlson_rj(x, y, z, p));
            }
        }
    }

    // 2. Legendre incomplete elliptic integrals F(phi, k), E(phi, k), Pi(phi, n, k)
    double[8] phis = { 0.12, 0.35, 0.58, 0.82, 1.05, 1.28, 1.44, 1.54 };
    double[6] mods = { 0.15, 0.38, 0.61, 0.79, 0.92, 0.985 };
    double[4] ns = { -0.8, 0.2, 0.55, 0.85 };

    for (int pi = 0; pi < 8; pi++) {
        for (int ki = 0; ki < 6; ki++) {
            double phi = phis[pi];
            double k = mods[ki];
            h = fnv_mix_f64(h, carlson::legendre_f(phi, k));
            h = fnv_mix_f64(h, carlson::legendre_e(phi, k));
            for (int ni = 0; ni < 4; ni++) {
                h = fnv_mix_f64(h, carlson::legendre_pi(phi, ns[ni], k));
            }
        }
    }

    return h;
}

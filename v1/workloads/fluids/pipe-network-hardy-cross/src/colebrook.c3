module colebrook;

import math_util;

// 2D Colebrook-White friction factor LUT:
// Axis 0: log10(Re) from 3.3 (Re ~ 2000) to 8.3 (Re ~ 2e8), 32 bins
// Axis 1: log10(rel_roughness) from -6.0 (1e-6) to -1.2 (0.063), 24 bins
const usz RE_BINS = 32;
const usz RR_BINS = 24;
const double LOG_RE_MIN = 3.3;
const double LOG_RE_MAX = 8.3;
const double LOG_RR_MIN = -6.0;
const double LOG_RR_MAX = -1.2;

struct ColebrookLut {
    double[RE_BINS * RR_BINS] table;
    bool initialized;
}

fn double colebrook_newton(double re, double rel_rough) {
    if (re < 1.0) return 64.0;
    if (re <= 2000.0) return 64.0 / re;

    // Swamee-Jain explicit approximation as starting guess
    double a = rel_rough / 3.7;
    double b = 5.74 / math_util::sqrt_d(re * math_util::sqrt_d(re) * math_util::sqrt_d(math_util::sqrt_d(re)));
    // Better explicit approximation: Haaland equation for initial guess
    // 1/sqrt(f) = -1.8 * log10((rel_rough/3.7)^1.11 + 6.9/Re)
    double t1 = a * math_util::sqrt_d(math_util::sqrt_d(a)); // ~ a^1.25 close enough for seed
    double arg0 = math_util::fmax_d(t1 + 6.9 / re, 1e-12);
    double inv_sqrt_f = -1.8 * math_util::log10_d(arg0);
    if (inv_sqrt_f < 1.0) inv_sqrt_f = 5.0;

    // 4 Newton-Raphson iterations on g(x) = x + 2 * log10(a + 2.51 * x / Re) = 0, where x = 1/sqrt(f)
    for (int iter = 0; iter < 5; iter++) {
        double inner = a + (2.51 / re) * inv_sqrt_f;
        if (inner < 1e-15) inner = 1e-15;
        double g = inv_sqrt_f + 2.0 * math_util::log10_d(inner);
        double dg = 1.0 + (2.0 * math_util::INV_LN10 * (2.51 / re)) / inner;
        inv_sqrt_f -= g / dg;
    }
    double f = 1.0 / (inv_sqrt_f * inv_sqrt_f);
    return math_util::clamp_d(f, 0.005, 0.25);
}

fn double exp10_approx(double x) {
    // 10^x = exp(x * ln(10)) via range reduction exp(k * ln2 + r)
    double y = x * math_util::LN10;
    long k = (long)(y / math_util::LN2 + (y >= 0.0 ? 0.5 : -0.5));
    double r = y - (double)k * math_util::LN2;
    double er = 1.0;
    double term = 1.0;
    for (int i = 1; i <= 14; i++) {
        term *= r / (double)i;
        er += term;
    }
    long biased = k + 1023;
    if (biased < 1) return 0.0;
    if (biased > 2046) return 1e300;
    ulong scale_bits = (ulong)biased << 52;
    double scale = math_util::u64_to_d(scale_bits);
    return er * scale;
}

fn void lut_init(ColebrookLut* lut) {
    double dre = (LOG_RE_MAX - LOG_RE_MIN) / (double)(RE_BINS - 1);
    double drr = (LOG_RR_MAX - LOG_RR_MIN) / (double)(RR_BINS - 1);
    for (usz i = 0; i < RE_BINS; i++) {
        double re = exp10_approx(LOG_RE_MIN + (double)i * dre);
        for (usz j = 0; j < RR_BINS; j++) {
            double rr = exp10_approx(LOG_RR_MIN + (double)j * drr);
            lut.table[i * RR_BINS + j] = colebrook_newton(re, rr);
        }
    }
    lut.initialized = true;
}

fn double lut_lookup(ColebrookLut* lut, double re, double rel_rough) {
    if (re < 1e-6) return 0.064;
    if (re <= 2000.0) {
        return math_util::fmin_d(64.0 / re, 1.0);
    }

    double lre = math_util::clamp_d(math_util::log10_d(re), LOG_RE_MIN, LOG_RE_MAX);
    double lrr = math_util::clamp_d(math_util::log10_d(math_util::fmax_d(rel_rough, 1e-6)), LOG_RR_MIN, LOG_RR_MAX);

    double u = ((lre - LOG_RE_MIN) / (LOG_RE_MAX - LOG_RE_MIN)) * (double)(RE_BINS - 1);
    double v = ((lrr - LOG_RR_MIN) / (LOG_RR_MAX - LOG_RR_MIN)) * (double)(RR_BINS - 1);

    usz i0 = (usz)u;
    if (i0 >= RE_BINS - 1) i0 = RE_BINS - 2;
    usz j0 = (usz)v;
    if (j0 >= RR_BINS - 1) j0 = RR_BINS - 2;

    double fu = u - (double)i0;
    double fv = v - (double)j0;

    double c00 = lut.table[i0 * RR_BINS + j0];
    double c10 = lut.table[(i0 + 1) * RR_BINS + j0];
    double c01 = lut.table[i0 * RR_BINS + (j0 + 1)];
    double c11 = lut.table[(i0 + 1) * RR_BINS + (j0 + 1)];

    double f_turb = (1.0 - fu) * ((1.0 - fv) * c00 + fv * c01) +
                    fu * ((1.0 - fv) * c10 + fv * c11);

    // One Colebrook Newton polish step from LUT seed for high accuracy
    double inv_s = 1.0 / math_util::sqrt_d(f_turb);
    double inner = rel_rough / 3.7 + 2.51 * inv_s / re;
    if (inner > 1e-15) {
        double g = inv_s + 2.0 * math_util::log10_d(inner);
        double dg = 1.0 + (2.0 * math_util::INV_LN10 * (2.51 / re)) / inner;
        inv_s -= g / dg;
        f_turb = 1.0 / (inv_s * inv_s);
    }

    if (re < 4000.0) {
        // Cubic Hermite blend between laminar (Re=2000) and turbulent (Re=4000)
        double t = (re - 2000.0) / 2000.0;
        double h = t * t * (3.0 - 2.0 * t);
        double f_lam = 64.0 / 2000.0;
        return (1.0 - h) * f_lam + h * f_turb;
    }
    return f_turb;
}

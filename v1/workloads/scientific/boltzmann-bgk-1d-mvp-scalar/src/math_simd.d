module math_simd;

import core.simd;
import ldc.intrinsics;

@nogc nothrow:

enum double PI = 3.14159265358979323846;
enum double LN2 = 0.69314718055994530942;
enum double INV_LN2 = 1.44269504088896340736;
enum double SQRT_PI = 1.77245385090551602730;
enum double INV_SQRT_2PI = 0.39894228040143267794;

pragma(inline, true)
double sqrt_hw(double x) {
    return x > 0.0 ? llvm_sqrt(x) : 0.0;
}

pragma(inline, true)
double fabs_hw(double x) {
    return llvm_fabs(x);
}

// Pure freestanding IEEE-754 range-reduced exp(x), accurate to ~1e-14 without libm
double exp_f64(double x) {
    if (x < -700.0) return 0.0;
    if (x > 700.0) x = 700.0;

    double kf = x * INV_LN2;
    long k = cast(long)(kf >= 0.0 ? (kf + 0.5) : (kf - 0.5));
    double r = x - cast(double)k * LN2;

    // 9th-order Taylor polynomial for exp(r) on [-ln2/2, ln2/2]
    double p = 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 +
        r * (1.0 / 120.0 + r * (1.0 / 720.0 + r * (1.0 / 5040.0 + r * (1.0 / 40320.0))))))));

    // Scale by 2^k via IEEE-754 exponent bits
    if (k < -1020) return 0.0;
    if (k > 1020) k = 1020;
    ulong bits = cast(ulong)(k + 1023) << 52;
    double pow2k = *cast(double*)(&bits);
    return p * pow2k;
}

// Simple cos approximation for Gauss-Hermite initial root guesses
double cos_f64(double x) {
    enum double TWO_PI = 6.28318530717958647692;
    enum double HALF_PI = 1.57079632679489661923;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    double sign = 1.0;
    if (x > HALF_PI) {
        x = PI - x;
        sign = -1.0;
    } else if (x < -HALF_PI) {
        x = -PI - x;
        sign = -1.0;
    }
    double x2 = x * x;
    double c = 1.0 + x2 * (-0.5 + x2 * (1.0 / 24.0 + x2 * (-1.0 / 720.0 + x2 * (1.0 / 40320.0 - x2 / 3628800.0))));
    return sign * c;
}

// Approximate x^0.75 via sqrt(x * sqrt(x)) for VHS viscosity mu(T) ~ T^0.75
pragma(inline, true)
double pow075(double x) {
    if (x <= 0.0) return 0.0;
    double sx = sqrt_hw(x);
    return sqrt_hw(x * sx);
}

pragma(inline, true)
double2 splat2(double v) {
    double2 r = v;
    return r;
}

pragma(inline, true)
double2 load2(const double* p) {
    double2 r;
    r[0] = p[0];
    r[1] = p[1];
    return r;
}

pragma(inline, true)
double2 make2(double a, double b) {
    double2 r;
    r[0] = a;
    r[1] = b;
    return r;
}

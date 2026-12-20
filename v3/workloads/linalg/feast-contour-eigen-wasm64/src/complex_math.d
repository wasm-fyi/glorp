module complex_math;

import ldc.intrinsics : llvm_sqrt, llvm_fabs;

extern(C) @nogc nothrow:

struct C64 {
    double re;
    double im;
}

pragma(inline, true)
C64 c64(double re, double im) {
    return C64(re, im);
}

pragma(inline, true)
C64 cadd(C64 a, C64 b) {
    return C64(a.re + b.re, a.im + b.im);
}

pragma(inline, true)
C64 csub(C64 a, C64 b) {
    return C64(a.re - b.re, a.im - b.im);
}

pragma(inline, true)
C64 cmul(C64 a, C64 b) {
    return C64(a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re);
}

pragma(inline, true)
double dabs(double x) {
    return llvm_fabs(x);
}

pragma(inline, true)
double dsqrt(double x) {
    return x <= 0.0 ? 0.0 : llvm_sqrt(x);
}

// Smith's algorithm for numerically stable complex division a / b
C64 cdiv(C64 a, C64 b) {
    double ar = dabs(b.re);
    double ai = dabs(b.im);
    if (ar >= ai) {
        double r = b.im / b.re;
        double d = b.re + r * b.im;
        return C64((a.re + a.im * r) / d, (a.im - a.re * r) / d);
    } else {
        double r = b.re / b.im;
        double d = b.im + r * b.re;
        return C64((a.re * r + a.im) / d, (a.im * r - a.re) / d);
    }
}

pragma(inline, true)
double cabs2(C64 a) {
    return a.re * a.re + a.im * a.im;
}

double cabs(C64 a) {
    double x = dabs(a.re);
    double y = dabs(a.im);
    if (x == 0.0) return y;
    if (y == 0.0) return x;
    if (x > y) {
        double t = y / x;
        return x * dsqrt(1.0 + t * t);
    } else {
        double t = x / y;
        return y * dsqrt(1.0 + t * t);
    }
}

immutable double PI = 3.14159265358979323846;
immutable double HALF_PI = 1.57079632679489661923;

// High-accuracy sin/cos for theta in [0, PI] via range reduction to [-PI/4, PI/4]
private double poly_sin(double x) {
    double x2 = x * x;
    // Taylor series to x^15/15! on |x| <= PI/4 (< 1e-16 truncation error)
    return x * (1.0 + x2 * (-1.0 / 6.0 + x2 * (1.0 / 120.0 + x2 * (-1.0 / 5040.0
        + x2 * (1.0 / 362880.0 + x2 * (-1.0 / 39916800.0
        + x2 * (1.0 / 6227020800.0 - x2 / 1307674368000.0)))))));
}

private double poly_cos(double x) {
    double x2 = x * x;
    return 1.0 + x2 * (-0.5 + x2 * (1.0 / 24.0 + x2 * (-1.0 / 720.0
        + x2 * (1.0 / 40320.0 + x2 * (-1.0 / 3628800.0
        + x2 * (1.0 / 479001600.0 - x2 / 87178291200.0))))));
}

void dsincos(double theta, double* out_sin, double* out_cos) {
    // Reduce modulo 2*PI into [-PI, PI]
    double two_pi = 2.0 * PI;
    long k = cast(long)(theta / two_pi);
    double r = theta - cast(double)k * two_pi;
    if (r > PI) r -= two_pi;
    if (r < -PI) r += two_pi;

    // Reduce into [-PI/4, PI/4] using quadrant q in {-2,-1,0,1,2}
    double qf = r / HALF_PI;
    long q = cast(long)(qf >= 0.0 ? qf + 0.5 : qf - 0.5);
    double u = r - cast(double)q * HALF_PI;
    double su = poly_sin(u);
    double cu = poly_cos(u);

    long qm = ((q % 4) + 4) % 4;
    if (qm == 0) {
        *out_sin = su;
        *out_cos = cu;
    } else if (qm == 1) {
        *out_sin = cu;
        *out_cos = -su;
    } else if (qm == 2) {
        *out_sin = -su;
        *out_cos = -cu;
    } else {
        *out_sin = -cu;
        *out_cos = su;
    }
}

module math_simd;

import core.simd;
import ldc.intrinsics;

@nogc nothrow:

enum double PI = 3.14159265358979323846;
enum double TWO_PI = 6.28318530717958647692;
enum double HALF_PI = 1.57079632679489661923;
enum double LN2 = 0.69314718055994530942;

pragma(inline, true)
double sqrt_hw(double x) {
    return x > 0.0 ? llvm_sqrt(x) : 0.0;
}

pragma(inline, true)
double fabs_hw(double x) {
    return llvm_fabs(x);
}

double wrapAngle(double a) {
    while (a > PI) a -= TWO_PI;
    while (a < -PI) a += TWO_PI;
    return a;
}

double cosApprox(double x) {
    x = wrapAngle(x);
    double sign = 1.0;
    if (x > HALF_PI) {
        x = PI - x;
        sign = -1.0;
    } else if (x < -HALF_PI) {
        x = -PI - x;
        sign = -1.0;
    }
    double x2 = x * x;
    double c = 1.0 + x2 * (-0.5 + x2 * (0.041666666666666664 + x2 * (-0.001388888888888889 + x2 * 0.0000248015873015873)));
    return sign * c;
}

double sinApprox(double x) {
    return cosApprox(x - HALF_PI);
}

double logApprox(double x) {
    if (x <= 1e-18) return -41.44653167389282;
    int k = 0;
    while (x >= 2.0) {
        x *= 0.5;
        k++;
    }
    while (x < 1.0) {
        x *= 2.0;
        k--;
    }
    // u = (x - 1) / (x + 1), ln(x) = 2*(u + u^3/3 + u^5/5 + u^7/7 + u^9/9)
    double u = (x - 1.0) / (x + 1.0);
    double u2 = u * u;
    double s = u * (1.0 + u2 * (1.0 / 3.0 + u2 * (1.0 / 5.0 + u2 * (1.0 / 7.0 + u2 * (1.0 / 9.0)))));
    return 2.0 * s + cast(double)k * LN2;
}

struct Rng {
@nogc nothrow:
    ulong state;

    void seed(ulong s) {
        state = s;
    }

    ulong nextU64() {
        state += 0x9e3779b97f4a7c15UL;
        ulong z = state;
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
        return z ^ (z >> 31);
    }

    double nextUnit() {
        return cast(double)(nextU64() >> 11) * (1.0 / 9007199254740992.0);
    }

    void nextGaussianPair(out double g0, out double g1) {
        double u1 = nextUnit();
        if (u1 < 1e-12) u1 = 1e-12;
        double u2 = nextUnit();
        double r = sqrt_hw(-2.0 * logApprox(u1));
        double th = TWO_PI * u2;
        g0 = r * cosApprox(th);
        g1 = r * sinApprox(th);
    }
}

/// SIMD128 double2-accelerated 6x6 matrix multiply C = A * B
void mat6Mul(ref const double[6][6] A, ref const double[6][6] B, ref double[6][6] C) {
    foreach (i; 0 .. 6) {
        double2 c01 = 0.0;
        double2 c23 = 0.0;
        double2 c45 = 0.0;
        foreach (k; 0 .. 6) {
            double2 a = A[i][k];
            double2 b01 = *cast(const(double2)*)&B[k][0];
            double2 b23 = *cast(const(double2)*)&B[k][2];
            double2 b45 = *cast(const(double2)*)&B[k][4];
            c01 += a * b01;
            c23 += a * b23;
            c45 += a * b45;
        }
        *cast(double2*)&C[i][0] = c01;
        *cast(double2*)&C[i][2] = c23;
        *cast(double2*)&C[i][4] = c45;
    }
}

/// SIMD128 6x6 matrix-vector product y = A * x
void mat6Vec(ref const double[6][6] A, ref const double[6] x, ref double[6] y) {
    double2 x01 = *cast(const(double2)*)&x[0];
    double2 x23 = *cast(const(double2)*)&x[2];
    double2 x45 = *cast(const(double2)*)&x[4];
    foreach (i; 0 .. 6) {
        double2 a01 = *cast(const(double2)*)&A[i][0];
        double2 a23 = *cast(const(double2)*)&A[i][2];
        double2 a45 = *cast(const(double2)*)&A[i][4];
        double2 acc = a01 * x01 + a23 * x23 + a45 * x45;
        y[i] = acc[0] + acc[1];
    }
}

void mat6Transpose(ref const double[6][6] A, ref double[6][6] At) {
    foreach (i; 0 .. 6) {
        foreach (j; 0 .. 6) {
            At[j][i] = A[i][j];
        }
    }
}

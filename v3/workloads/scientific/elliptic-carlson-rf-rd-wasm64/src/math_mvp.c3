module math_mvp;

const double PI = 3.14159265358979323846;
const double TWO_PI = 6.28318530717958647692;
const double HALF_PI = 1.57079632679489661923;

fn double dabs(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn double dmax(double a, double b) @inline {
    return a >= b ? a : b;
}

fn double dmin(double a, double b) @inline {
    return a <= b ? a : b;
}

union F64Bits {
    double d;
    ulong u;
}

fn double dsqrt(double x) {
    if (x <= 0.0) return 0.0;
    F64Bits c;
    c.d = x;
    c.u = (c.u >> 1) + 0x1ff8000000000000UL;
    double y = c.d;
    for (int i = 0; i < 6; i++) {
        y = 0.5 * (y + x / y);
    }
    return y;
}

fn double dsin(double x) {
    long k = (long)(x / TWO_PI + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - (double)k * TWO_PI;
    if (r > HALF_PI) {
        r = PI - r;
    } else if (r < -HALF_PI) {
        r = -PI - r;
    }
    double r2 = r * r;
    double term = r;
    double sum = r;
    for (int n = 1; n <= 12; n++) {
        term *= -r2 / (double)((2 * n) * (2 * n + 1));
        sum += term;
        if (dabs(term) < 1e-17 * dabs(sum)) break;
    }
    return sum;
}

fn double dcos(double x) @inline {
    return dsin(x + HALF_PI);
}

fn double agm(double a, double b) {
    for (int i = 0; i < 16; i++) {
        double an = 0.5 * (a + b);
        double bn = dsqrt(a * b);
        if (dabs(an - bn) <= 1e-15 * an) return an;
        a = an;
        b = bn;
    }
    return 0.5 * (a + b);
}

module math_pure;

@nogc nothrow:

enum double PI = 3.14159265358979323846;
enum double TWO_PI = 6.28318530717958647692;
enum double HALF_PI = 1.57079632679489661923;
enum double LN2 = 0.69314718055994530942;

pragma(inline, true)
double absF64(double x) {
    return x < 0.0 ? -x : x;
}

pragma(inline, true)
long roundI64(double v) {
    return v >= 0.0 ? cast(long)(v + 0.5) : cast(long)(v - 0.5);
}

double sqrtF64(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 16; ++i) {
        double next = 0.5 * (g + x / g);
        if (absF64(next - g) <= 1e-15 * next) return next;
        g = next;
    }
    return g;
}

double expF64(double xIn) {
    if (xIn < -700.0) return 0.0;
    if (xIn > 700.0) return 1e300;
    long k = roundI64(xIn / LN2);
    double r = xIn - cast(double)k * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 18; ++i) {
        term = term * r / cast(double)i;
        sum += term;
    }
    double pow2 = 1.0;
    if (k > 0) {
        for (long i = 0; i < k; ++i) pow2 *= 2.0;
    } else if (k < 0) {
        for (long i = 0; i < -k; ++i) pow2 *= 0.5;
    }
    return sum * pow2;
}

double sinF64(double x) {
    long k = roundI64(x / TWO_PI);
    x -= cast(double)k * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    if (x > HALF_PI) x = PI - x;
    if (x < -HALF_PI) x = -PI - x;
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int i = 1; i <= 8; ++i) {
        term = -term * x2 / cast(double)((2 * i) * (2 * i + 1));
        sum += term;
    }
    return sum;
}

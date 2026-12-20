module dsp_math;

const double PI = 3.14159265358979323846;
const double TWO_PI = 6.28318530717958647692;
const double HALF_PI = 1.57079632679489661923;
const double LN2 = 0.69314718055994530942;
const double LN10 = 2.30258509299404568402;

fn double dabs(double x) {
    return x < 0.0 ? -x : x;
}

fn float fabsf(float x) {
    return x < 0.0f ? -x : x;
}

fn float clampf(float x, float lo, float hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

fn double dsqrt(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 12; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

fn double reduce_pi(double x) {
    long k = (long)(x / TWO_PI);
    double r = x - (double)k * TWO_PI;
    while (r > PI) r -= TWO_PI;
    while (r < -PI) r += TWO_PI;
    return r;
}

fn double dsin(double x) {
    double r = reduce_pi(x);
    if (r > HALF_PI) { r = PI - r; }
    else if (r < -HALF_PI) { r = -PI - r; }
    double r2 = r * r;
    double term = r;
    double sum = r;
    for (int k = 1; k <= 9; k++) {
        term *= -r2 / (double)((2 * k) * (2 * k + 1));
        sum += term;
    }
    return sum;
}

fn double dcos(double x) {
    return dsin(x + HALF_PI);
}

fn double dtan(double x) {
    double c = dcos(x);
    if (dabs(c) < 1e-12) c = c < 0.0 ? -1e-12 : 1e-12;
    return dsin(x) / c;
}

fn double dexp(double x) {
    if (x > 40.0) x = 40.0;
    if (x < -40.0) return 0.0;
    int k = (int)(x / LN2 + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - (double)k * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 14; i++) {
        term *= r / (double)i;
        sum += term;
    }
    while (k > 0) { sum *= 2.0; k--; }
    while (k < 0) { sum *= 0.5; k++; }
    return sum;
}

fn double dpow10(double x) {
    return dexp(x * LN10);
}

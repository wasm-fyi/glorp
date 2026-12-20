module math_mvp;

extern (C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

enum double PI = 3.14159265358979323846;
enum double TWO_PI = 6.28318530717958647692;
enum double HALF_PI = 1.57079632679489661923;
enum double LN2 = 0.69314718055994530942;

double d_fabs(double x) {
    return x < 0.0 ? -x : x;
}

double d_max(double a, double b) {
    return a > b ? a : b;
}

double d_min(double a, double b) {
    return a < b ? a : b;
}

double d_sqrt(double x) {
    if (x <= 0.0) return 0.0;
    // Scale by powers of 4 into [0.5, 2.0) then 6 Newton iterations
    double scale = 1.0;
    double m = x;
    while (m >= 2.0) {
        m *= 0.25;
        scale *= 2.0;
    }
    while (m < 0.5) {
        m *= 4.0;
        scale *= 0.5;
    }
    double g = 0.5 * (1.0 + m);
    for (int i = 0; i < 6; i++) {
        g = 0.5 * (g + m / g);
    }
    return g * scale;
}

double d_sin(double x) {
    long k = cast(long)(x / TWO_PI);
    x -= cast(double)k * TWO_PI;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    if (x > HALF_PI) x = PI - x;
    else if (x < -HALF_PI) x = -PI - x;
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int i = 1; i <= 8; i++) {
        term *= -x2 / cast(double)((2 * i) * (2 * i + 1));
        sum += term;
    }
    return sum;
}

double d_cos(double x) {
    return d_sin(x + HALF_PI);
}

double d_log(double x) {
    if (x <= 0.0) return -1e9;
    int exp2 = 0;
    double m = x;
    while (m >= 2.0) { m *= 0.5; exp2++; }
    while (m < 1.0) { m *= 2.0; exp2--; }
    // atanh series: ln(m) = 2 * sum_{k=0..9} y^(2k+1)/(2k+1), y = (m-1)/(m+1)
    double y = (m - 1.0) / (m + 1.0);
    double y2 = y * y;
    double term = y;
    double sum = y;
    for (int k = 1; k <= 10; k++) {
        term *= y2;
        sum += term / cast(double)(2 * k + 1);
    }
    return 2.0 * sum + cast(double)exp2 * LN2;
}

ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

double rand_normal(ulong* rng) {
    // Box-Muller using deterministic uniform draws
    double u1 = cast(double)((splitmix64(rng) >> 11) + 1UL) * 1.1102230246251565e-16;
    double u2 = cast(double)(splitmix64(rng) >> 11) * 1.1102230246251565e-16;
    if (u1 < 1e-12) u1 = 1e-12;
    return d_sqrt(-2.0 * d_log(u1)) * d_cos(TWO_PI * u2);
}
